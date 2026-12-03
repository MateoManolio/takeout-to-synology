import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../config/config.dart';
import '../ingest/ingest.dart';
import '../logger.dart';
import '../report/report.dart';
import '../scan/scanner.dart';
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
  version   Muestra la versión

Opciones de ingest:
  -s, --source <ruta>   Carpeta con los .zip
      --staging <ruta>  Destino de la descompresión (default: <source>/.t2s/staging)

Opciones de scan:
  -s, --source <ruta>   Carpeta descomprimida
      --no-hash         No calcular SHA-256 (más rápido, sin deduplicación)
      --report <ruta>   Escribir el inventario completo en JSON

Opciones globales (antes o después del comando):
  -c, --config <ruta>   Archivo de configuración TOML (default: ./t2s.toml)
  -v, --verbose         Salida detallada
  -q, --quiet           Solo warnings y errores
  -h, --help            Muestra esta ayuda
      --version         Muestra la versión''';
