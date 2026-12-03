import 'dart:convert';
import 'dart:io';

import 'package:takeout_to_synology/src/report/report.dart';
import 'package:takeout_to_synology/src/scan/scanner.dart';
import 'package:takeout_to_synology/src/takeout/classify.dart';
import 'package:test/test.dart';

void main() {
  const enSource = 'fixtures-synth/takeout-en';
  const esSource = 'fixtures-synth/takeout-es';

  setUpAll(() {
    // mtime determinista para el caso "sin fecha en el nombre".
    final file =
        File('$enSource/Takeout/Google Photos/Photos from 2019/IMG_1234.jpg');
    if (file.existsSync()) {
      file.setLastModifiedSync(DateTime(2018, 3, 10, 12));
    }
  });

  group('scan takeout en inglés', () {
    late ScanResult result;

    setUpAll(() async {
      result = await scanDirectory(source: enSource);
    });

    test('cuenta imágenes y videos', () {
      expect(result.media, hasLength(8));
      expect(result.imageCount, 7);
      expect(result.videoCount, 1);
    });

    test('clasifica la carpeta de año y el álbum', () {
      final folders = {
        for (final folder in result.folders) folder.name: folder
      };
      expect(folders['Photos from 2019']!.kind, FolderKind.year);
      expect(folders['Photos from 2019']!.year, 2019);
      expect(folders['Vacaciones 2019']!.kind, FolderKind.album);
    });

    test('resuelve fechas por sidecar, nombre y mtime', () {
      final counts = result.dateSourceCounts;
      expect(counts[DateSource.sidecar], 2);
      expect(counts[DateSource.filename], 5);
      expect(counts[DateSource.fileMtime], 1);
      expect(counts[DateSource.unknown] ?? 0, 0);
    });

    test('usa el photoTakenTime del sidecar', () {
      final media = result.media.firstWhere((item) =>
          item.relPath.endsWith('Photos from 2019/IMG_20190715_101500.jpg'));
      expect(media.date.source, DateSource.sidecar);
      expect(media.date.takenAt, DateTime.utc(2019, 7, 20, 8));
      expect(media.sidecarRel, isNotNull);
    });

    test('detecta el motion photo embebido y el MP4 duplicado', () {
      expect(result.motionPairs, hasLength(1));
      final pair = result.motionPairs.single;
      expect(pair.embedded, isTrue);
      expect(pair.imageRel, endsWith('MVIMG_20190716_120000.jpg'));
      expect(pair.videoRel, endsWith('MVIMG_20190716_120000.mp4'));
    });

    test('detecta duplicados exactos entre carpeta de año y álbum', () {
      expect(result.duplicates, hasLength(1));
      final group = result.duplicates.single;
      expect(group.relPaths, hasLength(2));
      expect(group.relPaths.any((path) => path.contains('Photos from 2019')),
          isTrue);
      expect(group.relPaths.any((path) => path.contains('Vacaciones 2019')),
          isTrue);
    });

    test('detecta variantes con el mismo nombre y distinto contenido', () {
      expect(result.variants, hasLength(1));
      expect(result.variants.single.basename, 'IMG_20190715_101500');
      expect(result.variants.single.relPaths, hasLength(2));
    });

    test('reporta sidecars huérfanos', () {
      expect(result.orphanSidecars, hasLength(1));
      expect(result.orphanSidecars.single, endsWith('huerfano.jpg.json'));
    });

    test('asigna pertenencia a álbum', () {
      final albumMedia =
          result.media.where((item) => item.album == 'Vacaciones 2019');
      expect(albumMedia, hasLength(3));
    });

    test('los medios de la carpeta de año llevan su año', () {
      final yearMedia = result.media
          .where((item) => item.relPath.contains('Photos from 2019'));
      expect(yearMedia.every((item) => item.yearFolder == 2019), isTrue);
    });
  });

  group('scan takeout en español', () {
    late ScanResult result;

    setUpAll(() async {
      result = await scanDirectory(source: esSource);
    });

    test('detecta Google Fotos y clasifica las carpetas', () {
      expect(result.photosRoots.single, contains('Google Fotos'));
      final folders = {
        for (final folder in result.folders) folder.name: folder
      };
      expect(folders['Fotos del 2022']!.kind, FolderKind.year);
      expect(folders['Cumple 2022']!.kind, FolderKind.album);
    });

    test('WhatsApp: fecha sin hora desde el nombre', () {
      final media = result.media
          .firstWhere((item) => item.relPath.contains('IMG-20220115-WA0001'));
      expect(media.date.source, DateSource.filename);
      expect(media.date.hasTime, isFalse);
      expect(media.date.takenAt!.year, 2022);
      expect(media.date.takenAt!.month, 1);
      expect(media.date.takenAt!.day, 15);
    });

    test('par de video sin motion embebido', () {
      expect(result.motionPairs, hasLength(1));
      expect(result.motionPairs.single.embedded, isFalse);
      expect(result.motionPairs.single.imageRel,
          endsWith('PXL_20220118_090000.jpg'));
    });
  });

  test('--no-hash desactiva duplicados y variantes', () async {
    final result = await scanDirectory(source: enSource, hashFiles: false);
    expect(result.media.every((item) => item.sha256 == null), isTrue);
    expect(result.duplicates, isEmpty);
    expect(result.variants, isEmpty);
  });

  test('la cache de hashes evita re-hashear en la segunda corrida', () async {
    final temp = Directory.systemTemp.createTempSync('t2s-scan-cache-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final cachePath = '${temp.path}/scan-hashes.json';

    final first =
        await scanDirectory(source: enSource, hashCachePath: cachePath);
    expect(first.hashCacheHits, 0);

    final second =
        await scanDirectory(source: enSource, hashCachePath: cachePath);
    expect(second.hashCacheHits, second.media.length);
  });

  test('el reporte JSON contiene el resumen y todos los medios', () async {
    final result = await scanDirectory(source: enSource);
    final dir = Directory.systemTemp.createTempSync('t2s-report-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/report.json';

    writeScanReportJson(result, path);
    final decoded =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

    expect(decoded['tool'], 't2s');
    final summary = decoded['summary'] as Map<String, dynamic>;
    expect(summary['media'], 8);
    expect(summary['images'], 7);
    expect((summary['byDateSource'] as Map<String, dynamic>)['sidecar'], 2);
    expect((decoded['media'] as List).length, 8);
    expect((decoded['motionPairs'] as List).length, 1);
  });

  test('falla con mensaje claro si no hay estructura de Photos', () async {
    final dir = Directory.systemTemp.createTempSync('t2s-scan-');
    addTearDown(() => dir.deleteSync(recursive: true));
    await expectLater(
      scanDirectory(source: dir.path),
      throwsA(isA<StateError>()),
    );
  });
}
