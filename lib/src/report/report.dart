import 'dart:convert';
import 'dart:io';

import '../logger.dart';
import '../migrate/migrate.dart';
import '../scan/scanner.dart';
import '../synology/albums.dart';
import '../takeout/classify.dart';
import '../verify/verify.dart';
import '../version.dart';

/// Imprime el resumen del inventario en la consola.
void renderScanReport(ScanResult result, Logger logger) {
  final buffer = StringBuffer()
    ..writeln('Inventario de ${result.source}')
    ..writeln()
    ..writeln('Raíces de fotos: ${result.photosRoots.length}');
  for (final root in result.photosRoots) {
    buffer.writeln('  $root');
  }

  buffer
    ..writeln()
    ..writeln('Carpetas:');
  if (result.folders.isEmpty) {
    buffer.writeln('  (ninguna)');
  }
  for (final folder in result.folders) {
    final kind = folder.kind == FolderKind.year ? 'año  ' : 'álbum';
    buffer.writeln('  $kind  ${folder.name}  (${folder.reason})');
  }

  buffer
    ..writeln()
    ..writeln('Medios: ${result.media.length} '
        '(${result.imageCount} imágenes, ${result.videoCount} videos) — '
        '${humanBytes(result.totalBytes)}')
    ..writeln('Fechas: ${_dateSummary(result.dateSourceCounts)}')
    ..writeln('Años: ${_yearSummary(result.yearCounts)}')
    ..writeln('Álbumes: ${_albumSummary(result.albumCounts)}')
    ..writeln()
    ..writeln(
        'Motion photos: ${_count(result.motionPairs.length, 'par', 'pares')} '
        '(${result.motionEmbeddedCount} con video embebido, '
        '${result.motionNeedsMuxCount} sin muxear)')
    ..writeln(
        'Duplicados exactos: ${_count(result.duplicates.length, 'grupo', 'grupos')} '
        '(${_count(result.duplicateExtraFiles, 'archivo', 'archivos')} de más, '
        '${humanBytes(result.duplicateWastedBytes)})')
    ..writeln('Variantes (mismo nombre, distinto contenido): '
        '${_count(result.variants.length, 'grupo', 'grupos')}')
    ..writeln('Sidecars huérfanos: ${result.orphanSidecars.length}')
    ..writeln()
    ..writeln(
        'Tiempo: ${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(2)} s');

  logger.info(buffer.toString().trimRight());
}

/// Escribe el inventario completo en JSON (incluye todos los medios).
void writeScanReportJson(ScanResult result, String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'tool': 't2s',
      'version': t2sVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      ...result.toJson(),
    }),
  );
}

/// Escribe el resumen de una migración en JSON.
void writeMigrateReportJson(MigrateResult result, String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'tool': 't2s',
      'version': t2sVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'applied': result.applied,
      'mappings': [
        for (final mapping in result.mappings)
          {
            'user': mapping.mapping.user,
            'source': mapping.mapping.source,
            'dest': mapping.resolvedDest ?? mapping.mapping.dest,
            'skipped': mapping.skipped,
            'warnings': mapping.warnings,
            'actions': mapping.stats == null
                ? null
                : {
                    'imported': mapping.stats!.imported,
                    'skippedExisting': mapping.stats!.skippedExisting,
                    'skippedDuplicate': mapping.stats!.skippedDuplicate,
                    'motionSkipped': mapping.stats!.motionSkipped,
                    'errors': mapping.stats!.errors,
                    'bytesCopied': mapping.stats!.bytesCopied,
                  },
            'errors': mapping.stats?.errorMessages ?? const [],
          },
      ],
      'totals': {
        'imported': result.imported,
        'skippedExisting': result.skippedExisting,
        'skippedDuplicate': result.skippedDuplicate,
        'motionSkipped': result.motionSkipped,
        'errors': result.errors,
        'bytesCopied': result.bytesCopied,
      },
      'elapsedSeconds': result.elapsed.inMilliseconds / 1000,
    }),
  );
}

/// Escribe el resumen de la etapa de álbumes en JSON.
void writeAlbumsReportJson(AlbumsRunResult result, String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'tool': 't2s',
      'version': t2sVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'applied': result.applied,
      'spaces': [for (final space in result.spaces) space.toJson()],
      'totals': {
        'created': result.created,
        'added': result.added,
        'missing': result.missing,
        'errors': result.errors,
      },
      'elapsedSeconds': result.elapsed.inMilliseconds / 1000,
    }),
  );
}

/// Escribe el resultado de una verificación en JSON.
void writeVerifyReportJson(VerifyResult result, String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'tool': 't2s',
      'version': t2sVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      ...result.toJson(),
    }),
  );
}

/// Formatea bytes en unidades legibles.
String humanBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final formatted = unit == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(value >= 10 ? 0 : 1);
  return '$formatted ${units[unit]}';
}

String _count(int count, String singular, String plural) =>
    '$count ${count == 1 ? singular : plural}';

String _dateSummary(Map<DateSource, int> counts) {
  const labels = {
    DateSource.sidecar: 'sidecar',
    DateSource.filename: 'nombre',
    DateSource.fileMtime: 'mtime',
    DateSource.unknown: 'desconocida',
  };
  return [
    for (final source in DateSource.values)
      '${labels[source]} ${counts[source] ?? 0}',
  ].join(' · ');
}

String _yearSummary(Map<int, int> counts) {
  if (counts.isEmpty) return 'sin datos';
  final years = counts.keys.toList()..sort();
  return [
    for (final year in years) '$year: ${counts[year]}',
  ].join(' · ');
}

String _albumSummary(Map<String, int> counts) {
  if (counts.isEmpty) return 'sin álbumes';
  final names = counts.keys.toList()..sort();
  return [
    for (final name in names) '$name (${counts[name]})',
  ].join(' · ');
}
