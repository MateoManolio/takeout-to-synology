import 'package:takeout_to_synology/src/migrate/glob.dart';
import 'package:takeout_to_synology/src/migrate/template.dart';
import 'package:takeout_to_synology/src/normalize/time_zone.dart';
import 'package:test/test.dart';

void main() {
  group('globToRegExp', () {
    test('* matchea cualquier secuencia y ? un carácter', () {
      expect(globToRegExp('Vacaciones*').hasMatch('Vacaciones en Bariloche'),
          isTrue);
      expect(globToRegExp('Vacaciones*').hasMatch('Cumple'), isFalse);
      expect(globToRegExp('202?').hasMatch('2023'), isTrue);
      expect(globToRegExp('202?').hasMatch('20234'), isFalse);
      expect(globToRegExp('Foto (1)').hasMatch('Foto (1)'), isTrue);
    });

    test('matchesAnyGlob', () {
      final patterns = compileAlbumGlobs(['Vacaciones*', 'Navidad']);
      expect(matchesAnyGlob('Vacaciones 2019', patterns), isTrue);
      expect(matchesAnyGlob('Navidad', patterns), isTrue);
      expect(matchesAnyGlob('Cumple', patterns), isFalse);
    });
  });

  group('renderFolderTemplate', () {
    final clock = WallClock(
      wallTime: DateTime(2019, 7, 14, 9, 18, 24),
      instantUtc: DateTime.utc(2019, 7, 14, 12, 18, 24),
      offset: '-03:00',
      hasTime: true,
    );

    test('{yyyy}/{yyyy-MM}', () {
      expect(
        renderFolderTemplate('{yyyy}/{yyyy-MM}',
            clock: clock, albums: const []),
        '2019/2019-07',
      );
    });

    test('{yyyy}', () {
      expect(renderFolderTemplate('{yyyy}', clock: clock, albums: const []),
          '2019');
    });

    test('acepta {MM}/{DD} como alias de mes y día', () {
      expect(
        renderFolderTemplate('{yyyy}/{MM}/{dd}',
            clock: clock, albums: const []),
        '2019/07/14',
      );
      expect(
        renderFolderTemplate('{yyyy}/{MM}/{DD}',
            clock: clock, albums: const []),
        '2019/07/14',
      );
    });

    test('flat y vacío dejan todo en la raíz', () {
      expect(renderFolderTemplate('flat', clock: clock, albums: const []), '');
      expect(renderFolderTemplate('', clock: clock, albums: const []), '');
    });

    test('{album} se sanitiza', () {
      expect(
        renderFolderTemplate(
          '{album}',
          clock: clock,
          albums: const ['Vacaciones/2019'],
        ),
        'Vacaciones_2019',
      );
    });

    test('sin fecha usa date-unknown', () {
      expect(renderFolderTemplate('{yyyy}', clock: null, albums: const []),
          'date-unknown');
    });

    test('no permite escapar del destino', () {
      final rendered = renderFolderTemplate(
        '{album}',
        clock: clock,
        albums: const ['../../etc'],
      );
      expect(rendered.split('/'), isNot(contains('..')));
    });
  });

  test('sanitizeSegment limpia caracteres inválidos y puntos finales', () {
    expect(sanitizeSegment('a/b:c'), 'a_b_c');
    expect(sanitizeSegment('carpeta... '), 'carpeta');
    expect(sanitizeSegment(''), '_');
    expect(sanitizeSegment('..'), '_');
  });
}
