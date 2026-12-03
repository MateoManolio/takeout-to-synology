import 'dart:io';

import 'package:args/args.dart';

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
  if (command == null) {
    stdout.writeln(_usage());
    return results['help'] == true ? 0 : 64;
  }

  switch (command.name) {
    case 'version':
      stdout.writeln(t2sVersion);
      return 0;
    default:
      stdout.writeln(_usage());
      return 64;
  }
}

ArgParser _buildParser() {
  final parser = ArgParser()..addFlag('help', abbr: 'h', negatable: false);
  _addGlobalOptions(parser);
  parser.addCommand('version', _commandParser());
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
        abbr: 'q', negatable: false, help: 'Solo warnings y errores');
}

String _usage() => '''
t2s $t2sVersion — migración verificable de Google Photos (Takeout) a Synology Photos

Uso: t2s <comando> [opciones]

Comandos:
  version   Muestra la versión

Opciones globales:
  -c, --config <ruta>   Archivo de configuración TOML (default: ./t2s.toml)
  -v, --verbose         Salida detallada
  -q, --quiet           Solo warnings y errores
  -h, --help            Muestra esta ayuda
      --version         Muestra la versión''';
