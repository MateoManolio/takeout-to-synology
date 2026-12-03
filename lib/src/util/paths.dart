import 'dart:io';

import 'package:path/path.dart' as p;

/// Devuelve una ruta libre agregando `~N` antes de la extensión.
///
/// Evita pisar archivos existentes y no elige nombres con una extracción a
/// medias (`.t2s-part`).
String uniquePath(String path) {
  final dir = p.dirname(path);
  final base = p.basenameWithoutExtension(path);
  final extension = p.extension(path);
  var index = 1;
  while (true) {
    final candidate = p.join(dir, '$base~$index$extension');
    if (!File(candidate).existsSync() &&
        !File('$candidate.t2s-part').existsSync()) {
      return candidate;
    }
    index++;
  }
}
