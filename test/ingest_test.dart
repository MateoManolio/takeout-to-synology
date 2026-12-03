import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/ingest/ingest.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late Directory sourceDir;
  late Directory stagingDir;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-ingest-');
    sourceDir = Directory(p.join(temp.path, 'zips'))..createSync();
    stagingDir = Directory(p.join(temp.path, 'staging'));
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  String zipFixture({String name = 'takeout-001.zip'}) {
    final zipPath = p.join(sourceDir.path, name);
    final encoder = ZipFileEncoder()..create(zipPath);
    encoder.addDirectorySync(
      Directory('fixtures-synth/takeout-en'),
      includeDirName: false,
    );
    encoder.closeSync();
    return zipPath;
  }

  test('extrae los zips al staging', () async {
    zipFixture();

    final result = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );

    expect(result.zips, hasLength(1));
    expect(result.zips.single.skipped, isFalse);
    expect(result.errorCount, 0);
    expect(result.extractedCount, greaterThan(0));
    expect(
      File(p.join(stagingDir.path, 'Takeout', 'Google Photos',
              'Photos from 2019', 'IMG_20190714_182203.jpg'))
          .existsSync(),
      isTrue,
    );
    expect(
      File(p.join(
              stagingDir.path, 'Takeout', 'Google Photos', 'huerfano.jpg.json'))
          .existsSync(),
      isTrue,
    );
  });

  test('la segunda corrida saltea los zips ya extraídos', () async {
    zipFixture();
    await ingestZips(source: sourceDir.path, staging: stagingDir.path);

    final second = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );

    expect(second.zips.single.skipped, isTrue);
    expect(second.extractedCount, 0);
    expect(second.existingCount, 0);
  });

  test('si se pierde el estado, no re-extrae archivos existentes', () async {
    zipFixture();
    await ingestZips(source: sourceDir.path, staging: stagingDir.path);
    File(p.join(stagingDir.path, '.t2s', 'ingest-state.json')).deleteSync();

    final second = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );

    expect(second.zips.single.skipped, isFalse);
    expect(second.extractedCount, 0);
    expect(second.existingCount, greaterThan(0));
  });

  test('múltiples zips se mergean en un solo árbol', () async {
    zipFixture(name: 'takeout-001.zip');
    zipFixture(name: 'takeout-002.zip');

    final result = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );

    expect(result.zips, hasLength(2));
    expect(result.existingCount, greaterThan(0));
    expect(result.errorCount, 0);
  });

  test('rechaza entradas que salen del staging (zip slip)', () async {
    final archive = Archive()
      ..add(ArchiveFile.bytes(
        '../evil.txt',
        Uint8List.fromList('pwned'.codeUnits),
      ));
    final bytes = ZipEncoder().encode(archive);
    File(p.join(sourceDir.path, 'malicioso.zip')).writeAsBytesSync(bytes);

    final result = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );

    expect(result.zips.single.errors, isNotEmpty);
    expect(File(p.join(temp.path, 'evil.txt')).existsSync(), isFalse);
  });

  test('sin zips devuelve una lista vacía sin romper', () async {
    final result = await ingestZips(
      source: sourceDir.path,
      staging: stagingDir.path,
    );
    expect(result.zips, isEmpty);
  });
}
