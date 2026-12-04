import '../normalize/time_zone.dart';

/// Renderiza el template de carpetas del destino.
///
/// Tokens: `{yyyy}`, `{yyyy-MM}`, `{mm}`, `{dd}` y `{album}`. Los valores
/// especiales `flat` (o vacío) dejan todo en la raíz.
String renderFolderTemplate(
  String template, {
  required WallClock? clock,
  required List<String> albums,
}) {
  final value = template.trim();
  if (value.isEmpty || value.toLowerCase() == 'flat') return '';
  if (clock == null) return 'date-unknown';

  final wall = clock.wallTime;
  final year = wall.year.toString().padLeft(4, '0');
  final month = wall.month.toString().padLeft(2, '0');
  final day = wall.day.toString().padLeft(2, '0');
  final albumName = albums.isEmpty ? 'sin-album' : albums.first;

  final rendered = value
      .replaceAll('{yyyy}', year)
      .replaceAll('{yyyy-MM}', '$year-$month')
      .replaceAll('{MM}', month)
      .replaceAll('{mm}', month)
      .replaceAll('{DD}', day)
      .replaceAll('{dd}', day)
      .replaceAll('{album}', sanitizeSegment(albumName));

  final segments = rendered
      .split('/')
      .map(sanitizeSegment)
      .where((segment) => segment.isNotEmpty)
      .toList();
  return segments.join('/');
}

/// Limpia un segmento de ruta para que sea válido en cualquier filesystem
/// (incluido SMB/Windows) y no permita escapar del destino.
String sanitizeSegment(String segment) {
  final cleaned = segment
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'[\x00-\x1F]'), '')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  return cleaned.isEmpty ? '_' : cleaned;
}
