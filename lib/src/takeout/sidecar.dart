import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/filename.dart';

/// Índice de sidecars JSON de un directorio, con matching por las convenciones
/// que exporta Google Takeout:
///
/// - `IMG.jpg.json` (vieja)
/// - `IMG.json` (sin extensión)
/// - `IMG.jpg.supplemental-metadata.json` (nueva)
/// - variantes con sufijos `(1)` en el nombre del media
/// - nombres truncados a 46 caracteres para archivos largos
/// - case-insensitive
class SidecarIndex {
  final Map<String, File> _byLowerName;

  SidecarIndex(Iterable<File> files)
      : _byLowerName = {
          for (final file in files)
            if (p.extension(file.path).toLowerCase() == '.json')
              p.basename(file.path).toLowerCase(): file,
        };

  /// Busca el sidecar que corresponde a [media], o `null` si no hay.
  File? findFor(File media) {
    final name = p.basename(media.path).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return null;
    final base = name.substring(0, dot);
    final extension = name.substring(dot);
    final stripped = stripNameSuffixes(base);

    final candidates = <String>{
      '$name.supplemental-metadata.json',
      '$name.json',
      '$base.supplemental-metadata.json',
      '$base.json',
    };
    if (stripped != base) {
      candidates.addAll([
        '$stripped.supplemental-metadata.json',
        '$stripped.json',
        '$stripped$extension.supplemental-metadata.json',
        '$stripped$extension.json',
      ]);
    }
    if (base.length > 46) {
      final truncated = base.substring(0, 46);
      candidates.addAll([
        '$truncated.json',
        '$truncated.supplemental-metadata.json',
      ]);
    }

    for (final candidate in candidates) {
      final sidecar = _byLowerName[candidate];
      if (sidecar != null) return sidecar;
    }
    return null;
  }
}
