import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';
import '../normalize/exif_args.dart';
import '../normalize/normalize.dart';
import '../scan/hashing.dart';
import '../util/paths.dart';
import 'manifest.dart';
import 'plan.dart';

/// Contadores de una importación.
class ImportStats {
  int imported = 0;
  int skippedExisting = 0;
  int skippedDuplicate = 0;
  int motionSkipped = 0;
  int errors = 0;
  int normalizeErrors = 0;
  int bytesCopied = 0;
  final List<String> errorMessages = [];
  final List<String> normalizeWarnings = [];
  final List<String> samples = [];
  Duration elapsed = Duration.zero;
}

/// Ejecuta un plan de importación.
///
/// En seco (`apply: false`) calcula los contadores sin escribir nada. En una
/// corrida real copia, fija el mtime, normaliza la copia (opcional) y deja una
/// línea por medio en el manifiesto de su destino.
Future<ImportStats> importPlan({
  required List<PlannedMedia> planned,
  required String sourceUser,
  required String sourceRoot,
  required ManifestLog Function(String destRoot) manifestFor,
  required ImportRegistry registry,
  required bool apply,
  required bool normalize,
  required String duplicateVideos,
  required int concurrency,
  Logger? logger,
}) async {
  final stats = ImportStats();
  final stopwatch = Stopwatch()..start();

  if (!apply) {
    for (final item in planned) {
      if (item.motionDuplicate) {
        stats.motionSkipped++;
        continue;
      }
      if (item.duplicateOf != null) {
        stats.skippedDuplicate++;
        continue;
      }
      final target = File(p.join(item.destRoot, item.targetRel));
      if (target.existsSync() && target.statSync().size == item.size) {
        stats.skippedExisting++;
        continue;
      }
      stats.imported++;
      if (stats.samples.length < 5) {
        stats.samples.add(
            '${item.media.relPath} → ${p.join(item.destRoot, item.targetRel)}');
      }
    }
    stopwatch.stop();
    stats.elapsed = stopwatch.elapsed;
    return stats;
  }

  final toImport = planned.where(
    (item) => !item.motionDuplicate && item.duplicateOf == null,
  );
  if (normalize && toImport.isNotEmpty) {
    await ensureExiftool();
  }

  var nextIndex = 0;
  var processed = 0;

  Future<void> worker() async {
    while (nextIndex < planned.length) {
      final item = planned[nextIndex++];
      if (item.motionDuplicate) continue;
      final manifest = manifestFor(item.destRoot);
      try {
        if (item.duplicateOf != null) {
          if (!registry.hasRecord(
            destRoot: item.destRoot,
            sha256: item.sha256,
            action: 'skipped-duplicate',
            sourceUser: sourceUser,
          )) {
            manifest.append(_entry(
              item,
              sourceUser: sourceUser,
              sourceRoot: sourceRoot,
              action: 'skipped-duplicate',
              duplicateOf: item.duplicateOf,
            ));
            registry.markRecorded(
              destRoot: item.destRoot,
              sha256: item.sha256,
              action: 'skipped-duplicate',
              sourceUser: sourceUser,
            );
          }
          stats.skippedDuplicate++;
        } else {
          await _importOne(
            item: item,
            sourceUser: sourceUser,
            sourceRoot: sourceRoot,
            manifest: manifest,
            registry: registry,
            stats: stats,
            normalize: normalize,
          );
        }
      } on Object catch (error) {
        stats.errors++;
        final message = '${item.media.relPath}: $error';
        stats.errorMessages.add(message);
        manifest.append(_entry(
          item,
          sourceUser: sourceUser,
          sourceRoot: sourceRoot,
          action: 'error',
          error: '$error',
        ));
      }
      processed++;
      if (processed % 200 == 0) {
        logger?.info('  $processed/${planned.length} archivos…');
      }
    }
  }

  await Future.wait(
    [for (var index = 0; index < concurrency; index++) worker()],
  );

  // Los videos sueltos de motion photos se procesan al final, cuando ya se
  // sabe si el JPG canónico quedó en el destino (importado, existente o
  // duplicado de otra cuenta).
  for (final item in planned.where((item) => item.motionDuplicate)) {
    final imageLives = item.motionImageSha != null &&
        registry.lookup(item.motionImageSha!) != null;
    var videoAction = 'kept';
    if (imageLives) {
      try {
        switch (duplicateVideos) {
          case 'archive':
            await _archiveVideo(item, sourceRoot);
            videoAction = 'archived';
          case 'purge':
            _purgeVideo(item, sourceRoot);
            videoAction = 'purged';
          default:
            videoAction = 'kept';
        }
      } on FileSystemException catch (error) {
        stats.errors++;
        stats.errorMessages.add('${item.media.relPath}: ${error.message}');
        manifestFor(item.destRoot).append(_entry(
          item,
          sourceUser: sourceUser,
          sourceRoot: sourceRoot,
          action: 'error',
          error: error.message,
        ));
        videoAction = 'error';
      }
    }
    stats.motionSkipped++;
    if (!registry.hasRecord(
      destRoot: item.destRoot,
      sha256: item.sha256,
      action: 'skipped-motion-duplicate',
      sourceUser: sourceUser,
    )) {
      manifestFor(item.destRoot).append(_entry(
        item,
        sourceUser: sourceUser,
        sourceRoot: sourceRoot,
        action: 'skipped-motion-duplicate',
        videoAction: videoAction,
      ));
      registry.markRecorded(
        destRoot: item.destRoot,
        sha256: item.sha256,
        action: 'skipped-motion-duplicate',
        sourceUser: sourceUser,
      );
    }
  }

  stopwatch.stop();
  stats.elapsed = stopwatch.elapsed;
  return stats;
}

/// Mueve el video suelto a `<source>/.t2s/duplicate-videos/<ruta>`.
Future<void> _archiveVideo(PlannedMedia item, String sourceRoot) async {
  final sourceAbs = p.absolute(item.media.absPath);
  final rootAbs = p.absolute(sourceRoot);
  if (!p.isWithin(rootAbs, sourceAbs)) {
    throw StateError('El video está fuera del staging: ${item.media.absPath}');
  }
  final relative = p.relative(sourceAbs, from: rootAbs);
  final target = p.join(rootAbs, '.t2s', 'duplicate-videos', relative);
  File(target).parent.createSync(recursive: true);
  final destination = File(target).existsSync() ? uniquePath(target) : target;
  try {
    File(sourceAbs).renameSync(destination);
  } on FileSystemException {
    File(sourceAbs).copySync(destination);
    File(sourceAbs).deleteSync();
  }
}

/// Borra el video suelto del staging (el origen nunca se toca).
void _purgeVideo(PlannedMedia item, String sourceRoot) {
  final sourceAbs = p.absolute(item.media.absPath);
  final rootAbs = p.absolute(sourceRoot);
  if (!p.isWithin(rootAbs, sourceAbs)) {
    throw StateError('El video está fuera del staging: ${item.media.absPath}');
  }
  File(sourceAbs).deleteSync();
}

Future<void> _importOne({
  required PlannedMedia item,
  required String sourceUser,
  required String sourceRoot,
  required ManifestLog manifest,
  required ImportRegistry registry,
  required ImportStats stats,
  required bool normalize,
}) async {
  // Si el manifiesto ya registró este hash en este destino, la copia puede
  // estar normalizada (su hash ya no coincide con el del origen): se confía
  // en la entrada y solo se verifica que el archivo siga existiendo.
  final known = registry.lookup(item.sha256);
  if (known != null &&
      known.destRoot == item.destRoot &&
      known.destRel != null) {
    final existing = File(p.join(known.destRoot, known.destRel!));
    if (existing.existsSync()) {
      final stat = existing.statSync();
      if (known.destSize == null || stat.size == known.destSize) {
        stats.skippedExisting++;
        return;
      }
    }
  }

  var target = File(p.join(item.destRoot, item.targetRel));
  if (target.existsSync()) {
    final stat = target.statSync();
    final existingHash =
        stat.size == item.size ? await sha256File(target) : null;
    if (existingHash == item.sha256) {
      // Archivo idéntico al origen que no estaba en el manifiesto (por
      // ejemplo, manifiesto borrado). Se registra una sola vez.
      if (known == null) {
        final entry = _entry(
          item,
          sourceUser: sourceUser,
          sourceRoot: sourceRoot,
          action: 'skipped-existing',
          destRel: item.targetRel,
          destSize: stat.size,
          destSha256: existingHash,
        );
        manifest.append(entry);
        registry.register(entry);
      }
      stats.skippedExisting++;
      return;
    }
    item.targetRel = p.relative(uniquePath(target.path), from: item.destRoot);
    target = File(p.join(item.destRoot, item.targetRel));
  }

  final normalizeError = await _copyAndNormalize(item, normalize: normalize);
  final destStat = target.statSync();
  final destHash = await sha256File(target);
  final entry = _entry(
    item,
    sourceUser: sourceUser,
    sourceRoot: sourceRoot,
    action: 'imported',
    destRel: item.targetRel,
    destSize: destStat.size,
    destSha256: destHash,
    error: normalizeError,
  );
  manifest.append(entry);
  registry.register(entry);
  stats.imported++;
  stats.bytesCopied += item.size;
  if (normalizeError != null) {
    stats.normalizeErrors++;
    stats.normalizeWarnings.add('${item.media.relPath}: $normalizeError');
  }
  if (stats.samples.length < 5) {
    stats.samples.add('${item.media.relPath} → ${target.path}');
  }
}

/// Copia el archivo y, si [normalize], escribe EXIF/QuickTime.
///
/// Devuelve el error de exiftool si el archivo no se pudo normalizar (por
/// ejemplo, un JPEG corrupto). El archivo **igual queda copiado**: un solo
/// archivo con problemas no debe abortar la migración.
Future<String?> _copyAndNormalize(
  PlannedMedia item, {
  required bool normalize,
}) async {
  final source = File(item.media.absPath);
  final targetPath = p.join(item.destRoot, item.targetRel);
  final target = File(targetPath);
  target.parent.createSync(recursive: true);

  final part = File('$targetPath.t2s-part');
  source.copySync(part.path);
  part.renameSync(targetPath);

  String? normalizeError;
  if (normalize) {
    try {
      await runExiftool(buildMetadataArgs(
        path: targetPath,
        isVideo: item.isVideo,
        clock: item.clock,
        geo: item.sidecar?.geo,
        description: item.sidecar?.description,
      ));
    } on Object catch (error) {
      normalizeError = '$error';
    }
  }
  target.setLastModifiedSync(item.clock.instantUtc.toLocal());
  return normalizeError;
}

ManifestEntry _entry(
  PlannedMedia item, {
  required String sourceUser,
  required String sourceRoot,
  required String action,
  String? destRel,
  int? destSize,
  String? destSha256,
  String? duplicateOf,
  String? videoAction,
  String? error,
}) {
  return ManifestEntry(
    sha256: item.sha256,
    size: item.size,
    src: item.media.relPath,
    sourceUser: sourceUser,
    sourceRoot: sourceRoot,
    dateSource: item.media.date.source.name,
    takenAt: item.clock.instantUtc,
    destRel: destRel ??
        (item.motionDuplicate || item.duplicateOf != null
            ? null
            : item.targetRel),
    destRoot: item.destRoot,
    destSize: destSize,
    destSha256: destSha256,
    albums: item.albums,
    occurrences: item.occurrences,
    motionEmbedded: item.motionDuplicate ? true : null,
    motionVideoAction: videoAction,
    action: action,
    duplicateOf: duplicateOf,
    error: error,
    timestamp: DateTime.now(),
  );
}
