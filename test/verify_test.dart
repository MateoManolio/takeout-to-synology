import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/report/report.dart';
import 'package:takeout_to_synology/src/scan/hashing.dart';
import 'package:takeout_to_synology/src/scan/scanner.dart';
import 'package:takeout_to_synology/src/verify/verify.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late String destRoot;
  late String manifestPath;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-verify-');
    destRoot = p.join(temp.path, 'dest');
    Directory(destRoot).createSync(recursive: true);
    manifestPath = p.join(destRoot, '.t2s', 'manifest.jsonl');
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  void writeManifest(List<Map<String, Object?>> entries) {
    final file = File(manifestPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      entries.map((entry) => '${jsonEncode(entry)}\n').join(),
    );
  }

  Map<String, Object?> entry({
    required String src,
    String? dest,
    String? sourceRoot,
    int? destSize,
    String? destSha256,
    String action = 'imported',
    List<String> occurrences = const [],
  }) =>
      {
        'v': 1,
        'sha256': 'sha-$src',
        'size': 10,
        'src': src,
        'sourceUser': 'mateo',
        if (sourceRoot != null) 'sourceRoot': sourceRoot,
        'destRoot': destRoot,
        if (dest != null) 'dest': dest,
        if (destSize != null) 'destSize': destSize,
        if (destSha256 != null) 'destSha256': destSha256,
        'albums': const <String>[],
        'occurrences': occurrences,
        'action': action,
        'ts': DateTime.now().toIso8601String(),
      };

  File writeDest(String rel, List<int> bytes) {
    final file = File(p.join(destRoot, rel));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return file;
  }

  test('todo presente y con hash correcto', () async {
    final file = writeDest('2019/2019-07/IMG_1.jpg', [1, 2, 3]);
    final hash = await sha256File(file);
    writeManifest([
      entry(
        src: 'a.jpg',
        dest: '2019/2019-07/IMG_1.jpg',
        destSize: 3,
        destSha256: hash,
      ),
    ]);

    final result = await verifyManifests(
      manifestFiles: [manifestPath],
      deep: true,
    );

    expect(result.ok, isTrue);
    expect(result.spaces.single.expected, 1);
    expect(result.spaces.single.present, 1);
    expect(result.spaces.single.hashChecked, 1);
    expect(result.spaces.single.hashMismatched, 0);
  });

  test('sin --deep no compara hashes', () async {
    writeDest('x.jpg', [1]);
    writeManifest([
      entry(src: 'a.jpg', dest: 'x.jpg', destSize: 1, destSha256: 'cualquiera'),
    ]);

    final result = await verifyManifests(manifestFiles: [manifestPath]);

    expect(result.ok, isTrue);
    expect(result.spaces.single.hashChecked, 0);
  });

  test('detecta archivos faltantes', () async {
    writeManifest([
      entry(src: 'a.jpg', dest: 'no-existe.jpg', destSize: 3),
    ]);

    final result = await verifyManifests(manifestFiles: [manifestPath]);

    expect(result.ok, isFalse);
    expect(result.missing, 1);
    expect(result.spaces.single.problems.single, contains('falta'));
  });

  test('detecta tamaños distintos', () async {
    writeDest('x.jpg', [1, 2, 3]);
    writeManifest([
      entry(src: 'a.jpg', dest: 'x.jpg', destSize: 5),
    ]);

    final result = await verifyManifests(manifestFiles: [manifestPath]);

    expect(result.ok, isFalse);
    expect(result.sizeMismatches, 1);
  });

  test('detecta hash distinto en modo profundo', () async {
    writeDest('x.jpg', [1, 2, 3]);
    writeManifest([
      entry(
        src: 'a.jpg',
        dest: 'x.jpg',
        destSize: 3,
        destSha256: 'deadbeef',
      ),
    ]);

    final result = await verifyManifests(
      manifestFiles: [manifestPath],
      deep: true,
    );

    expect(result.ok, isFalse);
    expect(result.hashMismatches, 1);
  });

  test('sin hash de destino no falla pero se cuenta', () async {
    writeDest('x.jpg', [1, 2, 3]);
    writeManifest([
      entry(src: 'a.jpg', dest: 'x.jpg', destSize: 3),
    ]);

    final result = await verifyManifests(
      manifestFiles: [manifestPath],
      deep: true,
    );

    expect(result.ok, isTrue);
    expect(result.spaces.single.withoutDestHash, 1);
  });

  test('error sin resolver falla; error resuelto por un import posterior no',
      () async {
    writeDest('x.jpg', [1]);
    writeManifest([
      entry(src: 'a.jpg', action: 'error'),
      entry(src: 'b.jpg', action: 'error'),
      entry(src: 'b.jpg', dest: 'x.jpg', destSize: 1),
    ]);

    final result = await verifyManifests(manifestFiles: [manifestPath]);

    expect(result.unresolvedErrors, 1);
    expect(result.ok, isFalse);
  });

  group('cobertura del origen', () {
    Future<Directory> copyFixtureSource() async {
      final source = Directory(p.join(temp.path, 'staging'))..createSync();
      for (final file in Directory('fixtures-synth/takeout-en')
          .listSync(recursive: true)
          .whereType<File>()) {
        final relative =
            p.relative(file.path, from: 'fixtures-synth/takeout-en');
        final copy = File(p.join(source.path, relative));
        copy.parent.createSync(recursive: true);
        copy.writeAsBytesSync(file.readAsBytesSync());
      }
      return source;
    }

    test('todos los medios del staging están contabilizados', () async {
      final source = await copyFixtureSource();
      final scan = await scanDirectory(source: source.path, hashFiles: false);
      writeManifest([
        for (final media in scan.media)
          entry(
            src: media.relPath,
            sourceRoot: source.path,
            action: 'skipped-motion-duplicate',
          ),
      ]);

      final result = await verifyManifests(
        manifestFiles: [manifestPath],
        sourceRoots: [source.path],
      );

      expect(result.sources.single.verifiable, isTrue);
      expect(result.sources.single.mediaFiles, scan.media.length);
      expect(result.sources.single.unaccounted, 0);
      expect(result.ok, isTrue);
    });

    test('detecta medios que no están en el manifiesto', () async {
      final source = await copyFixtureSource();
      final scan = await scanDirectory(source: source.path, hashFiles: false);
      final omitted = scan.media.first.relPath;
      writeManifest([
        for (final media in scan.media)
          if (media.relPath != omitted)
            entry(
              src: media.relPath,
              sourceRoot: source.path,
              action: 'skipped-motion-duplicate',
            ),
      ]);

      final result = await verifyManifests(
        manifestFiles: [manifestPath],
        sourceRoots: [source.path],
      );

      expect(result.sources.single.unaccounted, 1);
      expect(result.sources.single.unaccountedPaths, [omitted]);
      expect(result.ok, isFalse);
    });

    test('manifiestos viejos sin sourceRoot quedan como no verificables',
        () async {
      final source = await copyFixtureSource();
      writeManifest([
        entry(src: 'algo.jpg', action: 'skipped-motion-duplicate'),
      ]);

      final result = await verifyManifests(
        manifestFiles: [manifestPath],
        sourceRoots: [source.path],
      );

      expect(result.sources.single.verifiable, isFalse);
      expect(result.sources.single.legacyEntries, 1);
      expect(result.ok, isTrue);
    });
  });

  test('el reporte JSON contiene espacios, fuentes y totales', () async {
    writeDest('x.jpg', [1]);
    writeManifest([
      entry(src: 'a.jpg', dest: 'x.jpg', destSize: 1),
    ]);

    final result = await verifyManifests(manifestFiles: [manifestPath]);
    final path = p.join(temp.path, 'verify.json');
    writeVerifyReportJson(result, path);

    final decoded =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['ok'], isTrue);
    expect((decoded['spaces'] as List).length, 1);
    expect((decoded['totals'] as Map<String, dynamic>)['missing'], 0);
  });
}
