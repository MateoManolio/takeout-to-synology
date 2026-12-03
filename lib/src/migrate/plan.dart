import 'dart:io';

import 'package:path/path.dart' as p;

import '../normalize/resolve_clock.dart';
import '../normalize/time_zone.dart';
import '../scan/scanner.dart';
import '../takeout/media.dart';
import '../takeout/sidecar_metadata.dart';
import 'glob.dart';
import 'manifest.dart';
import 'template.dart';

/// Un archivo a importar (o saltear) con su destino resuelto.
class PlannedMedia {
  /// Medio representativo del grupo (todas las ocurrencias tienen el mismo
  /// contenido).
  final ScannedMedia media;
  final String sha256;
  final int size;
  final List<String> occurrences;
  final List<String> albums;
  final String destRoot;

  /// Ruta relativa al destino; puede cambiar si hay colisión en disco.
  String targetRel;
  final String? duplicateOf;
  final bool motionDuplicate;

  /// SHA-256 del JPG del par, para saber si el video se puede archivar/purgar.
  final String? motionImageSha;
  final WallClock clock;
  final SidecarMetadata? sidecar;
  final bool isVideo;

  PlannedMedia({
    required this.media,
    required this.sha256,
    required this.size,
    required this.occurrences,
    required this.albums,
    required this.destRoot,
    required this.targetRel,
    required this.duplicateOf,
    required this.motionDuplicate,
    required this.motionImageSha,
    required this.clock,
    required this.sidecar,
    required this.isVideo,
  });
}

class MigrationPlan {
  final List<PlannedMedia> media;
  final List<String> warnings;

  const MigrationPlan({required this.media, required this.warnings});
}

/// Arma el plan de migración de un scan: agrupa por hash, decide el destino
/// (personal o compartido), aplica la política de motion photos y resuelve
/// colisiones de nombres dentro del plan.
MigrationPlan buildMigrationPlan({
  required ScanResult scan,
  required String destRoot,
  required String? sharedRoot,
  required List<String> sharedAlbums,
  required String folderTemplate,
  required String motionPolicy,
  required TimeZoneContext timezone,
  required ImportRegistry registry,
}) {
  final warnings = <String>[];
  final albumPatterns = compileAlbumGlobs(sharedAlbums);

  final byRel = <String, ScannedMedia>{
    for (final item in scan.media) item.relPath: item,
  };

  // Video suelto de un motion photo con el video ya embebido → duplicado.
  // Solo se saltea en `detect` y `mux`; con `keep` se importa el par.
  final skippedVideos = <String, String?>{};
  if (motionPolicy != 'keep') {
    if (motionPolicy == 'mux') {
      warnings.add('motion_policy = "mux" todavía no está implementado: los '
          'pares sin video embebido se importan como imagen + video.');
    }
    for (final pair in scan.motionPairs) {
      if (!pair.embedded) continue;
      skippedVideos[pair.videoRel] = byRel[pair.imageRel]?.sha256;
    }
  }

  final groups = <String, List<ScannedMedia>>{};
  final motionDuplicates = <ScannedMedia>[];
  for (final item in scan.media) {
    if (skippedVideos.containsKey(item.relPath)) {
      motionDuplicates.add(item);
      continue;
    }
    final hash = item.sha256;
    if (hash == null) continue;
    groups.putIfAbsent(hash, () => []).add(item);
  }

  final planned = <PlannedMedia>[];
  for (final entry in groups.entries) {
    final occurrences = entry.value;
    final base = occurrences.first;
    final albums = <String>{
      for (final occurrence in occurrences)
        if (occurrence.album != null) occurrence.album!,
    }.toList()
      ..sort();

    final matchesShared = albumPatterns.isNotEmpty &&
        albums.any((album) => matchesAnyGlob(album, albumPatterns));
    if (matchesShared && sharedRoot == null) {
      warnings.add('Álbum compartido sin shared_root configurado: '
          'se importa al destino personal.');
    }
    final routeRoot =
        matchesShared && sharedRoot != null ? sharedRoot : destRoot;

    final sidecar = base.sidecarRel == null
        ? null
        : SidecarMetadata.parse(File(p.join(scan.source, base.sidecarRel!)));
    final clock = wallClockFor(base.date, timezone);

    final folder = renderFolderTemplate(
      folderTemplate,
      clock: clock,
      albums: albums,
    );
    final filename = sanitizeSegment(p.basename(base.absPath));
    final targetRel = [if (folder.isNotEmpty) folder, filename].join('/');

    final existing = registry.lookup(entry.key);
    // Si el hash ya está importado en *otro* destino (otra cuenta o el espacio
    // compartido), es un duplicado. En el mismo destino se resuelve como
    // "ya existe" al importar.
    final duplicateOf = existing != null &&
            existing.destRoot != routeRoot &&
            existing.destRel != null
        ? p.join(existing.destRoot, existing.destRel!)
        : null;
    planned.add(PlannedMedia(
      media: base,
      sha256: entry.key,
      size: base.size,
      occurrences: [for (final item in occurrences) item.relPath],
      albums: albums,
      destRoot: routeRoot,
      targetRel: targetRel,
      duplicateOf: duplicateOf,
      motionDuplicate: false,
      motionImageSha: null,
      clock: clock,
      sidecar: sidecar,
      isVideo: base.kind == MediaKind.video,
    ));
  }

  for (final video in motionDuplicates) {
    planned.add(PlannedMedia(
      media: video,
      sha256: video.sha256 ?? '',
      size: video.size,
      occurrences: [video.relPath],
      albums: [if (video.album != null) video.album!]..sort(),
      destRoot: destRoot,
      targetRel: '',
      duplicateOf: null,
      motionDuplicate: true,
      motionImageSha: skippedVideos[video.relPath],
      clock: wallClockFor(video.date, timezone),
      sidecar: null,
      isVideo: true,
    ));
  }

  _resolvePlanCollisions(planned);
  return MigrationPlan(media: planned, warnings: warnings);
}

void _resolvePlanCollisions(List<PlannedMedia> planned) {
  final used = <String, String>{};
  for (final item in planned) {
    if (item.motionDuplicate) continue;
    if (item.duplicateOf != null) continue;
    var key = '${item.destRoot}|${item.targetRel.toLowerCase()}';
    if (!used.containsKey(key)) {
      used[key] = item.sha256;
      continue;
    }
    final dir = p.dirname(item.targetRel);
    final base = p.basenameWithoutExtension(item.targetRel);
    final extension = p.extension(item.targetRel);
    var index = 1;
    String candidate;
    do {
      final name = '$base~$index$extension';
      candidate = dir == '.' ? name : '$dir/$name';
      index++;
      key = '${item.destRoot}|${candidate.toLowerCase()}';
    } while (used.containsKey(key));
    item.targetRel = candidate;
    used[key] = item.sha256;
  }
}
