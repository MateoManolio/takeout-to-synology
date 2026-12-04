import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/cli/cli.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late Directory staging;
  late Directory dest;
  late File config;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-pipeline-');
    staging = Directory(p.join(temp.path, 'staging'))..createSync();
    _copyTree(Directory('fixtures-synth/takeout-en'), staging);
    dest = Directory(p.join(temp.path, 'dest'));
    config = File(p.join(temp.path, 't2s.toml'))..writeAsStringSync('''
tz = "America/Argentina/Buenos_Aires"
folder_template = "{yyyy}/{yyyy-MM}"

[[users]]
name = "mateo"
takeout = "${staging.path}"
home = "${dest.path}"
''');
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  test('dry-run no escribe en el destino', () async {
    final exitCode = await runCli([
      '--config',
      config.path,
      'pipeline',
    ]);

    expect(exitCode, 0);
    expect(dest.existsSync(), isFalse);
  });

  test('apply corre migrate + verify y es idempotente', () async {
    final first = await runCli([
      '--config',
      config.path,
      'pipeline',
      '--apply',
      '--no-normalize',
      '--deep',
    ]);
    expect(first, 0);
    expect(_files(dest), hasLength(6));
    expect(
        File(p.join(dest.path, '.t2s', 'manifest.jsonl')).existsSync(), isTrue);

    final second = await runCli([
      '--config',
      config.path,
      'pipeline',
      '--apply',
      '--no-normalize',
      '--deep',
    ]);
    expect(second, 0);
    expect(_files(dest), hasLength(6));
  });

  test('sin usuarios en el config falla con mensaje claro', () async {
    config.writeAsStringSync('tz = "UTC"\n');
    final exitCode = await runCli([
      '--config',
      config.path,
      'pipeline',
    ]);
    expect(exitCode, 1);
  });
}

void _copyTree(Directory source, Directory target) {
  for (final file in source.listSync(recursive: true).whereType<File>()) {
    final relative = p.relative(file.path, from: source.path);
    final copy = File(p.join(target.path, relative));
    copy.parent.createSync(recursive: true);
    copy.writeAsBytesSync(file.readAsBytesSync());
  }
}

List<File> _files(Directory root) {
  if (!root.existsSync()) return [];
  return [
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (!p.split(file.path).contains('.t2s')) file,
  ];
}
