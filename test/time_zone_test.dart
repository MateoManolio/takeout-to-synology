import 'package:takeout_to_synology/src/normalize/time_zone.dart';
import 'package:test/test.dart';

void main() {
  group('TimeZoneContext', () {
    test('instante UTC → hora local y offset', () {
      final context = TimeZoneContext(name: 'America/Argentina/Buenos_Aires');
      final clock = context.fromInstant(DateTime.utc(2020, 1, 1, 12));

      expect(clock.wallTime, DateTime(2020, 1, 1, 9));
      expect(clock.instantUtc, DateTime.utc(2020, 1, 1, 12));
      expect(clock.offset, '-03:00');
    });

    test('hora local → instante UTC', () {
      final context = TimeZoneContext(name: 'America/Argentina/Buenos_Aires');
      final clock = context.fromWallTime(DateTime(2020, 1, 1, 9));

      expect(clock.instantUtc, DateTime.utc(2020, 1, 1, 12));
      expect(clock.wallTime, DateTime(2020, 1, 1, 9));
      expect(clock.offset, '-03:00');
    });

    test('respeta el horario de verano', () {
      final context = TimeZoneContext(name: 'Europe/Madrid');
      final summer = context.fromInstant(DateTime.utc(2020, 7, 1, 10));
      final winter = context.fromInstant(DateTime.utc(2020, 1, 1, 10));

      expect(summer.wallTime, DateTime(2020, 7, 1, 12));
      expect(summer.offset, '+02:00');
      expect(winter.wallTime, DateTime(2020, 1, 1, 11));
      expect(winter.offset, '+01:00');
    });

    test('zona inválida lanza FormatException', () {
      expect(
        () => TimeZoneContext(name: 'Martian/Base'),
        throwsFormatException,
      );
    });

    test('sin zona usa la del sistema sin romper', () {
      final context = TimeZoneContext();
      final clock = context.fromInstant(DateTime.utc(2020, 1, 1, 12));
      expect(clock.instantUtc, DateTime.utc(2020, 1, 1, 12));
      expect(clock.wallTime.year, 2020);
      expect(clock.offset, matches(RegExp(r'^[+-]\d{2}:\d{2}$')));
    });
  });

  test('formatExifDate', () {
    expect(
        formatExifDate(DateTime(2020, 1, 2, 3, 4, 5)), '2020:01:02 03:04:05');
  });
}
