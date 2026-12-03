import 'dart:convert';
import 'dart:io';

/// Marcador XMP de motion photo: `GCamera:MotionPhoto="1"`, `MotionPhoto=1`
/// (legacy Android) o `MotionPhoto_Data` (Samsung).
final _motionMarker = RegExp(r'MotionPhoto(?:="1"|=1|_Data)');

/// Detecta si una imagen trae el video embebido (motion photo).
///
/// Lee solo el encabezado del archivo: el XMP viaja en un segmento APP1 antes
/// de los datos de imagen. Devuelve `false` si el archivo no se puede leer.
bool hasEmbeddedMotionMarker(File image, {int maxBytes = 512 * 1024}) {
  RandomAccessFile? handle;
  try {
    handle = image.openSync();
    final length = handle.lengthSync();
    final toRead = length < maxBytes ? length : maxBytes;
    final bytes = handle.readSync(toRead);
    return _motionMarker.hasMatch(latin1.decode(bytes, allowInvalid: true));
  } on FileSystemException {
    return false;
  } finally {
    handle?.closeSync();
  }
}
