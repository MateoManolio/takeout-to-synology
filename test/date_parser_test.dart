import 'package:takeout_to_synology/src/dateparse/date_parser.dart';
import 'package:test/test.dart';

void main() {
  group('parseFilenameDate', () {
    void expectDate(
      String filename,
      DateTime expected, {
      required bool hasTime,
    }) {
      final parsed = parseFilenameDate(filename);
      expect(parsed, isNotNull, reason: 'no parseó $filename');
      expect(parsed!.date, expected, reason: filename);
      expect(parsed.hasTime, hasTime, reason: filename);
    }

    test('Samsung / Google Camera: 20250110_091824.jpg', () {
      expectDate(
        '20250110_091824.jpg',
        DateTime(2025, 1, 10, 9, 18, 24),
        hasTime: true,
      );
    });

    test('cámaras Android: IMG_/VID_/MVIMG_ con fecha y hora', () {
      expectDate(
        'IMG_20230115_123456.jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
      expectDate(
        'VID_20230115_123456.mp4',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
      expectDate(
        'MVIMG_20230115_123456.jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
    });

    test('Pixel: PXL_ con milisegundos', () {
      expectDate(
        'PXL_20230115_123456789.jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
    });

    test('WhatsApp: IMG-/VID- con -WA0001 (solo fecha)', () {
      expectDate(
        'IMG-20230115-WA0001.jpg',
        DateTime(2023, 1, 15),
        hasTime: false,
      );
      expectDate(
        'VID-20230115-WA0003.mp4',
        DateTime(2023, 1, 15),
        hasTime: false,
      );
      expectDate(
        'IMG-20230115-WA0001~2.jpg',
        DateTime(2023, 1, 15),
        hasTime: false,
      );
    });

    test('WhatsApp exportado como texto', () {
      expectDate(
        'WhatsApp Image 2023-01-15 at 12.34.56.jpeg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
    });

    test('capturas de pantalla y Signal', () {
      expectDate(
        'Screenshot_20230115-123456_Nombre.png',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
      expectDate(
        'signal-2023-01-15-123456.jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
    });

    test('sufijos de duplicado/edición: (1), ~2, _edited', () {
      expectDate(
        'IMG_20230115_123456(1).jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
      expectDate(
        'IMG_20230115_123456_edited.jpg',
        DateTime(2023, 1, 15, 12, 34, 56),
        hasTime: true,
      );
    });

    test('fecha ISO genérica', () {
      expectDate(
        '2023-01-15 viaje.jpg',
        DateTime(2023, 1, 15),
        hasTime: false,
      );
      expectDate(
        '2024-02-29.jpg',
        DateTime(2024, 2, 29),
        hasTime: false,
      );
    });

    test('nombres sin fecha devuelven null', () {
      expect(parseFilenameDate('IMG_1234.HEIC'), isNull);
      expect(parseFilenameDate('foto sin fecha.jpg'), isNull);
      expect(parseFilenameDate('DSC00001.JPG'), isNull);
    });

    test('fechas inválidas se rechazan', () {
      expect(parseFilenameDate('20231345_999999.jpg'), isNull);
      expect(parseFilenameDate('2023-02-29 algo.jpg'), isNull);
      expect(parseFilenameDate('2023-13-01.jpg'), isNull);
    });
  });
}
