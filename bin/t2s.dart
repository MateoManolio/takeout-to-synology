import 'dart:io';

import 'package:takeout_to_synology/src/cli/cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runCli(args);
}
