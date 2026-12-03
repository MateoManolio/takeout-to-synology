/// Utilidades de nombre de archivo compartidas por el parser de fechas y el
/// matcher de sidecars.
library;

final _suffixPatterns = [
  RegExp(r'\(\d+\)$'),
  RegExp(r'~\d+$'),
  RegExp(r'(?:_edited|-edited)$', caseSensitive: false),
  RegExp(r'\(edited\)$', caseSensitive: false),
];

/// Quita sufijos de duplicado/edición que agregan Google/Android/WhatsApp:
/// `(1)`, `~2`, `_edited`, `-edited`, `(edited)`.
String stripNameSuffixes(String name) {
  var current = name;
  var changed = true;
  while (changed) {
    changed = false;
    for (final pattern in _suffixPatterns) {
      final next = current.replaceFirst(pattern, '');
      if (next != current) {
        current = next;
        changed = true;
      }
    }
  }
  return current;
}

/// Devuelve el nombre sin la última extensión (`IMG_1.jpg` → `IMG_1`).
String basenameWithoutExtension(String filename) {
  final dot = filename.lastIndexOf('.');
  return dot > 0 ? filename.substring(0, dot) : filename;
}
