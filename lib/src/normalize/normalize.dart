import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';
import '../scan/scanner.dart';
import '../takeout/media.dart';
import '../takeout/sidecar_metadata.dart';
import 'exif_args.dart';
import 'time_zone.dart';

/// Resultado de la etapa `normalize`.
class NormalizeResult {
  final String source;
  final bool applied;
  final int total;
  final int planned;
  final int written;
  final int skipped;
  final List<String> errorMessages;
  final Map<DateSource, int> plannedBySource;
  final List<String> samples;
  final Duration elapsed;

  const NormalizeResult({
    required this.source,
    required this.applied,
    required this.total,
    required this.planned,
    required this.written,
    required this.skipped,
    required this.errorMessages,
    required this.plannedBySource,
    required this.samples,
    required this.elapsed,
  });

  int get errors => errorMessages.length;
}

class _Task {
  final ScannedMedia media;
  final List<String> args;
  final String sample;

  const _Task({required this.media, required this.args, required this.sample});
}

/// Escribe metadatos (EXIF para imágenes, QuickTime para videos) a partir de
/// los sidecars, el nombre de archivo o el mtime.
///
/// - `apply: false` (default) hace dry-run: calcula el plan y no toca archivos.
/// - Reanudable: los archivos ya procesados quedan en
///   `<source>/.t2s/normalize-state.json` y se saltean si no cambiaron.
/// - `tz` es una zona IANA (`America/Argentina/Buenos_Aires`); sin ella se usa
///   la del sistema, que en un NAS puede ser UTC.
Future<NormalizeResult> normalizeDirectory({
  required String source,
  bool apply = false,
  String? tz,
  int concurrency = 4,
  Logger? logger,
}) async {
  if (concurrency < 1) {
    throw ArgumentError('concurrency debe ser al menos 1');
  }

  final stopwatch = Stopwatch()..start();
  final context = TimeZoneContext(name: tz);
  final scan = await scanDirectory(
    source: source,
    hashFiles: false,
    logger: logger,
  );
  final journal = _NormalizeJournal.load(
    File(p.join(source, '.t2s', 'normalize-state.json')),
  );

  final tasks = <_Task>[];
  final plannedBySource = <DateSource, int>{};
  var skipped = 0;

  for (final media in scan.media) {
    final file = File(media.absPath);
    final stat = file.statSync();
    final entry = journal.files[media.relPath];
    if (entry != null &&
        entry.size == stat.size &&
        entry.modifiedMs == stat.modified.millisecondsSinceEpoch) {
      skipped++;
      continue;
    }

    final sidecar = media.sidecarRel == null
        ? null
        : SidecarMetadata.parse(File(p.join(source, media.sidecarRel!)));
    final clock = _wallClockFor(media, context);
    tasks.add(_Task(
      media: media,
      args: buildMetadataArgs(
        path: media.absPath,
        isVideo: media.kind == MediaKind.video,
        clock: clock,
        geo: sidecar?.geo,
        description: sidecar?.description,
      ),
      sample: '${media.relPath} (${media.date.source.name}) → '
          '${formatExifDate(clock.wallTime)}${clock.offset}',
    ));
    plannedBySource.update(
      media.date.source,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }

  if (!apply) {
    stopwatch.stop();
    return NormalizeResult(
      source: source,
      applied: false,
      total: scan.media.length,
      planned: tasks.length,
      written: 0,
      skipped: skipped,
      errorMessages: const [],
      plannedBySource: plannedBySource,
      samples: [for (final task in tasks.take(5)) task.sample],
      elapsed: stopwatch.elapsed,
    );
  }

  if (tasks.isNotEmpty) await _ensureExiftool();

  final errorMessages = <String>[];
  var written = 0;
  var nextIndex = 0;
  var processed = 0;

  Future<void> worker() async {
    while (nextIndex < tasks.length) {
      final task = tasks[nextIndex++];
      try {
        await _runExiftool(task.args);
        final stat = File(task.media.absPath).statSync();
        journal.files[task.media.relPath] = _JournalEntry(
          size: stat.size,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
        );
        written++;
      } on Exception catch (error) {
        errorMessages.add('${task.media.relPath}: $error');
      }
      processed++;
      if (processed % 200 == 0) {
        journal.save();
        logger?.info('  $processed/${tasks.length} archivos…');
      }
    }
  }

  await Future.wait(
      [for (var index = 0; index < concurrency; index++) worker()]);
  journal.save();
  stopwatch.stop();

  return NormalizeResult(
    source: source,
    applied: true,
    total: scan.media.length,
    planned: tasks.length,
    written: written,
    skipped: skipped,
    errorMessages: errorMessages,
    plannedBySource: plannedBySource,
    samples: const [],
    elapsed: stopwatch.elapsed,
  );
}

WallClock _wallClockFor(ScannedMedia media, TimeZoneContext context) {
  final date = media.date;
  final takenAt = date.takenAt ?? DateTime.now();
  return switch (date.source) {
    DateSource.sidecar ||
    DateSource.fileMtime ||
    DateSource.unknown =>
      context.fromInstant(takenAt, hasTime: date.hasTime),
    DateSource.filename => context.fromWallTime(takenAt, hasTime: date.hasTime),
  };
}

Future<void> _ensureExiftool() async {
  try {
    final result = await Process.run('exiftool', ['-ver']);
    if (result.exitCode != 0) {
      throw StateError('exiftool salió con código ${result.exitCode}');
    }
  } on ProcessException {
    throw StateError('exiftool no está instalado o no está en el PATH '
        '(la etapa normalize lo requiere)');
  }
}

Future<void> _runExiftool(List<String> args) async {
  final result = await Process.run('exiftool', [
    '-overwrite_original',
    '-charset',
    'filename=UTF8',
    ...args,
  ]);
  if (result.exitCode != 0) {
    final stderrText = '${result.stderr}'.trim();
    final stdoutText = '${result.stdout}'.trim();
    final message = stderrText.isNotEmpty
        ? stderrText
        : (stdoutText.isNotEmpty
            ? stdoutText
            : 'exiftool salió con código ${result.exitCode}');
    throw StateError(message);
  }
}

class _NormalizeJournal {
  static const _version = 1;

  final File file;
  final Map<String, _JournalEntry> files;

  _NormalizeJournal(this.file, this.files);

  factory _NormalizeJournal.load(File file) {
    if (!file.existsSync()) return _NormalizeJournal(file, {});
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return _NormalizeJournal(file, {});
      final entries = decoded['files'];
      if (entries is! Map<String, dynamic>) {
        return _NormalizeJournal(file, {});
      }
      final files = <String, _JournalEntry>{};
      for (final entry in entries.entries) {
        final value = entry.value;
        if (value is! Map<String, dynamic>) continue;
        final size = value['size'];
        final modifiedMs = value['modifiedMs'];
        if (size is int && modifiedMs is int) {
          files[entry.key] = _JournalEntry(size: size, modifiedMs: modifiedMs);
        }
      }
      return _NormalizeJournal(file, files);
    } catch (_) {
      return _NormalizeJournal(file, {});
    }
  }

  void save() {
    file.parent.createSync(recursive: true);
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'version': _version,
        'files': {
          for (final entry in files.entries) entry.key: entry.value.toJson(),
        },
      }),
    );
    temp.renameSync(file.path);
  }
}

class _JournalEntry {
  final int size;
  final int modifiedMs;

  const _JournalEntry({required this.size, required this.modifiedMs});

  Map<String, Object?> toJson() => {
        'size': size,
        'modifiedMs': modifiedMs,
      };
}
