import 'dart:io';

/// Logger mínimo del CLI: info a stdout, warnings/errores a stderr.
///
/// Si se configura [logFile], además replica todo a un archivo. Es la salida
/// pensada para Docker / Container Manager, donde la consola puede no ser
/// accesible (por ejemplo, cuando la UI falla al abrir los logs).
class Logger {
  final bool quiet;
  final bool verbose;
  final String? logFile;

  bool _fileFailed = false;

  Logger({this.quiet = false, this.verbose = false, this.logFile});

  void info(String message) {
    if (!quiet) stdout.writeln(message);
    _toFile('INFO', message);
  }

  void warn(String message) {
    stderr.writeln('warning: $message');
    _toFile('WARN', message);
  }

  void error(String message) {
    stderr.writeln('error: $message');
    _toFile('ERROR', message);
  }

  void debug(String message) {
    if (verbose && !quiet) stdout.writeln(message);
    if (verbose) _toFile('DEBUG', message);
  }

  void _toFile(String level, String message) {
    final path = logFile;
    if (path == null || _fileFailed) return;
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        '[${DateTime.now().toIso8601String()}] $level $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (error) {
      _fileFailed = true;
      stderr.writeln('warning: no se pudo escribir el log en $path: $error');
    }
  }
}
