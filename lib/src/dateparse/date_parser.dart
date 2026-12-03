import '../util/filename.dart';

/// Fecha inferida del nombre de archivo.
class ParsedFilenameDate {
  final DateTime date;
  final bool hasTime;

  const ParsedFilenameDate(this.date, {required this.hasTime});
}

class _PatternSpec {
  final RegExp pattern;
  final bool hasTime;

  const _PatternSpec(this.pattern, {required this.hasTime});
}

/// Patrones de nombres usados por cámaras y apps de mensajería.
///
/// El orden importa: los más específicos van primero. El último es genérico
/// (`2023-01-15 …`) y solo se intenta si ningún otro matcheó.
final _patterns = <_PatternSpec>[
  _PatternSpec(
    RegExp(
        r'^WhatsApp (?:Image|Video) (\d{4})-(\d{2})-(\d{2}) at (\d{2})[.:](\d{2})[.:](\d{2})',
        caseSensitive: false),
    hasTime: true,
  ),
  _PatternSpec(
    RegExp(r'^PXL_(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})',
        caseSensitive: false),
    hasTime: true,
  ),
  _PatternSpec(
    RegExp(r'^(?:MVIMG|IMG|VID)_(\d{4})(\d{2})(\d{2})[_-](\d{2})(\d{2})(\d{2})',
        caseSensitive: false),
    hasTime: true,
  ),
  // Samsung / Google Camera: 20250110_091824
  _PatternSpec(
    RegExp(r'^(\d{4})(\d{2})(\d{2})[_-](\d{2})(\d{2})(\d{2})'),
    hasTime: true,
  ),
  _PatternSpec(
    RegExp(r'^Screenshot[_-](\d{4})(\d{2})(\d{2})[_-](\d{2})(\d{2})(\d{2})',
        caseSensitive: false),
    hasTime: true,
  ),
  _PatternSpec(
    RegExp(r'^signal-(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})(\d{2})',
        caseSensitive: false),
    hasTime: true,
  ),
  // WhatsApp: IMG-20230115-WA0001.jpg (solo fecha, sin hora)
  _PatternSpec(
    RegExp(r'^(?:IMG|VID)-(\d{4})(\d{2})(\d{2})-WA\d+', caseSensitive: false),
    hasTime: false,
  ),
  // Genérico al final: 2023-01-15, 2023-01-15 viaje.jpg
  _PatternSpec(
    RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[ _T-]|$)'),
    hasTime: false,
  ),
];

/// Intenta inferir la fecha de captura a partir del nombre del archivo.
///
/// Devuelve `null` si no hay ningún patrón conocido o si la fecha es inválida
/// (por ejemplo, `20231345_999999.jpg`).
ParsedFilenameDate? parseFilenameDate(String filename) {
  final base = stripNameSuffixes(basenameWithoutExtension(filename));
  if (base.isEmpty) return null;

  for (final spec in _patterns) {
    final match = spec.pattern.firstMatch(base);
    if (match == null) continue;
    final parsed = _buildDate(match, hasTime: spec.hasTime);
    if (parsed != null) return parsed;
  }
  return null;
}

ParsedFilenameDate? _buildDate(RegExpMatch match, {required bool hasTime}) {
  int group(int index) => int.parse(match.group(index)!);

  final year = group(1);
  final month = group(2);
  final day = group(3);
  var hour = 0;
  var minute = 0;
  var second = 0;
  if (hasTime) {
    hour = group(4);
    minute = group(5);
    second = group(6);
  }
  return _validDate(year, month, day, hour, minute, second, hasTime: hasTime);
}

ParsedFilenameDate? _validDate(
  int year,
  int month,
  int day,
  int hour,
  int minute,
  int second, {
  required bool hasTime,
}) {
  if (year < 1900 || year > 2100) return null;
  if (month < 1 || month > 12) return null;
  if (day < 1 || day > 31) return null;
  if (hour > 23 || minute > 59 || second > 59) return null;

  final date = DateTime(year, month, day, hour, minute, second);
  // DateTime normaliza fechas inválidas (30 de febrero → 2 de marzo).
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return ParsedFilenameDate(date, hasTime: hasTime);
}
