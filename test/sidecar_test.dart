import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/takeout/sidecar.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('t2s-sidecar-');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  File touch(String name) =>
      File(p.join(dir.path, name))..writeAsStringSync('{}');

  group('SidecarIndex', () {
    test('encuentra .supplemental-metadata.json', () {
      final media = touch('IMG_1.jpg');
      touch('IMG_1.jpg.supplemental-metadata.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('encuentra la convención vieja IMG.jpg.json', () {
      final media = touch('IMG_1.jpg');
      touch('IMG_1.jpg.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('encuentra la convención sin extensión IMG.json', () {
      final media = touch('IMG_1.jpg');
      touch('IMG_1.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('matching case-insensitive', () {
      final media = touch('A.JPG');
      touch('a.jpg.supplemental-metadata.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('media con sufijo (1) matchea el sidecar del nombre base', () {
      final media = touch('IMG_1(1).jpg');
      touch('IMG_1.jpg.supplemental-metadata.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('nombres largos: sidecar truncado a 46 caracteres', () {
      final longName = '${'a' * 50}.jpg';
      final media = touch(longName);
      touch('${'a' * 46}.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNotNull);
    });

    test('sin sidecar devuelve null', () {
      final media = touch('IMG_2.jpg');
      touch('IMG_1.jpg.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNull);
    });

    test('no confunde un JSON que no es sidecar', () {
      final media = touch('IMG_3.jpg');
      touch('metadata.json');
      expect(SidecarIndex(dir.listSync().whereType<File>()).findFor(media),
          isNull);
    });
  });
}
