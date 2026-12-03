import 'dart:io';

/// Logger mínimo del CLI: info a stdout, warnings/errores a stderr.
class Logger {
  final bool quiet;
  final bool verbose;

  const Logger({this.quiet = false, this.verbose = false});

  void info(String message) {
    if (!quiet) stdout.writeln(message);
  }

  void warn(String message) {
    stderr.writeln('warning: $message');
  }

  void error(String message) {
    stderr.writeln('error: $message');
  }

  void debug(String message) {
    if (verbose && !quiet) stdout.writeln(message);
  }
}
