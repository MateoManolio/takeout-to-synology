import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/logger.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-logger-');
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  test('replica info, warn y error al archivo (aunque quiet)', () {
    final logPath = p.join(temp.path, 'logs', 't2s.log');
    final logger = Logger(quiet: true, logFile: logPath);

    logger.info('hola');
    logger.warn('cuidado');
    logger.error('mal');
    logger.debug('oculto');

    final lines = File(logPath).readAsLinesSync();
    expect(lines.length, 3);
    expect(lines[0], contains('INFO hola'));
    expect(lines[1], contains('WARN cuidado'));
    expect(lines[2], contains('ERROR mal'));
  });

  test('con verbose también escribe debug', () {
    final logPath = p.join(temp.path, 't2s.log');
    final logger = Logger(verbose: true, logFile: logPath);

    logger.debug('detalle');

    expect(File(logPath).readAsLinesSync().single, contains('DEBUG detalle'));
  });

  test('no rompe si no puede escribir el archivo', () {
    final logger = Logger(logFile: '/no/existe/t2s.log');
    expect(() => logger.info('x'), returnsNormally);
  });
}
