import 'dart:io';

import 'package:path/path.dart' as p;

import '../dateparse/date_parser.dart';
import '../logger.dart';
import '../motion/detect.dart';
import '../takeout/classify.dart';
import '../takeout/media.dart';
import '../takeout/sidecar.dart';
import '../takeout/sidecar_metadata.dart';
import 'hashing.dart';
import 'hash_cache.dart';

/// De dónde salió la fecha de captura.
enum DateSource { sidecar, filename, fileMtime, unknown }

/// Fecha resuelta para un medio, con su origen.
class DateInfo {
  final DateTime? takenAt;
  final DateSource source;
  final bool hasTime;

  const DateInfo({this.takenAt, required this.source, required this.hasTime});

  static const unknown = DateInfo(source: DateSource.unknown, hasTime: false);

  Map<String, Object?> toJson() => {
        if (takenAt != null) 'takenAt': takenAt!.toIso8601String(),
        'source': source.name,
        'hasTime': hasTime,
      };
}

/// Un archivo de media dentro del Takeout, ya normalizado para el reporte.
class ScannedMedia {
  final String relPath;
  final String absPath;
  final MediaKind kind;
  final int size;
  final String? sha256;
  final String? album;
  final int? yearFolder;
  final DateInfo date;
  final String? sidecarRel;

  const ScannedMedia({
    required this.relPath,
    required this.absPath,
    required this.kind,
    required this.size,
    required this.sha256,
    required this.album,
    required this.yearFolder,
    required this.date,
    required this.sidecarRel,
  });

  Map<String, Object?> toJson() => {
        'path': relPath,
        'kind': kind.name,
        'size': size,
        if (sha256 != null) 'sha256': sha256,
        if (album != null) 'album': album,
        if (yearFolder != null) 'yearFolder': yearFolder,
        'date': date.toJson(),
        if (sidecarRel != null) 'sidecar': sidecarRel,
      };
}

/// Par imagen + video que probablemente sea un motion photo.
class MotionPair {
  final String imageRel;
  final String videoRel;

  /// `true` si la imagen ya trae el video embebido (el MP4 suelto es duplicado).
  final bool embedded;

  const MotionPair({
    required this.imageRel,
    required this.videoRel,
    required this.embedded,
  });

  Map<String, Object?> toJson() => {
        'image': imageRel,
        'video': videoRel,
        'embedded': embedded,
      };
}

/// Archivos byte a byte idénticos.
class DuplicateGroup {
  final String sha256;
  final int size;
  final List<String> relPaths;

  const DuplicateGroup({
    required this.sha256,
    required this.size,
    required this.relPaths,
  });

  Map<String, Object?> toJson() => {
        'sha256': sha256,
        'size': size,
        'paths': relPaths,
      };
}

/// Mismo nombre de archivo con contenidos distintos (original vs editado).
class VariantGroup {
  final String basename;
  final List<String> relPaths;

  const VariantGroup({required this.basename, required this.relPaths});

  Map<String, Object?> toJson() => {
        'basename': basename,
        'paths': relPaths,
      };
}

/// Inventario completo de un Takeout descomprimido.
class ScanResult {
  final String source;
  final List<String> photosRoots;
  final List<ScannedMedia> media;
  final List<MotionPair> motionPairs;
  final List<DuplicateGroup> duplicates;
  final List<VariantGroup> variants;
  final List<String> orphanSidecars;
  final List<FolderClassification> folders;
  final int hashCacheHits;
  final Duration elapsed;

  const ScanResult({
    required this.source,
    required this.photosRoots,
    required this.media,
    required this.motionPairs,
    required this.duplicates,
    required this.variants,
    required this.orphanSidecars,
    required this.folders,
    required this.hashCacheHits,
    required this.elapsed,
  });

  int get imageCount =>
      media.where((item) => item.kind == MediaKind.image).length;

  int get videoCount =>
      media.where((item) => item.kind == MediaKind.video).length;

  int get totalBytes => media.fold(0, (sum, item) => sum + item.size);

  Map<DateSource, int> get dateSourceCounts {
    final counts = <DateSource, int>{};
    for (final item in media) {
      counts.update(item.date.source, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  Map<int, int> get yearCounts {
    final counts = <int, int>{};
    for (final item in media) {
      final date = item.date.takenAt;
      if (date == null || item.date.source == DateSource.unknown) continue;
      final year = date.toLocal().year;
      counts.update(year, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  Map<String, int> get albumCounts {
    final counts = <String, int>{};
    for (final item in media) {
      final album = item.album;
      if (album == null) continue;
      counts.update(album, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  int get motionEmbeddedCount =>
      motionPairs.where((pair) => pair.embedded).length;

  int get motionNeedsMuxCount =>
      motionPairs.where((pair) => !pair.embedded).length;

  int get duplicateExtraFiles =>
      duplicates.fold(0, (sum, group) => sum + group.relPaths.length - 1);

  int get duplicateWastedBytes => duplicates.fold(
      0, (sum, group) => sum + (group.relPaths.length - 1) * group.size);

  Map<String, Object?> toJson() => {
        'tool': 't2s',
        'source': source,
        'photosRoots': photosRoots,
        'summary': {
          'media': media.length,
          'images': imageCount,
          'videos': videoCount,
          'totalBytes': totalBytes,
          'byDateSource': {
            for (final source in DateSource.values)
              source.name: dateSourceCounts[source] ?? 0,
          },
          'byYear': {
            for (final entry in _sortedYearEntries())
              '${entry.key}': entry.value,
          },
          'albums': {
            for (final entry in _sortedAlbumEntries()) entry.key: entry.value,
          },
          'motionPairs': {
            'total': motionPairs.length,
            'embedded': motionEmbeddedCount,
            'needsMux': motionNeedsMuxCount,
          },
          'duplicates': {
            'groups': duplicates.length,
            'extraFiles': duplicateExtraFiles,
            'wastedBytes': duplicateWastedBytes,
          },
          'variants': variants.length,
          'orphanSidecars': orphanSidecars.length,
          'hashCacheHits': hashCacheHits,
          'elapsedSeconds': elapsed.inMilliseconds / 1000,
        },
        'folders': [for (final folder in folders) folder.toJson()],
        'media': [for (final item in media) item.toJson()],
        'motionPairs': [for (final pair in motionPairs) pair.toJson()],
        'duplicates': [for (final group in duplicates) group.toJson()],
        'variants': [for (final group in variants) group.toJson()],
        'orphanSidecars': orphanSidecars,
      };

  List<MapEntry<int, int>> _sortedYearEntries() =>
      yearCounts.entries.toList()..sort((a, b) => a.key.compareTo(b.key));

  List<MapEntry<String, int>> _sortedAlbumEntries() =>
      albumCounts.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
}

/// Recorre [source] y arma el inventario del Takeout.
///
/// Clasifica carpetas de primer nivel (año vs álbum) por nombre y fechas,
/// resuelve fechas (sidecar → nombre → mtime), detecta pares motion photo,
/// duplicados exactos por SHA-256 y variantes con el mismo nombre.
Future<ScanResult> scanDirectory({
  required String source,
  bool hashFiles = true,
  String? hashCachePath,
  Logger? logger,
}) async {
  final stopwatch = Stopwatch()..start();
  final sourceDir = Directory(source);
  if (!sourceDir.existsSync()) {
    throw ArgumentError('No existe el directorio: $source');
  }

  ScanHashCache? hashCache;
  if (hashFiles && hashCachePath != null) {
    hashCache = ScanHashCache.load(File(hashCachePath));
  }

  final roots = findPhotosRoots(source);
  if (roots.isEmpty) {
    throw StateError('No se encontró una estructura de Google Photos en '
        '$source (¿falta Takeout/Google Photos/?)');
  }

  final media = <ScannedMedia>[];
  final folders = <FolderClassification>[];
  final orphanSidecars = <String>[];

  for (final root in roots) {
    logger?.debug('Raíz de fotos: ${root.path}');

    final rootFiles = _FolderScan(root);
    await _scanSingleDir(root, rootFiles,
        hashFiles: hashFiles, source: source, cache: hashCache);
    media.addAll([
      for (final raw in rootFiles.media)
        _toScanned(raw, source, album: null, yearFolder: null),
    ]);
    orphanSidecars.addAll(
      rootFiles.orphanSidecars.map((path) => p.relative(path, from: source)),
    );

    final children = _sortedSubdirs(root);
    for (final child in children) {
      final folder = await _scanFolder(
        child,
        hashFiles: hashFiles,
        source: source,
        cache: hashCache,
      );
      final classification = classifyFolder(
        p.basename(child.path),
        folder.media.map((raw) => _classificationDate(raw.date)),
      );
      folders.add(classification);

      final album =
          classification.kind == FolderKind.album ? classification.name : null;
      final year =
          classification.kind == FolderKind.year ? classification.year : null;
      media.addAll([
        for (final raw in folder.media)
          _toScanned(raw, source, album: album, yearFolder: year),
      ]);
      orphanSidecars.addAll(
        folder.orphanSidecars.map((path) => p.relative(path, from: source)),
      );
    }
  }

  media.sort((a, b) => a.relPath.compareTo(b.relPath));
  folders.sort((a, b) => a.name.compareTo(b.name));
  orphanSidecars.sort();

  final motionPairs = _detectMotionPairs(media)
    ..sort((a, b) => a.imageRel.compareTo(b.imageRel));
  final duplicates = _duplicateGroups(media);
  final variants = _variantGroups(media);

  stopwatch.stop();
  hashCache?.save();
  return ScanResult(
    source: p.absolute(source),
    photosRoots: [
      for (final root in roots) p.relative(root.path, from: source),
    ],
    media: media,
    motionPairs: motionPairs,
    duplicates: duplicates,
    variants: variants,
    orphanSidecars: orphanSidecars,
    folders: folders,
    hashCacheHits: hashCache?.hits ?? 0,
    elapsed: stopwatch.elapsed,
  );
}

class _RawMedia {
  final File file;
  final MediaKind kind;
  final File? sidecar;
  final DateInfo date;
  final int size;
  final String? sha256;

  const _RawMedia({
    required this.file,
    required this.kind,
    required this.sidecar,
    required this.date,
    required this.size,
    required this.sha256,
  });
}

class _FolderScan {
  final Directory dir;
  final List<_RawMedia> media = [];
  final List<String> orphanSidecars = [];

  _FolderScan(this.dir);
}

Future<_FolderScan> _scanFolder(
  Directory dir, {
  required bool hashFiles,
  required String source,
  ScanHashCache? cache,
}) async {
  final sink = _FolderScan(dir);
  await _scanTree(dir, sink,
      hashFiles: hashFiles, source: source, cache: cache);
  return sink;
}

Future<void> _scanTree(
  Directory dir,
  _FolderScan sink, {
  required bool hashFiles,
  required String source,
  ScanHashCache? cache,
}) async {
  await _scanSingleDir(dir, sink,
      hashFiles: hashFiles, source: source, cache: cache);
  for (final subdir in _sortedSubdirs(dir)) {
    await _scanTree(subdir, sink,
        hashFiles: hashFiles, source: source, cache: cache);
  }
}

Future<void> _scanSingleDir(
  Directory dir,
  _FolderScan sink, {
  required bool hashFiles,
  required String source,
  ScanHashCache? cache,
}) async {
  final entities = dir.listSync(followLinks: false);
  final files = entities
      .whereType<File>()
      .where((file) => !isIgnoredFileName(p.basename(file.path)))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  final sidecars = SidecarIndex(files);
  final usedSidecars = <String>{};

  for (final file in files) {
    final kind = mediaKindOf(p.basename(file.path));
    if (kind != MediaKind.image && kind != MediaKind.video) continue;

    final sidecar = sidecars.findFor(file);
    if (sidecar != null) usedSidecars.add(p.absolute(sidecar.path));

    final stat = file.statSync();
    String? sha256;
    if (hashFiles) {
      final relPath = p.relative(file.path, from: source);
      sha256 = cache?.lookup(
        relPath,
        size: stat.size,
        modifiedMs: stat.modified.millisecondsSinceEpoch,
      );
      if (sha256 == null) {
        sha256 = await sha256File(file);
        cache?.store(
          relPath,
          size: stat.size,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
          sha256: sha256,
        );
      }
    }
    sink.media.add(_RawMedia(
      file: file,
      kind: kind,
      sidecar: sidecar,
      date: _resolveDate(file, sidecar),
      size: stat.size,
      sha256: sha256,
    ));
  }

  for (final file in files) {
    if (mediaKindOf(p.basename(file.path)) != MediaKind.sidecar) continue;
    if (usedSidecars.contains(p.absolute(file.path))) continue;
    if (p.basename(file.path).toLowerCase() == 'metadata.json') continue;
    sink.orphanSidecars.add(file.path);
  }
}

DateInfo _resolveDate(File media, File? sidecar) {
  if (sidecar != null) {
    final fromSidecar = SidecarMetadata.parse(sidecar)?.takenAt;
    if (fromSidecar != null) {
      return DateInfo(
        takenAt: fromSidecar,
        source: DateSource.sidecar,
        hasTime: true,
      );
    }
  }

  final fromName = parseFilenameDate(p.basename(media.path));
  if (fromName != null) {
    return DateInfo(
      takenAt: fromName.date,
      source: DateSource.filename,
      hasTime: fromName.hasTime,
    );
  }

  final modified = media.statSync().modified;
  return DateInfo(
    takenAt: modified,
    source: DateSource.fileMtime,
    hasTime: true,
  );
}

DateTime? _classificationDate(DateInfo date) {
  return switch (date.source) {
    DateSource.sidecar || DateSource.filename => date.takenAt,
    _ => null,
  };
}

ScannedMedia _toScanned(
  _RawMedia raw,
  String source, {
  required String? album,
  required int? yearFolder,
}) {
  return ScannedMedia(
    relPath: p.relative(raw.file.path, from: source),
    absPath: raw.file.path,
    kind: raw.kind,
    size: raw.size,
    sha256: raw.sha256,
    album: album,
    yearFolder: yearFolder,
    date: raw.date,
    sidecarRel: raw.sidecar == null
        ? null
        : p.relative(raw.sidecar!.path, from: source),
  );
}

List<Directory> _sortedSubdirs(Directory dir) {
  final dirs = dir
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where((child) => !isIgnoredDirName(p.basename(child.path)))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return dirs;
}

List<MotionPair> _detectMotionPairs(List<ScannedMedia> media) {
  final groups = <String, List<ScannedMedia>>{};
  for (final item in media) {
    final key = '${p.dirname(item.relPath)}\u0000'
        '${p.basenameWithoutExtension(item.relPath).toLowerCase()}';
    groups.putIfAbsent(key, () => []).add(item);
  }

  final pairs = <MotionPair>[];
  for (final group in groups.values) {
    final image =
        _firstWhereOrNull(group, (item) => item.kind == MediaKind.image);
    final video =
        _firstWhereOrNull(group, (item) => item.kind == MediaKind.video);
    if (image == null || video == null) continue;
    pairs.add(MotionPair(
      imageRel: image.relPath,
      videoRel: video.relPath,
      embedded: hasEmbeddedMotionMarker(File(image.absPath)),
    ));
  }
  return pairs;
}

List<DuplicateGroup> _duplicateGroups(List<ScannedMedia> media) {
  final byHash = <String, List<ScannedMedia>>{};
  for (final item in media) {
    final hash = item.sha256;
    if (hash == null) continue;
    byHash.putIfAbsent(hash, () => []).add(item);
  }

  final groups = [
    for (final entry in byHash.entries)
      if (entry.value.length > 1)
        DuplicateGroup(
          sha256: entry.key,
          size: entry.value.first.size,
          relPaths: [for (final item in entry.value) item.relPath]..sort(),
        ),
  ]..sort((a, b) => b.size.compareTo(a.size));
  return groups;
}

List<VariantGroup> _variantGroups(List<ScannedMedia> media) {
  final byBase = <String, List<ScannedMedia>>{};
  for (final item in media) {
    final base = p.basenameWithoutExtension(item.relPath).toLowerCase();
    // Imagen y video con el mismo basename son un par motion, no variantes.
    final key = '${item.kind.name}\u0000$base';
    byBase.putIfAbsent(key, () => []).add(item);
  }

  final groups = <VariantGroup>[];
  for (final entry in byBase.entries) {
    final hashes =
        entry.value.map((item) => item.sha256).whereType<String>().toSet();
    if (hashes.length > 1) {
      groups.add(VariantGroup(
        basename: p.basenameWithoutExtension(entry.value.first.relPath),
        relPaths: [for (final item in entry.value) item.relPath]..sort(),
      ));
    }
  }
  groups.sort((a, b) => a.basename.compareTo(b.basename));
  return groups;
}

T? _firstWhereOrNull<T>(Iterable<T> items, bool Function(T) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}
