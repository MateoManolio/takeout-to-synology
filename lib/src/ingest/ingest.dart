import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../logger.dart';

/// Resultado de extraer un zip.
class ZipOutcome {
  final String name;
  bool skipped;
  int entries = 0;
  int extracted = 0;
  int existing = 0;
  int renamed = 0;
  final List<String> errors = [];

  ZipOutcome({required this.name, this.skipped = false});
}

/// Resultado de una corrida de ingesta.
class IngestResult {
  final String source;
  final String staging;
  final List<ZipOutcome> zips;

  const IngestResult({
    required this.source,
    required this.staging,
    required this.zips,
  });

  int get extractedCount => zips.fold(0, (sum, zip) => sum + zip.extracted);
  int get existingCount => zips.fold(0, (sum, zip) => sum + zip.existing);
  int get renamedCount => zips.fold(0, (sum, zip) => sum + zip.renamed);
  int get errorCount => zips.fold(0, (sum, zip) => sum + zip.errors.length);
}

/// Descomprime los `*.zip` de [source] dentro de [staging], preservando el
/// árbol interno y mergeando zips que comparten rutas (los Takeout se parten
/// en varios archivos).
///
/// Es idempotente y reanudable: cada zip terminado queda marcado en
/// `<staging>/.t2s/ingest-state.json` y las entradas ya presentes no se
/// reescriben. Si una entrada existe con otro tamaño (colisión entre zips),
/// se renombra con `~N`.
Future<IngestResult> ingestZips({
  required String source,
  required String staging,
  Logger? logger,
}) async {
  final sourceDir = Directory(source);
  if (!sourceDir.existsSync()) {
    throw ArgumentError('No existe el directorio de origen: $source');
  }

  final zipFiles =
      sourceDir.listSync(followLinks: false).whereType<File>().where((file) {
    final name = p.basename(file.path);
    return p.extension(name).toLowerCase() == '.zip' && !name.startsWith('._');
  }).toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  Directory(staging).createSync(recursive: true);
  final stateFile = File(p.join(staging, '.t2s', 'ingest-state.json'));
  final state = _IngestState.load(stateFile);

  final outcomes = <ZipOutcome>[];
  for (final zip in zipFiles) {
    final outcome = _ingestZip(
      zip: zip,
      staging: staging,
      state: state,
      logger: logger,
    );
    outcomes.add(outcome);
    state.save(stateFile);
  }

  return IngestResult(source: source, staging: staging, zips: outcomes);
}

ZipOutcome _ingestZip({
  required File zip,
  required String staging,
  required _IngestState state,
  Logger? logger,
}) {
  final name = p.basename(zip.path);
  final outcome = ZipOutcome(name: name);
  final stat = zip.statSync();

  final previous = state.zips[name];
  if (previous != null &&
      previous.done &&
      previous.size == stat.size &&
      previous.modifiedMs == stat.modified.millisecondsSinceEpoch) {
    outcome.skipped = true;
    logger?.debug('  $name: ya extraído, se saltea');
    return outcome;
  }

  logger?.info('  $name: extrayendo…');
  InputFileStream? input;
  try {
    input = InputFileStream(zip.path);
    final directory = ZipDirectory()..read(input);
    for (final header in directory.fileHeaders) {
      final entryName = header.filename.replaceAll('\\', '/');
      if (entryName.isEmpty || entryName.endsWith('/')) continue;
      if (entryName.startsWith('__MACOSX/') ||
          p.basename(entryName) == '.DS_Store') {
        continue;
      }
      outcome.entries++;

      final relative = p.normalize(entryName);
      if (p.isAbsolute(relative) ||
          relative == '..' ||
          relative.startsWith('../')) {
        outcome.errors.add('entrada insegura ignorada: $entryName');
        continue;
      }

      final targetPath = p.join(staging, relative);
      final target = File(targetPath);
      if (target.existsSync()) {
        if (target.statSync().size == header.uncompressedSize) {
          outcome.existing++;
          continue;
        }
        try {
          _extractEntry(header, _uniquePath(targetPath));
          outcome.renamed++;
        } catch (error) {
          outcome.errors.add('$entryName: $error');
        }
        continue;
      }

      try {
        _extractEntry(header, targetPath);
        outcome.extracted++;
      } catch (error) {
        outcome.errors.add('$entryName: $error');
      }
    }
  } catch (error) {
    outcome.errors.add('zip: $error');
  } finally {
    input?.closeSync();
  }

  state.zips[name] = _ZipState(
    size: stat.size,
    modifiedMs: stat.modified.millisecondsSinceEpoch,
    done: outcome.errors.isEmpty,
  );
  return outcome;
}

void _extractEntry(ZipFileHeader header, String targetPath) {
  final archiveFile = header.file;
  if (archiveFile == null) {
    throw StateError('entrada dañada: ${header.filename}');
  }

  final target = File(targetPath);
  target.parent.createSync(recursive: true);
  final part = File('$targetPath.t2s-part');
  final output = OutputFileStream(part.path);
  try {
    archiveFile.write(output);
    output.closeSync();
    part.renameSync(targetPath);
  } catch (_) {
    try {
      output.closeSync();
    } catch (_) {
      // El stream ya puede estar cerrado.
    }
    if (part.existsSync()) part.deleteSync();
    rethrow;
  }
}

String _uniquePath(String path) {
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

class _IngestState {
  static const _version = 1;

  final Map<String, _ZipState> zips;

  _IngestState([Map<String, _ZipState>? zips]) : zips = zips ?? {};

  factory _IngestState.load(File file) {
    if (!file.existsSync()) return _IngestState();
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return _IngestState();
      final entries = decoded['zips'];
      if (entries is! Map<String, dynamic>) return _IngestState();
      final zips = <String, _ZipState>{};
      for (final entry in entries.entries) {
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          zips[entry.key] = _ZipState.fromJson(value);
        }
      }
      return _IngestState(zips);
    } catch (_) {
      return _IngestState();
    }
  }

  void save(File file) {
    file.parent.createSync(recursive: true);
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'version': _version,
        'zips': {
          for (final entry in zips.entries) entry.key: entry.value.toJson(),
        },
      }),
    );
    temp.renameSync(file.path);
  }
}

class _ZipState {
  final int size;
  final int modifiedMs;
  final bool done;

  const _ZipState({
    required this.size,
    required this.modifiedMs,
    required this.done,
  });

  factory _ZipState.fromJson(Map<String, dynamic> json) => _ZipState(
        size: json['size'] is int ? json['size'] as int : 0,
        modifiedMs: json['modifiedMs'] is int ? json['modifiedMs'] as int : 0,
        done: json['done'] == true,
      );

  Map<String, Object?> toJson() => {
        'size': size,
        'modifiedMs': modifiedMs,
        'done': done,
      };
}
