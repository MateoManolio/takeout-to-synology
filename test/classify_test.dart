import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/takeout/classify.dart';
import 'package:test/test.dart';

void main() {
  group('trailingYear', () {
    test('detecta años al final en varios idiomas', () {
      expect(trailingYear('Photos from 2019'), 2019);
      expect(trailingYear('Fotos del 2022'), 2022);
      expect(trailingYear('Fotos von 2021'), 2021);
      expect(trailingYear('Zdjęcia z 2020'), 2020);
      expect(trailingYear('2023'), 2023);
      expect(trailingYear('Photos from 2019 (1)'), 2019);
    });

    test('devuelve null sin año final', () {
      expect(trailingYear('Vacaciones'), isNull);
      expect(trailingYear('Cumple de Ana'), isNull);
      expect(trailingYear('IMG_2019'), 2019); // limitación conocida
      expect(trailingYear('1999-2004'), 2004);
    });
  });

  group('classifyFolder', () {
    test('carpeta de año: nombre y fechas coinciden', () {
      final result = classifyFolder('Photos from 2019', [
        DateTime(2019, 3, 1),
        DateTime(2019, 7, 20),
      ]);
      expect(result.kind, FolderKind.year);
      expect(result.year, 2019);
    });

    test('álbum con año en el nombre pero fechas mezcladas', () {
      final result = classifyFolder('Vacaciones 2019', [
        DateTime(2019, 3, 1),
        DateTime(2020, 1, 1),
      ]);
      expect(result.kind, FolderKind.album);
      expect(result.year, isNull);
    });

    test('álbum sin año en el nombre', () {
      final result = classifyFolder('Cumple de Ana', [DateTime(2020, 1, 1)]);
      expect(result.kind, FolderKind.album);
    });

    test('carpeta de año sin fechas: se confía en el nombre', () {
      final result = classifyFolder('Fotos del 2022', [null]);
      expect(result.kind, FolderKind.year);
      expect(result.year, 2022);
    });

    test('umbral del 80%', () {
      final dates = [
        DateTime(2019, 1, 1),
        DateTime(2019, 1, 2),
        DateTime(2019, 1, 3),
        DateTime(2019, 1, 4),
        DateTime(2020, 1, 1),
      ];
      expect(classifyFolder('Fotos 2019', dates).kind, FolderKind.year);

      final sixDates = [
        ...dates,
        DateTime(2020, 2, 2),
      ];
      expect(classifyFolder('Fotos 2019', sixDates).kind, FolderKind.album);
    });
  });

  group('findPhotosRoots', () {
    test('detecta Takeout/Google Photos (inglés)', () {
      final roots = findPhotosRoots('fixtures-synth/takeout-en');
      expect(roots, hasLength(1));
      expect(p.basename(roots.single.path), 'Google Photos');
    });

    test('detecta Takeout/Google Fotos (español)', () {
      final roots = findPhotosRoots('fixtures-synth/takeout-es');
      expect(roots, hasLength(1));
      expect(p.basename(roots.single.path), 'Google Fotos');
    });

    test('acepta la raíz de fotos directamente', () {
      final roots =
          findPhotosRoots('fixtures-synth/takeout-en/Takeout/Google Photos');
      expect(roots, hasLength(1));
      expect(Directory(roots.single.path).existsSync(), isTrue);
    });

    test('devuelve vacío si no hay estructura de fotos', () {
      final dir = Directory.systemTemp.createTempSync('t2s-roots-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'notas.txt')).writeAsStringSync('hola');
      expect(findPhotosRoots(dir.path), isEmpty);
    });
  });
}
