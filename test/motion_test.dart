import 'dart:io';

import 'package:takeout_to_synology/src/motion/detect.dart';
import 'package:test/test.dart';

void main() {
  const enRoot =
      'fixtures-synth/takeout-en/Takeout/Google Photos/Photos from 2019';

  test('detecta el XMP de motion photo en el fixture real', () {
    final image = File('$enRoot/MVIMG_20190716_120000.jpg');
    expect(image.existsSync(), isTrue);
    expect(hasEmbeddedMotionMarker(image), isTrue);
  });

  test('una imagen común no tiene el marcador', () {
    final image = File('$enRoot/IMG_20190714_182203.jpg');
    expect(image.existsSync(), isTrue);
    expect(hasEmbeddedMotionMarker(image), isFalse);
  });

  test('un archivo inexistente devuelve false sin romper', () {
    expect(hasEmbeddedMotionMarker(File('/no/existe.jpg')), isFalse);
  });
}
