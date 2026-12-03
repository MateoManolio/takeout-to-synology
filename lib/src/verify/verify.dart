import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';
import '../migrate/manifest.dart';
import '../scan/hashing.dart';
import '../scan/scanner.dart';

/// Resultado de verificar los archivos de un destino contra su manifiesto.
class VerifySpaceResult {
  final String root;
  final int lines;
  final Map<String, int> byAction;
  final int expected;
  final int present;
  final int missing;
  final int sizeMismatched;
  final int hashChecked;
  final int hashMismatched;
  final int withoutDestHash;
  final int unresolvedErrors;
  final bool problemsTruncated;
  final List<String> problems;

  const VerifySpaceResult({
    required this.root,
    required this.lines,
    required this.byAction,
    required this.expected,
    required this.present,
    required this.missing,
    required this.sizeMismatched,
    required this.hashChecked,
    required this.hashMismatched,
    required this.withoutDestHash,
    required this.unresolvedErrors,
    required this.problemsTruncated,
    required this.problems,
  });

  bool get ok =>
      missing == 0 &&
      sizeMismatched == 0 &&
      hashMismatched == 0 &&
      unresolvedErrors == 0;

  Map<String, Object?> toJson() => {
        'root': root,
        'lines': lines,
        'byAction': byAction,
        'expected': expected,
        'present': present,
        'missing': missing,
        'sizeMismatched': sizeMismatched,
        'hashChecked': hashChecked,
        'hashMismatched': hashMismatched,
        'withoutDestHash': withoutDestHash,
        'unresolvedErrors': unresolvedErrors,
        'ok': ok,
        'problems': problems,
        'problemsTruncated': problemsTruncated,
      };
}

/// Cobertura del origen: qué medios del staging no quedaron en el manifiesto.
class VerifySourceResult {
  final String source;
  final int mediaFiles;
  final int accounted;
  final int unaccounted;
  final int legacyEntries;
  final bool verifiable;
  final List<String> unaccountedPaths;

  const VerifySourceResult({
    required this.source,
    required this.mediaFiles,
    required this.accounted,
    required this.unaccounted,
    required this.legacyEntries,
    required this.verifiable,
    required this.unaccountedPaths,
  });

  bool get ok => !verifiable || unaccounted == 0;

  Map<String, Object?> toJson() => {
        'source': source,
        'mediaFiles': mediaFiles,
        'accounted': accounted,
        'unaccounted': unaccounted,
        'legacyEntries': legacyEntries,
        'verifiable': verifiable,
        'ok': ok,
        'unaccountedPaths': unaccountedPaths,
      };
}

class VerifyResult {
  final List<VerifySpaceResult> spaces;
  final List<VerifySourceResult> sources;
  final Duration elapsed;

  const VerifyResult({
    required this.spaces,
    required this.sources,
    required this.elapsed,
  });

  int get missing => spaces.fold(0, (sum, space) => sum + space.missing);
  int get sizeMismatches =>
      spaces.fold(0, (sum, space) => sum + space.sizeMismatched);
  int get hashMismatches =>
      spaces.fold(0, (sum, space) => sum + space.hashMismatched);
  int get unresolvedErrors =>
      spaces.fold(0, (sum, space) => sum + space.unresolvedErrors);
  int get unaccounted =>
      sources.fold(0, (sum, source) => sum + source.unaccounted);

  bool get ok =>
      spaces.every((space) => space.ok) && sources.every((s) => s.ok);

  Map<String, Object?> toJson() => {
        'ok': ok,
        'spaces': [for (final space in spaces) space.toJson()],
        'sources': [for (final source in sources) source.toJson()],
        'totals': {
          'missing': missing,
          'sizeMismatches': sizeMismatches,
          'hashMismatches': hashMismatches,
          'unresolvedErrors': unresolvedErrors,
          'unaccounted': unaccounted,
        },
        'elapsedSeconds': elapsed.inMilliseconds / 1000,
      };
}

/// Verifica destinos y cobertura del origen contra los manifiestos de t2s.
///
/// - Destinos: cada `imported`/`skipped-existing` debe existir, coincidir en
///   tamaño y (con `deep`) en hash.
/// - Origen: cada medio actual del staging debe estar registrado en el
///   manifiesto como importado, duplicado o motion salteado.
Future<VerifyResult> verifyManifests({
  required List<String> manifestFiles,
  List<String> sourceRoots = const [],
  bool deep = false,
  Logger? logger,
}) async {
  final stopwatch = Stopwatch()..start();
  final entries = <ManifestEntry>[];
  final seen = <String>{};
  for (final path in manifestFiles) {
    final absolute = p.absolute(path);
    if (!seen.add(absolute)) continue;
    final file = File(path);
    if (!file.existsSync()) {
      logger?.warn('No existe el manifiesto $path; se saltea.');
      continue;
    }
    entries.addAll(ManifestLog(file).load());
  }

  final byRoot = <String, List<ManifestEntry>>{};
  for (final entry in entries) {
    byRoot.putIfAbsent(entry.destRoot, () => []).add(entry);
  }

  final spaces = <VerifySpaceResult>[];
  for (final rootEntry in byRoot.entries) {
    spaces.add(await _verifySpace(
      root: rootEntry.key,
      entries: rootEntry.value,
      deep: deep,
    ));
  }

  final sources = <VerifySourceResult>[];
  for (final source in sourceRoots) {
    sources.add(await _verifySource(source: source, entries: entries));
  }

  stopwatch.stop();
  return VerifyResult(
      spaces: spaces, sources: sources, elapsed: stopwatch.elapsed);
}

const _maxProblems = 500;

Future<VerifySpaceResult> _verifySpace({
  required String root,
  required List<ManifestEntry> entries,
  required bool deep,
}) async {
  final byAction = <String, int>{};
  for (final entry in entries) {
    byAction.update(entry.action, (value) => value + 1, ifAbsent: () => 1);
  }

  final resolved = <String>{
    for (final entry in entries)
      if (entry.action == 'imported' || entry.action == 'skipped-existing')
        '${entry.sourceRoot}\u0000${entry.src}',
  };

  var expected = 0;
  var present = 0;
  var missing = 0;
  var sizeMismatched = 0;
  var hashChecked = 0;
  var hashMismatched = 0;
  var withoutDestHash = 0;
  var unresolvedErrors = 0;
  var totalProblems = 0;
  final problems = <String>[];

  void problem(String message) {
    totalProblems++;
    if (problems.length < _maxProblems) problems.add(message);
  }

  for (final entry in entries) {
    if (entry.action == 'error') {
      if (!resolved.contains('${entry.sourceRoot}\u0000${entry.src}')) {
        unresolvedErrors++;
        problem('error sin resolver: ${entry.src}');
      }
      continue;
    }
    if (entry.action != 'imported' && entry.action != 'skipped-existing') {
      continue;
    }

    final rel = entry.destRel;
    if (rel == null || rel.isEmpty) {
      problem('${entry.src}: entrada sin destino');
      continue;
    }
    expected++;
    final file = File(p.join(root, rel));
    if (!file.existsSync()) {
      missing++;
      problem('falta: $rel');
      continue;
    }
    present++;
    final stat = file.statSync();
    if (entry.destSize != null && stat.size != entry.destSize) {
      sizeMismatched++;
      problem('tamaño distinto: $rel (${stat.size} vs ${entry.destSize})');
    }
    if (deep) {
      final expectedHash = entry.destSha256;
      if (expectedHash == null) {
        withoutDestHash++;
      } else {
        hashChecked++;
        final actual = await sha256File(file);
        if (actual != expectedHash) {
          hashMismatched++;
          problem('hash distinto: $rel');
        }
      }
    }
  }

  return VerifySpaceResult(
    root: root,
    lines: entries.length,
    byAction: byAction,
    expected: expected,
    present: present,
    missing: missing,
    sizeMismatched: sizeMismatched,
    hashChecked: hashChecked,
    hashMismatched: hashMismatched,
    withoutDestHash: withoutDestHash,
    unresolvedErrors: unresolvedErrors,
    problemsTruncated: totalProblems > problems.length,
    problems: problems,
  );
}

Future<VerifySourceResult> _verifySource({
  required String source,
  required List<ManifestEntry> entries,
}) async {
  final scan = await scanDirectory(source: source, hashFiles: false);
  final sourceAbs = p.absolute(source);

  final accounted = <String>{};
  var matchedEntries = 0;
  var legacyEntries = 0;

  for (final entry in entries) {
    final sourceRoot = entry.sourceRoot;
    if (sourceRoot == null || sourceRoot.isEmpty) {
      legacyEntries++;
      continue;
    }
    if (p.absolute(sourceRoot) != sourceAbs) continue;
    matchedEntries++;
    accounted.add(entry.src);
    accounted.addAll(entry.occurrences);
  }

  final unaccountedPaths = <String>[
    for (final item in scan.media)
      if (!accounted.contains(item.relPath)) item.relPath,
  ]..sort();

  return VerifySourceResult(
    source: source,
    mediaFiles: scan.media.length,
    accounted: scan.media.length - unaccountedPaths.length,
    unaccounted: unaccountedPaths.length,
    legacyEntries: legacyEntries,
    verifiable: matchedEntries > 0,
    unaccountedPaths: unaccountedPaths,
  );
}
