import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/migrate/migrate.dart';
import 'package:test/test.dart';

final bool _exiftoolAvailable = _detectExiftool();

bool _detectExiftool() {
  try {
    return Process.runSync('exiftool', ['-ver']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  late Directory temp;
  late Directory staging;
  late Directory dest;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-migrate-');
    staging = Directory(p.join(temp.path, 'staging'))..createSync();
    _copyTree(Directory('fixtures-synth/takeout-en'), staging);
    File(p.join(staging.path, 'Takeout', 'Google Photos', 'Photos from 2019',
            'IMG_1234.jpg'))
        .setLastModifiedSync(DateTime(2018, 3, 10, 12));
    dest = Directory(p.join(temp.path, 'dest'));
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  Future<MigrateResult> run({
    required String source,
    required String dest,
    bool apply = false,
    bool normalize = false,
    String? sharedRoot,
    List<String> sharedAlbums = const [],
    String onMissingDest = 'warn',
    String? fallbackDest,
    String motionPolicy = 'detect',
    String duplicateVideos = 'archive',
    List<MigrationMapping>? mappings,
  }) {
    return migrate(
      mappings: mappings ??
          [MigrationMapping(source: source, dest: dest, user: 'mateo')],
      folderTemplate: '{yyyy}/{yyyy-MM}',
      motionPolicy: motionPolicy,
      onMissingDest: onMissingDest,
      fallbackDest: fallbackDest,
      sharedRoot: sharedRoot,
      sharedAlbums: sharedAlbums,
      tz: 'America/Argentina/Buenos_Aires',
      apply: apply,
      normalize: normalize,
      duplicateVideos: duplicateVideos,
    );
  }

  test('dry-run no escribe nada y cuenta el plan', () async {
    final result = await run(source: staging.path, dest: dest.path);

    expect(result.mappings.single.stats!.imported, 6);
    expect(result.mappings.single.stats!.motionSkipped, 1);
    expect(result.mappings.single.stats!.skippedDuplicate, 0);
    expect(result.imported, 6);
    expect(Directory(dest.path).existsSync(), isFalse);
  });

  test('importa una sola copia por hash y arma el manifiesto', () async {
    final result =
        await run(source: staging.path, dest: dest.path, apply: true);

    expect(result.imported, 6);
    expect(result.motionSkipped, 1);
    expect(result.errors, 0);

    final files = _files(dest);
    expect(files, hasLength(6));

    // El duplicado año+álbum quedó una sola vez.
    expect(
      files
          .where((file) => p.basename(file.path).startsWith('IMG_20190714'))
          .length,
      1,
    );
    // La variante con mismo nombre y distinto contenido se renombra.
    expect(
      files
          .where((file) => p.basename(file.path) == 'IMG_20190715_101500~1.jpg')
          .length,
      1,
    );
    // Layout por año/mes.
    expect(
      files.any((file) =>
          p.relative(file.path, from: dest.path) ==
          '2019/2019-07/IMG_20190714_182203.jpg'),
      isTrue,
    );

    final entries = _manifest(dest);
    expect(entries, hasLength(7));
    expect(entries.where((entry) => entry['action'] == 'imported').length, 6);
    final motion =
        entries.where((entry) => entry['action'] == 'skipped-motion-duplicate');
    expect(motion.length, 1);
    expect(
        (motion.first['motion'] as Map<String, dynamic>)['embedded'], isTrue);

    final duplicated = entries.firstWhere((entry) => (entry['src'] as String)
        .endsWith('Photos from 2019/IMG_20190714_182203.jpg'));
    expect(duplicated['albums'], ['Vacaciones 2019']);
    expect((duplicated['occurrences'] as List).length, 2);
    expect(duplicated['sourceRoot'], staging.path);
    expect((duplicated['destSha256'] as String).length, 64);
  });

  test('el mtime del destino refleja la fecha de captura', () async {
    await run(source: staging.path, dest: dest.path, apply: true);

    final file =
        File(p.join(dest.path, '2019', '2019-07', 'IMG_20190715_101500.jpg'));
    expect(file.statSync().modified.toUtc(), DateTime.utc(2019, 7, 20, 8));
  });

  test('la segunda corrida es idempotente y no infla el manifiesto', () async {
    await run(source: staging.path, dest: dest.path, apply: true);
    final manifest = File(p.join(dest.path, '.t2s', 'manifest.jsonl'));
    final before = manifest.readAsLinesSync().length;

    final second =
        await run(source: staging.path, dest: dest.path, apply: true);

    expect(second.imported, 0);
    expect(second.skippedExisting, 6);
    expect(manifest.readAsLinesSync().length, before);
  });

  test('archiva el video suelto del motion photo (default)', () async {
    await run(source: staging.path, dest: dest.path, apply: true);

    final original = File(p.join(staging.path, 'Takeout', 'Google Photos',
        'Photos from 2019', 'MVIMG_20190716_120000.mp4'));
    expect(original.existsSync(), isFalse);

    final archived = File(p.join(
        staging.path,
        '.t2s',
        'duplicate-videos',
        'Takeout',
        'Google Photos',
        'Photos from 2019',
        'MVIMG_20190716_120000.mp4'));
    expect(archived.existsSync(), isTrue);

    final motion = _manifest(dest)
        .firstWhere((entry) => entry['action'] == 'skipped-motion-duplicate');
    expect(
        (motion['motion'] as Map<String, dynamic>)['videoAction'], 'archived');
  });

  test('purga el video suelto si se configura', () async {
    await run(
      source: staging.path,
      dest: dest.path,
      apply: true,
      duplicateVideos: 'purge',
    );

    expect(
      File(p.join(staging.path, 'Takeout', 'Google Photos', 'Photos from 2019',
              'MVIMG_20190716_120000.mp4'))
          .existsSync(),
      isFalse,
    );
    expect(
      Directory(p.join(staging.path, '.t2s', 'duplicate-videos')).existsSync(),
      isFalse,
    );
    final motion = _manifest(dest)
        .firstWhere((entry) => entry['action'] == 'skipped-motion-duplicate');
    expect((motion['motion'] as Map<String, dynamic>)['videoAction'], 'purged');
  });

  test('con duplicate_videos=keep el video queda en el staging', () async {
    await run(
      source: staging.path,
      dest: dest.path,
      apply: true,
      duplicateVideos: 'keep',
    );

    expect(
      File(p.join(staging.path, 'Takeout', 'Google Photos', 'Photos from 2019',
              'MVIMG_20190716_120000.mp4'))
          .existsSync(),
      isTrue,
    );
    final motion = _manifest(dest)
        .firstWhere((entry) => entry['action'] == 'skipped-motion-duplicate');
    expect((motion['motion'] as Map<String, dynamic>)['videoAction'], 'kept');
  });

  test('dry-run no mueve el video duplicado', () async {
    await run(source: staging.path, dest: dest.path);

    expect(
      File(p.join(staging.path, 'Takeout', 'Google Photos', 'Photos from 2019',
              'MVIMG_20190716_120000.mp4'))
          .existsSync(),
      isTrue,
    );
    expect(
      Directory(p.join(staging.path, '.t2s', 'duplicate-videos')).existsSync(),
      isFalse,
    );
  });

  test('motion_policy=keep importa la imagen y el video por separado',
      () async {
    final result = await run(
      source: staging.path,
      dest: dest.path,
      apply: true,
      motionPolicy: 'keep',
    );

    final stats = result.mappings.single.stats!;
    expect(stats.imported, 7);
    expect(stats.motionSkipped, 0);
    expect(
      _files(dest)
          .any((file) => p.basename(file.path) == 'MVIMG_20190716_120000.mp4'),
      isTrue,
    );
    expect(
      File(p.join(staging.path, 'Takeout', 'Google Photos', 'Photos from 2019',
              'MVIMG_20190716_120000.mp4'))
          .existsSync(),
      isTrue,
    );
  });

  test('motion_policy=mux avisa y se comporta como detect', () async {
    final result = await run(
      source: staging.path,
      dest: dest.path,
      motionPolicy: 'mux',
    );

    expect(
      result.mappings.single.warnings.join(' '),
      contains('mux'),
    );
    expect(result.mappings.single.stats!.motionSkipped, 1);
  });

  test('un par sin video embebido se importa completo', () async {
    final esStaging = Directory(p.join(temp.path, 'es-staging'))..createSync();
    _copyTree(Directory('fixtures-synth/takeout-es'), esStaging);
    final esDest = Directory(p.join(temp.path, 'es-dest'));

    final result = await run(
      source: esStaging.path,
      dest: esDest.path,
      apply: true,
    );

    final stats = result.mappings.single.stats!;
    expect(stats.motionSkipped, 0);
    expect(stats.imported, 6);
    expect(
      _files(esDest)
          .any((file) => p.basename(file.path) == 'PXL_20220118_090000.mp4'),
      isTrue,
    );
  });

  test('reanuda si se borra el manifiesto', () async {
    await run(source: staging.path, dest: dest.path, apply: true);
    File(p.join(dest.path, '.t2s', 'manifest.jsonl')).deleteSync();

    final second =
        await run(source: staging.path, dest: dest.path, apply: true);

    expect(second.imported, 0);
    expect(second.skippedExisting, 6);
    expect(_files(dest), hasLength(6));
    expect(_manifest(dest), isNotEmpty);
  });

  test('no pisa archivos existentes con el mismo nombre', () async {
    final existing =
        File(p.join(dest.path, '2019', '2019-07', 'IMG_20190714_182203.jpg'));
    existing.parent.createSync(recursive: true);
    existing.writeAsBytesSync(utf8.encode('otro contenido'));

    final result =
        await run(source: staging.path, dest: dest.path, apply: true);

    expect(result.imported, 6);
    final files = _files(dest);
    expect(
      files.any((file) => p.basename(file.path) == 'IMG_20190714_182203.jpg'),
      isTrue,
    );
    expect(
      files.any((file) => p.basename(file.path) == 'IMG_20190714_182203~1.jpg'),
      isTrue,
    );
  });

  test('enruta los álbumes compartidos a shared_root', () async {
    final shared = Directory(p.join(temp.path, 'shared'));

    await run(
      source: staging.path,
      dest: dest.path,
      apply: true,
      sharedRoot: shared.path,
      sharedAlbums: ['Vacaciones*'],
    );

    final sharedNames = _files(shared).map((file) => p.basename(file.path));
    final personalNames = _files(dest).map((file) => p.basename(file.path));

    expect(sharedNames.any((name) => name.startsWith('IMG_20190714')), isTrue);
    expect(sharedNames.any((name) => name.startsWith('IMG_20200101')), isTrue);
    expect(personalNames.any((name) => name.startsWith('MVIMG_')), isTrue);
    expect(personalNames.any((name) => name == 'IMG_1234.jpg'), isTrue);
  });

  test('deduplica entre cuentas: la primera gana y la segunda lo registra',
      () async {
    final staging2 = Directory(p.join(temp.path, 'staging2'))..createSync();
    _copyTree(Directory('fixtures-synth/takeout-en'), staging2);
    final dest2 = Directory(p.join(temp.path, 'dest2'));

    final result = await run(
      source: staging.path,
      dest: dest2.path,
      apply: true,
      mappings: [
        MigrationMapping(source: staging.path, dest: dest.path, user: 'mateo'),
        MigrationMapping(source: staging2.path, dest: dest2.path, user: 'ana'),
      ],
    );

    final first = result.mappings[0].stats!;
    final second = result.mappings[1].stats!;
    expect(first.imported, 6);
    expect(second.imported, 0);
    expect(second.skippedDuplicate, 6);
    expect(_files(dest2), isEmpty);

    final entries = _manifest(dest2);
    final duplicates =
        entries.where((entry) => entry['action'] == 'skipped-duplicate');
    expect(duplicates.length, 6);
    expect(duplicates.first['duplicateOf'], isNotNull);
  });

  test('on_missing_dest=fail aborta si no puede crear el destino', () async {
    final blocker = File(p.join(temp.path, 'blocker'))..writeAsStringSync('x');
    final impossible = p.join(blocker.path, 'sub');

    await expectLater(
      run(
        source: staging.path,
        dest: impossible,
        apply: true,
        onMissingDest: 'fail',
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('on_missing_dest=warn saltea la cuenta sin romper', () async {
    final blocker = File(p.join(temp.path, 'blocker2'))..writeAsStringSync('x');
    final impossible = p.join(blocker.path, 'sub');

    final result = await run(
      source: staging.path,
      dest: impossible,
      apply: true,
      onMissingDest: 'warn',
    );

    expect(result.mappings.single.skipped, isTrue);
    expect(result.mappings.single.warnings, isNotEmpty);
  });

  test('on_missing_dest=fallback usa fallback_dest', () async {
    final blocker = File(p.join(temp.path, 'blocker3'))..writeAsStringSync('x');
    final impossible = p.join(blocker.path, 'sub');
    final fallback = Directory(p.join(temp.path, 'fallback'));

    final result = await run(
      source: staging.path,
      dest: impossible,
      apply: true,
      onMissingDest: 'fallback',
      fallbackDest: fallback.path,
    );

    expect(result.mappings.single.skipped, isFalse);
    expect(result.mappings.single.resolvedDest, fallback.path);
    expect(_files(fallback), hasLength(6));
  });

  group(
    'normalize de la copia en el destino',
    skip: _exiftoolAvailable ? false : 'exiftool no disponible',
    () {
      test('escribe EXIF/GPS con la hora local del tz', () async {
        await run(
          source: staging.path,
          dest: dest.path,
          apply: true,
          normalize: true,
        );

        final dated = File(
            p.join(dest.path, '2019', '2019-07', 'IMG_20190715_101500.jpg'));
        final tags =
            _exiftoolJson(dated, ['DateTimeOriginal', 'OffsetTimeOriginal']);
        // 2019-07-20T08:00Z en Buenos Aires (UTC-3) = 05:00 local.
        expect(tags['DateTimeOriginal'], '2019:07:20 05:00:00');
        expect(tags['OffsetTimeOriginal'], '-03:00');

        final withGps = File(
            p.join(dest.path, '2019', '2019-12', 'IMG_20200101_000000.jpg'));
        final gps =
            _exiftoolJson(withGps, ['GPSLatitudeRef', 'GPSLongitudeRef']);
        expect(gps['GPSLatitudeRef'], 'South');
        expect(gps['GPSLongitudeRef'], 'West');
      });

      test('es idempotente aunque normalize cambie el hash de la copia',
          () async {
        await run(
          source: staging.path,
          dest: dest.path,
          apply: true,
          normalize: true,
        );
        final filesBefore = _files(dest).length;

        final second = await run(
          source: staging.path,
          dest: dest.path,
          apply: true,
          normalize: true,
        );

        expect(second.imported, 0);
        expect(second.skippedExisting, 6);
        expect(second.errors, 0);
        expect(_files(dest).length, filesBefore);
      });
    },
  );

  group(
    'archivos corruptos',
    skip: _exiftoolAvailable ? false : 'exiftool no disponible',
    () {
      test('un JPEG truncado no aborta la migración', () async {
        final corrupt = File(p.join(staging.path, 'Takeout', 'Google Photos',
            'Photos from 2019', '20230110_202241.jpg'));
        final bytes =
            File('fixtures-synth/normalize/photo.jpg').readAsBytesSync();
        // Cortamos el JPEG a la mitad: exiftool lo rechaza como corrupto.
        corrupt.writeAsBytesSync(bytes.sublist(0, 100));

        final first = await run(
          source: staging.path,
          dest: dest.path,
          apply: true,
          normalize: true,
        );

        expect(first.errors, 0);
        expect(first.imported, 7);
        expect(first.normalizeErrors, 1);
        final copied =
            File(p.join(dest.path, '2023', '2023-01', '20230110_202241.jpg'));
        expect(copied.existsSync(), isTrue);

        // La segunda corrida la registra como existente y termina sin errores.
        final second = await run(
          source: staging.path,
          dest: dest.path,
          apply: true,
          normalize: true,
        );
        expect(second.errors, 0);
        expect(second.imported, 0);
        expect(second.skippedExisting, 7);
      });
    },
  );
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

List<Map<String, dynamic>> _manifest(Directory dest) {
  final file = File(p.join(dest.path, '.t2s', 'manifest.jsonl'));
  if (!file.existsSync()) return [];
  return [
    for (final line in file.readAsLinesSync())
      if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, dynamic>,
  ];
}

Map<String, dynamic> _exiftoolJson(File file, List<String> tags) {
  final result = Process.runSync('exiftool', [
    '-j',
    for (final tag in tags) '-$tag',
    file.path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  final decoded = jsonDecode('${result.stdout}') as List<dynamic>;
  return decoded.single as Map<String, dynamic>;
}
