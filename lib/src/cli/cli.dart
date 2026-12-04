import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../config/config.dart';
import '../ingest/ingest.dart';
import '../logger.dart';
import '../migrate/migrate.dart';
import '../normalize/normalize.dart';
import '../report/report.dart';
import '../scan/scanner.dart';
import '../synology/albums.dart';
import '../synology/client.dart';
import '../verify/verify.dart';
import '../version.dart';

/// Ejecuta el CLI de t2s y devuelve el exit code del proceso.
Future<int> runCli(List<String> args) async {
  final parser = _buildParser();
  ArgResults results;
  try {
    results = parser.parse(args);
  } on FormatException catch (error) {
    stderr.writeln('error: ${error.message}');
    stderr.writeln(_usage());
    return 64;
  }

  if (results['version'] == true) {
    stdout.writeln(t2sVersion);
    return 0;
  }

  final command = results.command;
  if (results['help'] == true || command?['help'] == true) {
    stdout.writeln(_usage());
    return 0;
  }
  if (command == null) {
    stdout.writeln(_usage());
    return 64;
  }

  final logger = Logger(
    quiet: _flag(results, command, 'quiet'),
    verbose: _flag(results, command, 'verbose'),
    logFile: _option(results, command, 'log-file'),
  );
  final configPath = _option(results, command, 'config');

  try {
    switch (command.name) {
      case 'version':
        stdout.writeln(t2sVersion);
        return 0;
      case 'ingest':
        return await _runIngest(command, configPath, logger);
      case 'scan':
        return await _runScan(command, configPath, logger);
      case 'normalize':
        return await _runNormalize(command, configPath, logger);
      case 'migrate':
        return await _runMigrate(command, configPath, logger);
      case 'albums':
        return await _runAlbums(command, configPath, logger);
      case 'verify':
        return await _runVerify(command, configPath, logger);
      case 'pipeline':
        return await _runPipeline(command, configPath, logger);
      default:
        stdout.writeln(_usage());
        return 64;
    }
  } on FormatException catch (error) {
    logger.error(error.message);
    return 1;
  } on ArgumentError catch (error) {
    logger.error('${error.message}');
    return 1;
  } on StateError catch (error) {
    logger.error(error.message);
    return 1;
  } on FileSystemException catch (error) {
    logger.error(error.message);
    return 1;
  }
}

Future<int> _runIngest(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  final source = command['source'] as String;
  final staging = (command['staging'] as String?) ??
      config.staging ??
      p.join(source, '.t2s', 'staging');

  final result =
      await ingestZips(source: source, staging: staging, logger: logger);
  if (result.zips.isEmpty) {
    logger.info('No se encontraron archivos .zip en $source.');
    logger.info('Si ya lo descomprimiste, usá: t2s scan --source <carpeta>');
    return 0;
  }

  final extracted = result.zips.where((zip) => !zip.skipped).length;
  final skipped = result.zips.where((zip) => zip.skipped).length;
  logger
    ..info('')
    ..info('Staging: $staging')
    ..info('Zips: ${result.zips.length} '
        '($extracted extraídos, $skipped ya estaban)')
    ..info('Entradas: ${result.extractedCount} extraídas, '
        '${result.existingCount} ya existían, '
        '${result.renamedCount} renombradas por colisión');

  if (result.errorCount > 0) {
    logger.error('${result.errorCount} entradas con error:');
    for (final zip in result.zips) {
      for (final error in zip.errors) {
        logger.error('  ${zip.name}: $error');
      }
    }
    return 2;
  }
  return 0;
}

Future<int> _runScan(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  // Valida la config si existe (tz/folder_template se usan en migrate, M3).
  T2sConfig.load(path: configPath);

  final source = command['source'] as String;
  final hashFiles = command['hash'] as bool;
  final result = await scanDirectory(
    source: source,
    hashFiles: hashFiles,
    logger: logger,
  );
  renderScanReport(result, logger);

  final reportPath = command['report'] as String?;
  if (reportPath != null) {
    writeScanReportJson(result, reportPath);
    logger
      ..info('')
      ..info('Reporte JSON: $reportPath');
  }
  return 0;
}

Future<int> _runNormalize(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  final source = command['source'] as String;
  final apply = command['apply'] as bool;
  final tz = (command['tz'] as String?) ?? config.tz;
  final concurrency = int.tryParse(command['concurrency'] as String) ?? 4;
  if (concurrency < 1) {
    throw const FormatException('--concurrency debe ser al menos 1');
  }
  if (tz == null) {
    logger.warn('No hay zona horaria configurada (tz en t2s.toml o --tz): '
        'se usa la del sistema, que en el NAS puede ser UTC.');
  }

  logger.info('Normalize de $source${tz != null ? ' (tz: $tz)' : ''}');
  final result = await normalizeDirectory(
    source: source,
    apply: apply,
    tz: tz,
    concurrency: concurrency,
    logger: logger,
  );

  final sources = [
    for (final source in DateSource.values)
      if ((result.plannedBySource[source] ?? 0) > 0)
        '${_dateSourceLabel(source)} ${result.plannedBySource[source]}',
  ].join(' · ');

  logger
    ..info('')
    ..info('Archivos: ${result.total} (nuevos: ${result.planned}, '
        'ya normalizados: ${result.skipped}, errores: ${result.errors})');
  if (sources.isNotEmpty) logger.info('Origen de fecha: $sources');

  if (!apply) {
    logger.info(
        'Dry-run: no se escribió nada. Usá --apply para escribir con exiftool.');
    for (final sample in result.samples) {
      logger.info('  $sample');
    }
  }

  if (result.errorMessages.isNotEmpty) {
    logger.error('Errores:');
    for (final error in result.errorMessages.take(50)) {
      logger.error('  $error');
    }
    if (result.errorMessages.length > 50) {
      logger.error('  … y ${result.errorMessages.length - 50} más');
    }
    return 2;
  }
  return 0;
}

String _dateSourceLabel(DateSource source) => switch (source) {
      DateSource.sidecar => 'sidecar',
      DateSource.filename => 'nombre',
      DateSource.fileMtime => 'mtime',
      DateSource.unknown => 'desconocida',
    };

Future<int> _runMigrate(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  final source = command['source'] as String?;
  final dest = command['dest'] as String?;
  final apply = command['apply'] as bool;
  final normalize = command['normalize'] as bool;
  final tz = (command['tz'] as String?) ?? config.tz;
  final concurrency = int.tryParse(command['concurrency'] as String) ?? 4;
  if (concurrency < 1) {
    throw const FormatException('--concurrency debe ser al menos 1');
  }

  List<MigrationMapping> mappings;
  if (source != null || dest != null) {
    if (source == null || dest == null) {
      throw const FormatException('--source y --dest deben usarse juntos');
    }
    mappings = [MigrationMapping(source: source, dest: dest)];
  } else {
    if (config.users.isEmpty) {
      throw const FormatException(
          'Definí [[users]] en t2s.toml o pasá --source y --dest');
    }
    mappings = [
      for (final user in config.users)
        MigrationMapping(
          source: user.takeout,
          dest: user.home,
          user: user.name ?? p.basename(user.home),
          owner: user.owner,
        ),
    ];
    final filter = command['user'] as String?;
    if (filter != null) {
      mappings = mappings.where((mapping) => mapping.user == filter).toList();
      if (mappings.isEmpty) {
        throw FormatException('No hay una cuenta llamada "$filter"');
      }
    }
  }

  if (tz == null) {
    logger.warn('No hay zona horaria configurada (tz en t2s.toml o --tz): '
        'se usa la del sistema, que en el NAS puede ser UTC.');
  }

  logger.info('Migrate${apply ? '' : ' (dry-run)'} de ${mappings.length} '
      'cuenta(s)');

  final result = await migrate(
    mappings: mappings,
    folderTemplate: config.folderTemplate,
    motionPolicy: config.motionPolicy,
    onMissingDest: config.onMissingDest,
    fallbackDest: config.fallbackDest,
    sharedRoot: config.sharedRoot,
    sharedAlbums: config.sharedAlbums,
    tz: tz,
    apply: apply,
    normalize: normalize,
    duplicateVideos: config.duplicateVideos,
    concurrency: concurrency,
    logger: logger,
  );

  for (final mapping in result.mappings) {
    logger.info('');
    final destShown = mapping.resolvedDest ?? mapping.mapping.dest;
    logger.info(
        '[${mapping.mapping.user}] ${mapping.mapping.source} → $destShown');
    for (final warning in mapping.warnings) {
      logger.warn(warning);
    }
    final stats = mapping.stats;
    if (stats == null) {
      logger.info('  (cuenta salteada)');
      continue;
    }
    final metadataWarning = stats.normalizeErrors > 0
        ? ' · Sin metadatos: ${stats.normalizeErrors}'
        : '';
    logger.info('  Importar: ${stats.imported} · Ya existen: '
        '${stats.skippedExisting} · Duplicadas: ${stats.skippedDuplicate} · '
        'Motion suelto: ${stats.motionSkipped} · Errores: ${stats.errors}'
        '$metadataWarning');
    for (final warning in stats.normalizeWarnings.take(5)) {
      logger.warn('  sin metadatos: $warning');
    }
    if (!apply) {
      for (final sample in stats.samples) {
        logger.info('  $sample');
      }
    }
  }

  logger
    ..info('')
    ..info('Total: ${result.imported} importar · '
        '${result.skippedExisting} ya existen · '
        '${result.skippedDuplicate} duplicadas · '
        '${result.motionSkipped} motion sueltos · '
        '${result.errors} errores · ${humanBytes(result.bytesCopied)}')
    ..info(
        'Tiempo: ${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(2)} s');

  if (!apply) {
    logger.info('Dry-run: no se escribió nada. Usá --apply para importar.');
  }

  final reportPath = command['report'] as String?;
  if (reportPath != null) {
    writeMigrateReportJson(result, reportPath);
    logger.info('Reporte JSON: $reportPath');
  }

  if (result.errorMessages.isNotEmpty) {
    logger.error('Errores:');
    for (final error in result.errorMessages.take(50)) {
      logger.error('  $error');
    }
    if (result.errorMessages.length > 50) {
      logger.error('  … y ${result.errorMessages.length - 50} más');
    }
    return 2;
  }
  return 0;
}

UserMapping? _findUser(List<UserMapping> users, String absoluteHome) {
  for (final user in users) {
    if (p.equals(p.absolute(user.home), absoluteHome)) return user;
  }
  return null;
}

String _passwordEnvName(String label) {
  final normalized = label.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
  return 'T2S_PASSWORD_$normalized';
}

String _userLabel(UserMapping user) => user.name ?? p.basename(user.home);

/// Arma los espacios de Synology Photos con las credenciales del entorno.
List<SynologySpace> _buildSpaces({
  required T2sConfig config,
  required List<String> personalRoots,
  required String? sharedRoot,
  required Logger logger,
}) {
  final synology = config.synology;
  final env = Platform.environment;
  final spaces = <SynologySpace>[];
  final seen = <String>{};

  for (final root in personalRoots) {
    final abs = p.absolute(root);
    if (!seen.add('p:$abs')) continue;
    final user = _findUser(config.users, abs);
    final username = user?.dsmUser ?? user?.name ?? synology.username!;
    final envName = user == null
        ? 'T2S_SYNOLOGY_PASSWORD'
        : (user.dsmPasswordEnv ?? _passwordEnvName(user.name ?? username));
    final password = env[envName];
    if (password == null || password.isEmpty) {
      logger.warn('Sin contraseña para $username ($root): definí $envName.');
      continue;
    }
    spaces.add(SynologySpace(
      root: root,
      shared: false,
      credentials: SynologyCredentials(
        username: username,
        password: password,
        otpCode: env['T2S_SYNOLOGY_OTP'],
        session: synology.session,
      ),
    ));
  }

  if (sharedRoot != null && sharedRoot.isNotEmpty) {
    final abs = p.absolute(sharedRoot);
    if (seen.add('s:$abs')) {
      final password = env['T2S_SYNOLOGY_PASSWORD'];
      if (password == null || password.isEmpty) {
        logger.warn('Sin contraseña para el espacio compartido ($sharedRoot): '
            'definí T2S_SYNOLOGY_PASSWORD.');
      } else {
        spaces.add(SynologySpace(
          root: sharedRoot,
          shared: true,
          credentials: SynologyCredentials(
            username: synology.username!,
            password: password,
            otpCode: env['T2S_SYNOLOGY_OTP'],
            session: synology.session,
          ),
        ));
      }
    }
  }

  return spaces;
}

Future<int> _runAlbums(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  final synology = config.synology;
  if (synology.url == null ||
      synology.url!.isEmpty ||
      synology.username == null ||
      synology.username!.isEmpty) {
    throw const FormatException(
        'Configurá [synology] url y username en t2s.toml '
        '(o T2S_SYNOLOGY_URL / T2S_SYNOLOGY_USERNAME)');
  }
  final baseUri = Uri.parse(synology.url!);

  final destFlags =
      (command['dest'] as List<String>? ?? const <String>[]).toList();
  final personalRoots = destFlags.isNotEmpty
      ? destFlags
      : [for (final user in config.users) user.home];
  final sharedRoot = (command['shared-root'] as String?) ?? config.sharedRoot;

  final spaces = _buildSpaces(
    config: config,
    personalRoots: personalRoots,
    sharedRoot: sharedRoot,
    logger: logger,
  );

  if (spaces.isEmpty) {
    throw const FormatException(
        'No hay espacios con credenciales para procesar');
  }

  if (command['check'] as bool) {
    var failures = 0;
    for (final space in spaces) {
      final client = SynologyClient(baseUri: baseUri);
      final label = space.shared ? 'compartido' : 'personal';
      try {
        await client.login(space.credentials);
        final folders = await client.listFolders(shared: space.shared);
        if (space.shared) {
          logger.info('[$label] ${space.root} (${space.credentials.username}) '
              '— OK: ${folders.length} carpetas raíz '
              '(los álbumes del espacio compartido no están disponibles '
              'por API en esta versión de DSM)');
        } else {
          final albums = await client.listAlbums();
          logger.info('[$label] ${space.root} '
              '(${space.credentials.username}) — OK: ${albums.length} '
              'álbumes, ${folders.length} carpetas raíz');
        }
      } on Exception catch (error) {
        failures++;
        logger.error('[$label] ${space.root}: $error');
      } finally {
        await client.logout();
        client.close();
      }
    }
    return failures == 0 ? 0 : 2;
  }

  final apply = command['apply'] as bool;
  final batchSize = int.tryParse(command['batch-size'] as String) ?? 100;
  final waitSeconds = int.tryParse(command['wait'] as String) ?? 0;
  logger.info('Álbumes${apply ? '' : ' (dry-run)'} de ${spaces.length} '
      'espacio(s)');

  final result = await runAlbums(
    spaces: spaces,
    baseUri: baseUri,
    options: AlbumsRunOptions(
      apply: apply,
      batchSize: batchSize,
      wait: Duration(seconds: waitSeconds),
    ),
    logger: logger,
  );

  for (final space in result.spaces) {
    logger.info('');
    final label = space.space.shared ? 'compartido' : 'personal';
    logger.info('[$label] ${space.space.root} '
        '(${space.space.credentials.username})');
    for (final warning in space.warnings) {
      logger.warn(warning);
    }
    if (space.error != null) {
      logger.error(space.error!);
      continue;
    }
    for (final album in space.albums) {
      final state = album.created
          ? 'creado'
          : (album.existed
              ? 'existente'
              : (apply ? 'no creado' : 'se crearía'));
      final suffix =
          album.missing.isEmpty ? '' : ' · ${album.missing.length} sin indexar';
      logger.info('  ${album.album}: $state · '
          '${album.matched}/${album.planned} fotos$suffix');
      if (!apply) {
        for (final missing in album.missing.take(3)) {
          logger.info('    falta: $missing');
        }
      }
    }
  }

  logger
    ..info('')
    ..info('Total: ${result.created} álbumes creados · '
        '${result.added} fotos agregadas · '
        '${result.missing} sin indexar · '
        '${result.errors} espacios con error');
  if (!apply) {
    logger.info('Dry-run: no se creó ni agregó nada. Usá --apply.');
  }
  if (result.missing > 0) {
    logger.info('Si faltan fotos, esperá la indexación de Synology Photos y '
        'volvé a correr con --wait 300.');
  }

  final reportPath = command['report'] as String?;
  if (reportPath != null) {
    writeAlbumsReportJson(result, reportPath);
    logger.info('Reporte JSON: $reportPath');
  }

  return (result.errors > 0 || result.missing > 0) ? 2 : 0;
}

String _actionSummary(Map<String, int> byAction) {
  final actions = byAction.keys.toList()..sort();
  return [for (final action in actions) '$action ${byAction[action]}']
      .join(' · ');
}

Future<int> _runVerify(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  final deep = command['deep'] as bool;
  final manifestFlags =
      (command['manifest'] as List<String>? ?? const <String>[]).toList();
  final destFlags =
      (command['dest'] as List<String>? ?? const <String>[]).toList();
  final sourceFlags =
      (command['source'] as List<String>? ?? const <String>[]).toList();
  final sharedRoot = (command['shared-root'] as String?) ?? config.sharedRoot;

  final manifests = <String>[];
  if (manifestFlags.isNotEmpty) {
    manifests.addAll(manifestFlags);
  } else {
    final roots = <String>{
      ...destFlags,
      for (final user in config.users) user.home,
      if (sharedRoot != null) sharedRoot,
    };
    for (final root in roots) {
      final file = p.join(root, '.t2s', 'manifest.jsonl');
      if (File(file).existsSync()) manifests.add(file);
    }
  }
  if (manifests.isEmpty) {
    throw const FormatException('No se encontraron manifiestos: pasá '
        '--manifest o --dest de un destino ya migrado.');
  }

  final sources = sourceFlags.isNotEmpty
      ? sourceFlags
      : [for (final user in config.users) user.takeout];

  logger.info('Verificación${deep ? ' (hash profundo)' : ''}');

  final result = await verifyManifests(
    manifestFiles: manifests,
    sourceRoots: sources,
    deep: deep,
    logger: logger,
  );

  for (final space in result.spaces) {
    logger.info('');
    logger.info('[destino] ${space.root}');
    logger.info('  Manifiesto: ${space.lines} líneas '
        '(${_actionSummary(space.byAction)})');
    logger.info('  Archivos: ${space.expected} esperados · '
        '${space.present} presentes · ${space.missing} faltan · '
        '${space.sizeMismatched} con tamaño distinto');
    if (deep) {
      final without = space.withoutDestHash > 0
          ? ' · ${space.withoutDestHash} sin hash registrado'
          : '';
      logger.info('  Hash: ${space.hashChecked} verificados · '
          '${space.hashMismatched} distintos$without');
    }
    if (space.unresolvedErrors > 0) {
      logger.error('  Errores sin resolver: ${space.unresolvedErrors}');
    }
    for (final problem in space.problems.take(20)) {
      logger.warn('  $problem');
    }
    if (space.problems.length > 20 || space.problemsTruncated) {
      logger.warn('  … (lista completa en el reporte JSON)');
    }
  }

  for (final source in result.sources) {
    logger.info('');
    logger.info('[origen] ${source.source}');
    if (!source.verifiable) {
      logger.warn('  Sin entradas con sourceRoot para este staging: no se '
          'puede verificar la cobertura (¿manifiesto de una versión vieja?).');
      continue;
    }
    logger.info('  Medios: ${source.mediaFiles} · '
        'contabilizados ${source.accounted} · '
        'sin contabilizar ${source.unaccounted}');
    for (final path in source.unaccountedPaths.take(20)) {
      logger.warn('  sin contabilizar: $path');
    }
    if (source.unaccountedPaths.length > 20) {
      logger.warn('  … (lista completa en el reporte JSON)');
    }
  }

  logger
    ..info('')
    ..info('Resultado: ${result.ok ? 'OK' : 'con problemas'} · '
        '${result.missing} faltan · '
        '${result.sizeMismatches} tamaño · '
        '${result.hashMismatches} hash · '
        '${result.unresolvedErrors} errores sin resolver · '
        '${result.unaccounted} sin contabilizar');

  final reportPath = command['report'] as String?;
  if (reportPath != null) {
    writeVerifyReportJson(result, reportPath);
    logger.info('Reporte JSON: $reportPath');
  }

  return result.ok ? 0 : 2;
}

Future<int> _runPipeline(
  ArgResults command,
  String? configPath,
  Logger logger,
) async {
  final config = T2sConfig.load(path: configPath);
  if (config.users.isEmpty) {
    throw const FormatException(
        'pipeline necesita [[users]] en t2s.toml (con zips y/o staging)');
  }
  final apply = command['apply'] as bool;
  final normalize = command['normalize'] as bool;
  final deep = command['deep'] as bool;
  final withAlbums = command['albums'] as bool;
  final concurrency = int.tryParse(command['concurrency'] as String) ?? 4;
  final waitSeconds = int.tryParse(command['wait'] as String) ?? 0;
  if (config.tz == null) {
    logger.warn('No hay tz configurada: las fechas pueden quedar corridas. '
        'Agregá tz = "America/..." en t2s.toml.');
  }
  if (!apply) {
    logger.info('Pipeline en dry-run: no se copia nada a Synology '
        '(solo se prepara el staging).');
  }

  var exitCode = 0;

  // 1. Ingesta por cuenta (solo si hay carpeta de zips configurada).
  for (final user in config.users) {
    final zips = user.zips;
    if (zips == null || zips.isEmpty) continue;
    if (!Directory(zips).existsSync()) {
      logger.warn('Zips de ${_userLabel(user)}: no existe $zips; se saltea. '
          'Las rutas se leen DENTRO del contenedor: revisá los volúmenes de '
          'compose.yaml.');
      continue;
    }
    final hasZips = Directory(zips).listSync().whereType<File>().any((file) =>
        p.extension(file.path).toLowerCase() == '.zip' &&
        !p.basename(file.path).startsWith('._'));
    if (!hasZips) {
      logger.warn('No hay archivos .zip en $zips (${_userLabel(user)}); '
          'se saltea la ingesta.');
      continue;
    }

    logger.info('');
    logger
        .info('Descomprimiendo zips de ${_userLabel(user)} → ${user.takeout}');
    final ingest =
        await ingestZips(source: zips, staging: user.takeout, logger: logger);
    logger.info('Zips: ${ingest.zips.length} · entradas: '
        '${ingest.extractedCount} extraídas, '
        '${ingest.existingCount} ya existían, '
        '${ingest.renamedCount} renombradas');
    if (ingest.errorCount > 0) {
      exitCode = 2;
      logger.error('${ingest.errorCount} entradas con error en los zips de '
          '${_userLabel(user)}');
    }
  }

  // 2. Migración con las cuentas cuyo staging existe.
  final mappings = <MigrationMapping>[];
  for (final user in config.users) {
    if (!Directory(user.takeout).existsSync()) {
      logger.warn('Sin staging para ${_userLabel(user)} (${user.takeout}): '
          'se saltea. ¿Corriste la ingesta? Las rutas se leen DENTRO del '
          'contenedor: revisá los volúmenes de compose.yaml.');
      continue;
    }
    mappings.add(MigrationMapping(
      source: user.takeout,
      dest: user.home,
      user: _userLabel(user),
      owner: user.owner,
    ));
  }
  if (mappings.isEmpty) {
    throw const FormatException('No hay ningún staging existente. Revisá '
        '"zips"/"takeout" en [[users]]: son rutas DENTRO del contenedor, '
        'tienen que estar montadas en compose.yaml (por ejemplo '
        '- /volume2:/volume2).');
  }

  logger.info('');
  final migrateResult = await migrate(
    mappings: mappings,
    folderTemplate: config.folderTemplate,
    motionPolicy: config.motionPolicy,
    onMissingDest: config.onMissingDest,
    fallbackDest: config.fallbackDest,
    sharedRoot: config.sharedRoot,
    sharedAlbums: config.sharedAlbums,
    tz: config.tz,
    apply: apply,
    normalize: normalize,
    duplicateVideos: config.duplicateVideos,
    concurrency: concurrency,
    logger: logger,
  );
  final metadataWarning = migrateResult.normalizeErrors > 0
      ? ' · ${migrateResult.normalizeErrors} sin metadatos'
      : '';
  logger.info('Migración: ${migrateResult.imported} importadas · '
      '${migrateResult.skippedExisting} ya existían · '
      '${migrateResult.skippedDuplicate} duplicadas · '
      '${migrateResult.motionSkipped} motion sueltos · '
      '${migrateResult.errors} errores$metadataWarning · '
      '${humanBytes(migrateResult.bytesCopied)}');
  for (final warning in migrateResult.normalizeWarnings.take(5)) {
    logger.warn('  sin metadatos: $warning');
  }
  if (migrateResult.errors > 0) exitCode = 2;

  // 3. Verificación (si hay manifiestos de corridas anteriores o de esta).
  final manifestFiles = <String>{};
  final roots = <String>{
    for (final user in config.users) user.home,
    if (config.sharedRoot != null) config.sharedRoot!,
  };
  for (final root in roots) {
    final file = p.join(root, '.t2s', 'manifest.jsonl');
    if (File(file).existsSync()) manifestFiles.add(file);
  }
  if (manifestFiles.isNotEmpty) {
    final sources = [
      for (final user in config.users)
        if (Directory(user.takeout).existsSync()) user.takeout,
    ];
    logger.info('');
    final verifyResult = await verifyManifests(
      manifestFiles: manifestFiles.toList(),
      sourceRoots: sources,
      deep: deep,
      logger: logger,
    );
    logger.info('Verificación: ${verifyResult.ok ? 'OK' : 'con problemas'} · '
        '${verifyResult.missing} faltan · '
        '${verifyResult.sizeMismatches} tamaño · '
        '${verifyResult.hashMismatches} hash · '
        '${verifyResult.unresolvedErrors} errores sin resolver · '
        '${verifyResult.unaccounted} sin contabilizar');
    if (!verifyResult.ok) exitCode = 2;
  } else if (apply) {
    logger.warn('No se encontraron manifiestos para verificar todavía.');
  }

  // 4. Álbumes (opcional).
  if (withAlbums) {
    if (config.synology.url == null || config.synology.username == null) {
      logger.warn(
          'Álbumes salteados: falta [synology] url/username en t2s.toml.');
    } else {
      final spaces = _buildSpaces(
        config: config,
        personalRoots: [for (final user in config.users) user.home],
        sharedRoot: config.sharedRoot,
        logger: logger,
      );
      if (spaces.isEmpty) {
        logger.warn('Álbumes salteados: no hay credenciales DSM. Definí '
            'T2S_SYNOLOGY_PASSWORD y T2S_PASSWORD_<CUENTA>.');
      } else {
        logger.info('');
        final albumsResult = await runAlbums(
          spaces: spaces,
          baseUri: Uri.parse(config.synology.url!),
          options: AlbumsRunOptions(
            apply: apply,
            wait: Duration(seconds: waitSeconds),
          ),
          logger: logger,
        );
        logger.info('Álbumes: ${albumsResult.created} creados · '
            '${albumsResult.added} fotos agregadas · '
            '${albumsResult.missing} sin indexar · '
            '${albumsResult.errors} espacios con error');
        if (albumsResult.errors > 0 || albumsResult.missing > 0) {
          exitCode = 2;
          logger.info('Si hay fotos sin indexar, volvé a levantar el pipeline '
              'cuando Synology termine de indexar.');
        }
      }
    }
  }

  logger
    ..info('')
    ..info('Pipeline terminado${exitCode == 0 ? ' OK' : ' con pendientes'}');
  return exitCode;
}

ArgParser _buildParser() {
  final parser = ArgParser()..addFlag('help', abbr: 'h', negatable: false);
  _addGlobalOptions(parser);

  parser.addCommand('version', _commandParser());

  parser.addCommand('ingest', _commandParser())
    ..addOption('source',
        abbr: 's', mandatory: true, help: 'Carpeta con los takeout-*.zip')
    ..addOption('staging',
        help: 'Carpeta de descompresión (default: <source>/.t2s/staging)');

  parser.addCommand('scan', _commandParser())
    ..addOption('source',
        abbr: 's',
        mandatory: true,
        help: 'Carpeta descomprimida (Takeout/Google Photos/…)')
    ..addFlag('hash',
        defaultsTo: true,
        help:
            'Calcular SHA-256 para detectar duplicados (desactivar con --no-hash)')
    ..addOption('report', help: 'Escribir el inventario completo en JSON');

  parser.addCommand('normalize', _commandParser())
    ..addOption('source',
        abbr: 's', mandatory: true, help: 'Carpeta descomprimida a normalizar')
    ..addFlag('apply',
        negatable: false, help: 'Escribir los metadatos (default: dry-run)')
    ..addOption('tz',
        help: 'Zona horaria IANA (default: tz del config o del sistema)')
    ..addOption('concurrency',
        defaultsTo: '4', help: 'Procesos exiftool en paralelo');

  parser.addCommand('migrate', _commandParser())
    ..addOption('source',
        abbr: 's', help: 'Staging de una cuenta (junto con --dest)')
    ..addOption('dest',
        abbr: 'd', help: 'Destino personal (junto con --source)')
    ..addFlag('apply',
        negatable: false, help: 'Importar de verdad (default: dry-run)')
    ..addFlag('normalize',
        defaultsTo: true,
        negatable: true,
        help: 'Normalizar la copia en el destino (--no-normalize para omitir)')
    ..addOption('tz', help: 'Zona horaria IANA (default: tz del config)')
    ..addOption('concurrency', defaultsTo: '4', help: 'Copias en paralelo')
    ..addOption('user',
        help: 'Procesar solo esta cuenta de [[users]] (name o carpeta home)')
    ..addOption('report', help: 'Escribir el resumen de la migración en JSON');

  parser.addCommand('albums', _commandParser())
    ..addMultiOption('dest',
        abbr: 'd',
        help: 'Destino a procesar (repetible; default: homes de [[users]])')
    ..addOption('shared-root', help: 'Raíz del espacio compartido')
    ..addFlag('apply',
        negatable: false,
        help: 'Crear álbumes y agregar fotos (default: dry-run)')
    ..addOption('wait',
        defaultsTo: '0', help: 'Segundos de espera para la indexación')
    ..addOption('batch-size',
        defaultsTo: '100', help: 'Fotos por llamada add_item')
    ..addFlag('check',
        negatable: false, help: 'Solo login y lectura (diagnóstico de la API)')
    ..addOption('report', help: 'Escribir el resumen de álbumes en JSON');

  parser.addCommand('verify', _commandParser())
    ..addMultiOption('dest',
        abbr: 'd', help: 'Destino con manifiesto (repetible)')
    ..addOption('shared-root', help: 'Raíz del espacio compartido')
    ..addMultiOption('manifest', help: 'Manifiesto JSONL explícito (repetible)')
    ..addMultiOption('source',
        abbr: 's', help: 'Staging a verificar como origen (repetible)')
    ..addFlag('deep',
        negatable: false, help: 'Comparar hashes de destino (más lento)')
    ..addOption('report',
        help: 'Escribir el resultado de la verificación en JSON');

  parser.addCommand('pipeline', _commandParser())
    ..addFlag('apply',
        negatable: false,
        help: 'Copiar a Synology y crear álbumes (default: dry-run)')
    ..addFlag('normalize',
        defaultsTo: true,
        negatable: true,
        help: 'Normalizar la copia (--no-normalize para omitir)')
    ..addFlag('deep',
        negatable: false, help: 'Verificación profunda de hashes al final')
    ..addFlag('albums',
        negatable: false,
        help: 'Crear álbumes al final (requiere [synology] y credenciales)')
    ..addOption('wait',
        defaultsTo: '0',
        help: 'Segundos de espera para indexación al crear álbumes')
    ..addOption('concurrency', defaultsTo: '4', help: 'Copias en paralelo');

  return parser;
}

ArgParser _commandParser() {
  final parser = ArgParser()..addFlag('help', abbr: 'h', negatable: false);
  _addGlobalOptions(parser);
  return parser;
}

void _addGlobalOptions(ArgParser parser) {
  parser
    ..addOption('config', abbr: 'c', help: 'Ruta del archivo t2s.toml')
    ..addOption('log-file',
        help: 'Duplicar la salida en este archivo (útil en Docker)')
    ..addFlag('verbose', abbr: 'v', negatable: false, help: 'Salida detallada')
    ..addFlag('quiet',
        abbr: 'q', negatable: false, help: 'Solo warnings y errores')
    ..addFlag('version', negatable: false, help: 'Muestra la versión');
}

bool _flag(ArgResults root, ArgResults command, String name) =>
    command.wasParsed(name) ? command[name] as bool : root[name] as bool;

String? _option(ArgResults root, ArgResults command, String name) =>
    command.wasParsed(name) ? command[name] as String? : root[name] as String?;

String _usage() => '''
t2s $t2sVersion — migración verificable de Google Photos (Takeout) a Synology Photos

Uso: t2s <comando> [opciones]

Comandos:
  ingest    Descomprime los takeout-*.zip a una carpeta de staging (reanudable)
  scan      Inventaría un Takeout descomprimido: fechas, motion, duplicados
  normalize Escribe EXIF/QuickTime/GPS a partir de los sidecars (dry-run por defecto)
  migrate   Copia al destino con deduplicación, routing de álbumes y manifiesto
  albums    Crea los álbumes en Synology Photos por API (dry-run por defecto)
  verify    Verifica destinos y cobertura del origen contra los manifiestos
  pipeline  Hace ingest + migrate + verify (+albums) en una sola corrida
  version   Muestra la versión

Opciones de ingest:
  -s, --source <ruta>   Carpeta con los .zip
      --staging <ruta>  Destino de la descompresión (default: <source>/.t2s/staging)

Opciones de scan:
  -s, --source <ruta>   Carpeta descomprimida
      --no-hash         No calcular SHA-256 (más rápido, sin deduplicación)
      --report <ruta>   Escribir el inventario completo en JSON

Opciones de normalize:
  -s, --source <ruta>   Carpeta descomprimida a normalizar
      --apply           Escribir los metadatos (default: dry-run)
      --tz <iana>       Zona horaria (default: tz del config o del sistema)
      --concurrency N   Procesos exiftool en paralelo (default: 4)

Opciones de migrate:
  -s, --source <ruta>   Staging de una cuenta (junto con --dest)
  -d, --dest <ruta>     Destino personal (junto con --source)
      --apply           Importar de verdad (default: dry-run)
      --no-normalize    No escribir EXIF/QuickTime en la copia del destino
      --tz <iana>       Zona horaria (default: tz del config)
      --concurrency N   Copias en paralelo (default: 4)
      --user <nombre>   Solo esta cuenta de [[users]]
      --report <ruta>   Resumen de la migración en JSON

Opciones de albums:
  -d, --dest <ruta>     Destino a procesar (repetible)
      --shared-root <r> Raíz del espacio compartido
      --apply           Crear álbumes y agregar fotos (default: dry-run)
      --wait <segundos> Esperar la indexación de Synology Photos
      --batch-size N    Fotos por llamada add_item (default: 100)
      --check           Solo login y lectura (diagnóstico de la API)
      --report <ruta>   Resumen de álbumes en JSON

Opciones de verify:
  -d, --dest <ruta>     Destino con manifiesto (repetible)
      --shared-root <r> Raíz del espacio compartido
      --manifest <ruta> Manifiesto JSONL explícito (repetible)
  -s, --source <ruta>   Staging a verificar como origen (repetible)
      --deep            Comparar hashes de destino (más lento)
      --report <ruta>   Resultado en JSON

Opciones de pipeline:
      --apply           Copiar a Synology y crear álbumes (default: dry-run)
      --no-normalize    No escribir EXIF/QuickTime en la copia
      --deep            Verificación profunda de hashes al final
      --albums          Crear álbumes al final (requiere [synology])
      --wait <segundos> Espera de indexación para álbumes (default: 0)
      --concurrency N   Copias en paralelo (default: 4)

Opciones globales (antes o después del comando):
  -c, --config <ruta>   Archivo de configuración TOML (default: ./t2s.toml)
      --log-file <ruta> Duplicar la salida en un archivo (útil en Docker)
  -v, --verbose         Salida detallada
  -q, --quiet           Solo warnings y errores
  -h, --help            Muestra esta ayuda
      --version         Muestra la versión''';
