import 'dart:convert';
import 'dart:io';

/// Hash de un archivo ya calculado, con la firma (tamaño + mtime) que lo
/// valida. Si el archivo cambia, la entrada se descarta.
class CachedHash {
  final int size;
  final int modifiedMs;
  final String sha256;

  const CachedHash({
    required this.size,
    required this.modifiedMs,
    required this.sha256,
  });
}

/// Cache de hashes de un staging para que las corridas reanudadas no
/// re-hasheen toda la biblioteca.
class ScanHashCache {
  final File? file;
  final Map<String, CachedHash> entries;
  int hits = 0;
  bool dirty = false;

  ScanHashCache(this.file, this.entries);

  factory ScanHashCache.load(File? file) {
    if (file == null || !file.existsSync()) {
      return ScanHashCache(file, {});
    }
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return ScanHashCache(file, {});
      final rawEntries = decoded['entries'];
      if (rawEntries is! Map<String, dynamic>) {
        return ScanHashCache(file, {});
      }
      final entries = <String, CachedHash>{};
      for (final entry in rawEntries.entries) {
        final value = entry.value;
        if (value is! Map<String, dynamic>) continue;
        final size = value['size'];
        final modifiedMs = value['modifiedMs'];
        final sha256 = value['sha256'];
        if (size is int && modifiedMs is int && sha256 is String) {
          entries[entry.key] = CachedHash(
            size: size,
            modifiedMs: modifiedMs,
            sha256: sha256,
          );
        }
      }
      return ScanHashCache(file, entries);
    } catch (_) {
      return ScanHashCache(file, {});
    }
  }

  String? lookup(String relPath, {required int size, required int modifiedMs}) {
    final entry = entries[relPath];
    if (entry == null) return null;
    if (entry.size != size || entry.modifiedMs != modifiedMs) return null;
    hits++;
    return entry.sha256;
  }

  void store(
    String relPath, {
    required int size,
    required int modifiedMs,
    required String sha256,
  }) {
    entries[relPath] = CachedHash(
      size: size,
      modifiedMs: modifiedMs,
      sha256: sha256,
    );
    dirty = true;
  }

  void save() {
    final target = file;
    if (target == null || !dirty) return;
    target.parent.createSync(recursive: true);
    final temp = File('${target.path}.tmp');
    temp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'entries': {
          for (final entry in entries.entries)
            entry.key: {
              'size': entry.value.size,
              'modifiedMs': entry.value.modifiedMs,
              'sha256': entry.value.sha256,
            },
        },
      }),
    );
    temp.renameSync(target.path);
    dirty = false;
  }
}
