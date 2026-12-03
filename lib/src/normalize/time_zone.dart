import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Fecha resuelta para escribir metadatos: hora local, instante UTC y offset.
class WallClock {
  /// Hora local "naive" (sin zona) para los tags EXIF.
  final DateTime wallTime;

  /// Instante absoluto, para los tags QuickTime (que son UTC).
  final DateTime instantUtc;

  /// Offset de la zona en formato `+HH:MM` / `-HH:MM`.
  final String offset;

  final bool hasTime;

  const WallClock({
    required this.wallTime,
    required this.instantUtc,
    required this.offset,
    required this.hasTime,
  });
}

var _timeZonesInitialized = false;

/// Conversor de fechas según la zona horaria configurada (IANA).
///
/// Si no se configura zona, usa la del sistema y los resultados dependen de
/// la máquina / el NAS. Para migraciones es recomendable fijar `tz`.
class TimeZoneContext {
  final tz.Location? _location;

  TimeZoneContext({String? name}) : _location = _resolve(name);

  static tz.Location? _resolve(String? name) {
    if (name == null || name.isEmpty) return null;
    if (!_timeZonesInitialized) {
      tzdata.initializeTimeZones();
      _timeZonesInitialized = true;
    }
    try {
      return tz.getLocation(name);
    } on tz.LocationNotFoundException {
      throw FormatException('Zona horaria inválida: "$name"');
    }
  }

  /// A partir de un instante absoluto (epoch de los sidecars, mtime).
  WallClock fromInstant(DateTime instant, {bool hasTime = true}) {
    final utc = instant.toUtc();
    if (_location != null) {
      final local = tz.TZDateTime.from(utc, _location);
      return WallClock(
        wallTime: DateTime(
          local.year,
          local.month,
          local.day,
          local.hour,
          local.minute,
          local.second,
        ),
        instantUtc: utc,
        offset: _formatOffset(local.timeZoneOffset),
        hasTime: hasTime,
      );
    }
    final local = instant.toLocal();
    return WallClock(
      wallTime: DateTime(
        local.year,
        local.month,
        local.day,
        local.hour,
        local.minute,
        local.second,
      ),
      instantUtc: utc,
      offset: _formatOffset(local.timeZoneOffset),
      hasTime: hasTime,
    );
  }

  /// A partir de una hora local "naive" (fechas inferidas del nombre).
  WallClock fromWallTime(DateTime wall, {bool hasTime = true}) {
    if (_location != null) {
      final zoned = tz.TZDateTime(
        _location,
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      );
      return WallClock(
        wallTime: wall,
        instantUtc: zoned.toUtc(),
        offset: _formatOffset(zoned.timeZoneOffset),
        hasTime: hasTime,
      );
    }
    final local = DateTime(
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    );
    return WallClock(
      wallTime: wall,
      instantUtc: local.toUtc(),
      offset: _formatOffset(local.timeZoneOffset),
      hasTime: hasTime,
    );
  }
}

String _formatOffset(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final absolute = offset.abs();
  final hours = absolute.inHours.toString().padLeft(2, '0');
  final minutes = (absolute.inMinutes % 60).toString().padLeft(2, '0');
  return '$sign$hours:$minutes';
}

/// Formatea una fecha como `YYYY:MM:DD HH:MM:SS` (formato de exiftool).
String formatExifDate(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}:${two(value.month)}:'
      '${two(value.day)} ${two(value.hour)}:${two(value.minute)}:'
      '${two(value.second)}';
}
