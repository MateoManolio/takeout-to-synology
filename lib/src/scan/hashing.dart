import 'dart:io';

import 'package:crypto/crypto.dart';

/// SHA-256 de un archivo, leyéndolo en streaming.
Future<String> sha256File(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}
