import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';
import '../normalize/time_zone.dart';
import '../scan/scanner.dart';
import 'importer.dart';
import 'manifest.dart';
import 'plan.dart';

/// Una cuenta a migrar: staging, destino personal y owner opcional.
class MigrationMapping {
  final String source;
  final String dest;
  final String user;
  final String? owner;

  const MigrationMapping({
    required this.source,
    required this.dest,
    this.user = 'default',
    this.owner,
  });
}

class MappingResult {
  final MigrationMapping mapping;
  final String? resolvedDest;
  final bool skipped;
  final ImportStats? stats;
  final List<String> warnings;

  const MappingResult({
    required this.mapping,
    required this.resolvedDest,
    required this.skipped,
    required this.stats,
    required this.warnings,
  });
}

class MigrateResult {
  final bool applied;
  final List<MappingResult> mappings;
  final Duration elapsed;

  const MigrateResult({
    required this.applied,
    required this.mappings,
    required this.elapsed,
  });

  int get imported =>
      mappings.fold(0, (sum, result) => sum + (result.stats?.imported ?? 0));
  int get skippedExisting => mappings.fold(
      0, (sum, result) => sum + (result.stats?.skippedExisting ?? 0));
  int get skippedDuplicate => mappings.fold(
      0, (sum, result) => sum + (result.stats?.skippedDuplicate ?? 0));
  int get motionSkipped => mappings.fold(
      0, (sum, result) => sum + (result.stats?.motionSkipped ?? 0));
  int get errors =>
      mappings.fold(0, (sum, result) => sum + (result.stats?.errors ?? 0));
  int get normalizeErrors => mappings.fold(
      0, (sum, result) => sum + (result.stats?.normalizeErrors ?? 0));
  List<String> get normalizeWarnings => [
        for (final mapping in mappings) ...?mapping.stats?.normalizeWarnings,
      ];
  int get bytesCopied =>
      mappings.fold(0, (sum, result) => sum + (result.stats?.bytesCopied ?? 0));
  List<String> get errorMessages => [
        for (final mapping in mappings) ...?mapping.stats?.errorMessages,
      ];
}

/// Migra una o más cuentas a Synology Photos.
///
/// Deduplica por hash entre todas las cuentas (la primera gana), enruta los
/// álbumes compartidos a [sharedRoot], copia de forma idempotente y normaliza
/// la copia canónica en el destino.
Future<MigrateResult> migrate({
  required List<MigrationMapping> mappings,
  required String folderTemplate,
  required String motionPolicy,
  required String onMissingDest,
  String? fallbackDest,
  String? sharedRoot,
  List<String> sharedAlbums = const [],
  String? tz,
  bool apply = false,
  bool normalize = true,
  String duplicateVideos = 'archive',
  int concurrency = 4,
  Logger? logger,
}) async {
  if (mappings.isEmpty) {
    throw ArgumentError('No hay cuentas para migrar');
  }
  if (concurrency < 1) throw ArgumentError('concurrency debe ser al menos 1');

  final stopwatch = Stopwatch()..start();
  final timezone = TimeZoneContext(name: tz);

  final destinationRoots = <String>{
    for (final mapping in mappings) mapping.dest,
    if (sharedRoot != null) sharedRoot,
    if (fallbackDest != null) fallbackDest,
  };
  final manifests = <String, ManifestLog>{};
  ManifestLog manifestFor(String destRoot) => manifests.putIfAbsent(
        destRoot,
        () => ManifestLog(File(p.join(destRoot, '.t2s', 'manifest.jsonl'))),
      );
  final registry = ImportRegistry.fromManifests([
    for (final root in destinationRoots) manifestFor(root).file,
  ]);

  final results = <MappingResult>[];
  for (final mapping in mappings) {
    final warnings = <String>[];
    final resolved = _prepareDest(
      mapping: mapping,
      onMissingDest: onMissingDest,
      fallbackDest: fallbackDest,
      apply: apply,
      warnings: warnings,
    );
    if (resolved == null) {
      results.add(MappingResult(
        mapping: mapping,
        resolvedDest: null,
        skipped: true,
        stats: null,
        warnings: warnings,
      ));
      continue;
    }

    var effectiveSharedRoot = sharedRoot;
    if (effectiveSharedRoot != null) {
      effectiveSharedRoot = _prepareSharedRoot(
        root: effectiveSharedRoot,
        apply: apply,
        warnings: warnings,
      );
    }

    final scan = await scanDirectory(
      source: mapping.source,
      hashFiles: true,
      hashCachePath: p.join(mapping.source, '.t2s', 'scan-hashes.json'),
      logger: logger,
    );
    final plan = buildMigrationPlan(
      scan: scan,
      destRoot: resolved,
      sharedRoot: effectiveSharedRoot,
      sharedAlbums: sharedAlbums,
      folderTemplate: folderTemplate,
      motionPolicy: motionPolicy,
      timezone: timezone,
      registry: registry,
    );
    warnings.addAll(plan.warnings);

    final stats = await importPlan(
      planned: plan.media,
      sourceUser: mapping.user,
      sourceRoot: mapping.source,
      manifestFor: manifestFor,
      registry: registry,
      apply: apply,
      normalize: normalize,
      duplicateVideos: duplicateVideos,
      concurrency: concurrency,
      logger: logger,
    );

    if (apply && mapping.owner != null && mapping.owner!.isNotEmpty) {
      await _chown(mapping.owner!, resolved, warnings);
    }

    results.add(MappingResult(
      mapping: mapping,
      resolvedDest: resolved,
      skipped: false,
      stats: stats,
      warnings: warnings,
    ));
  }

  stopwatch.stop();
  return MigrateResult(
    applied: apply,
    mappings: results,
    elapsed: stopwatch.elapsed,
  );
}

/// Resuelve el destino: lo crea si hace falta y aplica la política
/// `on_missing_dest`. Devuelve `null` si la cuenta debe saltearse.
String? _prepareDest({
  required MigrationMapping mapping,
  required String onMissingDest,
  required String? fallbackDest,
  required bool apply,
  required List<String> warnings,
}) {
  final dest = mapping.dest;
  if (Directory(dest).existsSync()) return dest;

  if (!apply) {
    warnings.add('El destino $dest no existe todavía; se crea con --apply.');
    return dest;
  }

  try {
    Directory(dest).createSync(recursive: true);
    return dest;
  } on FileSystemException catch (error) {
    switch (onMissingDest) {
      case 'fail':
        rethrow;
      case 'fallback':
        final fallback = fallbackDest;
        if (fallback == null || fallback.isEmpty) {
          warnings.add('No se pudo crear $dest y no hay fallback_dest: '
              'se saltea ${mapping.user}.');
          return null;
        }
        try {
          Directory(fallback).createSync(recursive: true);
          warnings.add('No se pudo crear $dest (${error.message}): '
              'se usa fallback_dest $fallback.');
          return fallback;
        } on FileSystemException catch (fallbackError) {
          warnings.add('No se pudo crear $dest ni $fallback '
              '(${fallbackError.message}): se saltea ${mapping.user}.');
          return null;
        }
      default:
        warnings.add('No se pudo crear $dest (${error.message}): '
            'se saltea ${mapping.user}.');
        return null;
    }
  }
}

String? _prepareSharedRoot({
  required String root,
  required bool apply,
  required List<String> warnings,
}) {
  if (Directory(root).existsSync()) return root;
  if (!apply) {
    warnings.add('shared_root $root no existe todavía; se crea con --apply.');
    return root;
  }
  try {
    Directory(root).createSync(recursive: true);
    return root;
  } on FileSystemException catch (error) {
    warnings.add('No se pudo crear shared_root $root (${error.message}): '
        'los álbumes compartidos van al destino personal.');
    return null;
  }
}

Future<void> _chown(
  String owner,
  String dest,
  List<String> warnings,
) async {
  try {
    final result = await Process.run('chown', ['-R', owner, dest]);
    if (result.exitCode != 0) {
      final message = '${result.stderr}'.trim();
      warnings.add('chown -R $owner $dest falló'
          '${message.isEmpty ? '' : ': $message'}');
    }
  } on ProcessException catch (error) {
    warnings.add('No se pudo ejecutar chown: ${error.message}');
  }
}
