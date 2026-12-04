import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';
import '../migrate/manifest.dart';
import 'client.dart';

/// Un espacio de Synology Photos: carpeta personal de una cuenta o el espacio
/// compartido.
class SynologySpace {
  final String root;
  final bool shared;
  final SynologyCredentials credentials;

  const SynologySpace({
    required this.root,
    required this.shared,
    required this.credentials,
  });
}

class AlbumEntry {
  final String album;
  final String relPath;
  final String filename;
  final int size;
  final String sourceUser;

  const AlbumEntry({
    required this.album,
    required this.relPath,
    required this.filename,
    required this.size,
    required this.sourceUser,
  });
}

class SpaceAlbumsPlan {
  final SynologySpace space;
  final Map<String, List<AlbumEntry>> albums;
  final List<String> warnings;

  const SpaceAlbumsPlan({
    required this.space,
    required this.albums,
    required this.warnings,
  });
}

/// Arma el plan de álbumes de un espacio leyendo su manifiesto.
///
/// Los duplicados de otra cuenta se resuelven si el archivo canónico vive
/// dentro de este espacio (por ejemplo, el espacio compartido); si está en el
/// espacio personal de otra cuenta, no se puede agregar y se avisa.
SpaceAlbumsPlan buildSpaceAlbumsPlan(SynologySpace space) {
  final rootAbs = p.absolute(space.root);
  final manifest =
      ManifestLog(File(p.join(space.root, '.t2s', 'manifest.jsonl')));
  final byAlbum = <String, Map<String, AlbumEntry>>{};
  final warnings = <String>[];

  String? relativeInside(String? path) {
    if (path == null || path.isEmpty) return null;
    final abs = p.absolute(path);
    if (abs != rootAbs && !p.isWithin(rootAbs, abs)) return null;
    return p.relative(abs, from: rootAbs);
  }

  for (final entry in manifest.load()) {
    if (entry.albums.isEmpty) continue;

    String? rel;
    if (entry.action == 'imported' || entry.action == 'skipped-existing') {
      rel = relativeInside(entry.destRel == null
          ? null
          : p.join(entry.destRoot, entry.destRel!));
    } else if (entry.action == 'skipped-duplicate') {
      rel = relativeInside(entry.duplicateOf);
      if (rel == null) {
        warnings
            .add('${entry.src}: la copia vive en el espacio personal de otra '
                'cuenta; no se puede agregar a un álbum de este espacio.');
        continue;
      }
    } else {
      continue;
    }
    if (rel == null || rel.isEmpty) continue;

    for (final album in entry.albums) {
      final members = byAlbum.putIfAbsent(album, () => {});
      final relPath = rel;
      members.putIfAbsent(
        relPath,
        () => AlbumEntry(
          album: album,
          relPath: relPath,
          filename: p.basename(relPath),
          size: entry.destSize ?? entry.size,
          sourceUser: entry.sourceUser,
        ),
      );
    }
  }

  return SpaceAlbumsPlan(
    space: space,
    albums: {
      for (final entry in byAlbum.entries)
        entry.key: entry.value.values.toList(),
    },
    warnings: warnings,
  );
}

class AlbumsRunOptions {
  final bool apply;
  final int batchSize;
  final Duration wait;
  final Duration pollInterval;

  const AlbumsRunOptions({
    this.apply = false,
    this.batchSize = 100,
    this.wait = Duration.zero,
    this.pollInterval = const Duration(seconds: 2),
  });
}

class AlbumRunSummary {
  final String album;
  final bool shared;
  final bool existed;
  final bool created;
  final int planned;
  final int matched;
  final int added;
  final List<String> missing;

  const AlbumRunSummary({
    required this.album,
    required this.shared,
    required this.existed,
    required this.created,
    required this.planned,
    required this.matched,
    required this.added,
    required this.missing,
  });

  Map<String, Object?> toJson() => {
        'album': album,
        'shared': shared,
        'existed': existed,
        'created': created,
        'planned': planned,
        'matched': matched,
        'added': added,
        'missing': missing,
      };
}

class SpaceRunResult {
  final SynologySpace space;
  final List<AlbumRunSummary> albums;
  final List<String> warnings;
  final String? error;

  const SpaceRunResult({
    required this.space,
    required this.albums,
    required this.warnings,
    required this.error,
  });

  Map<String, Object?> toJson() => {
        'root': space.root,
        'shared': space.shared,
        'user': space.credentials.username,
        'warnings': warnings,
        if (error != null) 'error': error,
        'albums': [for (final album in albums) album.toJson()],
      };
}

class AlbumsRunResult {
  final bool applied;
  final List<SpaceRunResult> spaces;
  final Duration elapsed;

  const AlbumsRunResult({
    required this.applied,
    required this.spaces,
    required this.elapsed,
  });

  int get created => spaces.fold(
      0, (sum, space) => sum + space.albums.where((a) => a.created).length);
  int get added => spaces.fold(
      0, (sum, space) => sum + space.albums.fold(0, (s, a) => s + a.added));
  int get missing => spaces.fold(
      0,
      (sum, space) =>
          sum + space.albums.fold(0, (s, a) => s + a.missing.length));
  int get errors => spaces.where((space) => space.error != null).length;
}

/// Ejecuta el plan de álbumes contra Synology Photos.
///
/// Recibe una [SynologyClient] por espacio (se puede inyectar en tests) y
/// degrada por espacio: si un login o una llamada falla, registra el error y
/// sigue con el resto.
Future<AlbumsRunResult> runAlbums({
  required List<SynologySpace> spaces,
  required Uri baseUri,
  AlbumsRunOptions options = const AlbumsRunOptions(),
  SynologyClient Function(Uri baseUri)? clientFactory,
  Logger? logger,
}) async {
  final stopwatch = Stopwatch()..start();
  final factory = clientFactory ?? (uri) => SynologyClient(baseUri: uri);
  final results = <SpaceRunResult>[];

  for (final space in spaces) {
    final plan = buildSpaceAlbumsPlan(space);
    final warnings = [...plan.warnings];

    if (space.shared) {
      warnings.add('Synology Photos no expone álbumes para el espacio '
          'compartido en esta versión de DSM; las fotos quedan organizadas '
          'por carpetas en ${space.root}.');
      results.add(SpaceRunResult(
        space: space,
        albums: const [],
        warnings: warnings,
        error: null,
      ));
      continue;
    }

    final client = factory(baseUri);
    try {
      await client.login(space.credentials);
      final albums = await _runSpace(
        client: client,
        plan: plan,
        options: options,
        logger: logger,
      );
      results.add(SpaceRunResult(
        space: space,
        albums: albums,
        warnings: warnings,
        error: null,
      ));
    } on Object catch (error) {
      results.add(SpaceRunResult(
        space: space,
        albums: const [],
        warnings: warnings,
        error: '$error',
      ));
    } finally {
      await client.logout();
      client.close();
    }
  }

  stopwatch.stop();
  return AlbumsRunResult(
    applied: options.apply,
    spaces: results,
    elapsed: stopwatch.elapsed,
  );
}

Future<List<AlbumRunSummary>> _runSpace({
  required SynologyClient client,
  required SpaceAlbumsPlan plan,
  required AlbumsRunOptions options,
  Logger? logger,
}) async {
  final existing = await client.listAlbums(shared: plan.space.shared);
  final albumIds = <String, int>{};
  for (final album in existing) {
    albumIds.putIfAbsent(album.name, () => album.id);
  }

  final summaries = <AlbumRunSummary>[];
  for (final entry in plan.albums.entries) {
    final albumName = entry.key;
    final items = entry.value;

    final existedBefore = albumIds.containsKey(albumName);
    var albumId = albumIds[albumName];
    var created = false;
    if (albumId == null && options.apply) {
      final album =
          await client.createAlbum(albumName, shared: plan.space.shared);
      albumId = album.id;
      albumIds[albumName] = album.id;
      created = true;
      logger?.info('  Álbum creado: $albumName (id ${album.id})');
    }

    final matched = <int>[];
    final missing = <String>[];
    final folderIds = <String, int>{};
    final photosByFolder = <int, List<SynologyPhoto>>{};

    for (final item in items) {
      final directory = p.dirname(item.relPath);
      final segments = directory == '.' ? <String>[] : p.split(directory);
      final folderKey = segments.join('/');

      var folderId = folderIds[folderKey];
      if (folderId == null) {
        folderId = await client.resolveFolderId(
          segments,
          shared: plan.space.shared,
        );
        folderIds[folderKey] = folderId;
      }

      var photos = photosByFolder[folderId] ??= await client.listPhotosInFolder(
        folderId,
        shared: plan.space.shared,
      );

      var match = _match(photos, item);
      if (match == null && options.wait > Duration.zero) {
        final deadline = DateTime.now().add(options.wait);
        while (match == null && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(options.pollInterval);
          photos = await client.listPhotosInFolder(
            folderId,
            shared: plan.space.shared,
          );
          photosByFolder[folderId] = photos;
          match = _match(photos, item);
        }
      }

      if (match == null) {
        missing.add(item.relPath);
      } else {
        matched.add(match.id);
      }
    }

    if (options.apply && albumId != null && matched.isNotEmpty) {
      await client.addToAlbum(
        albumId,
        matched,
        shared: plan.space.shared,
        batchSize: options.batchSize,
      );
      logger?.info('  Álbum $albumName: ${matched.length} fotos agregadas');
    }

    summaries.add(AlbumRunSummary(
      album: albumName,
      shared: plan.space.shared,
      existed: existedBefore,
      created: created,
      planned: items.length,
      matched: matched.length,
      added: options.apply ? matched.length : 0,
      missing: missing,
    ));
  }
  return summaries;
}

SynologyPhoto? _match(List<SynologyPhoto> photos, AlbumEntry item) {
  SynologyPhoto? fallback;
  for (final photo in photos) {
    if (photo.filename != item.filename) continue;
    if (photo.size == null || photo.size == item.size) return photo;
    fallback ??= photo;
  }
  return fallback;
}
