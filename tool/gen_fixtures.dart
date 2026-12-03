import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Genera los fixtures sintéticos de `fixtures-synth/`.
///
/// Los archivos generados se commitean: los tests y el CI los usan tal cual.
/// Solo hay que regenerarlos cuando cambien los casos de prueba. Requiere
/// `ffmpeg` en el PATH para crear un JPEG base válido.
///
/// Uso: dart run tool/gen_fixtures.dart [directorio-salida]
Future<void> main(List<String> args) async {
  final outDir = args.isNotEmpty ? args.first : 'fixtures-synth';
  final baseJpeg = await _generateBaseJpeg();

  final jpegA = baseJpeg;
  final jpegB = _insertSegment(baseJpeg, 0xFE, utf8.encode('variant-b'));
  final jpegB2 = _insertSegment(baseJpeg, 0xFE, utf8.encode('variant-b2'));
  final jpegC = _insertSegment(baseJpeg, 0xFE, utf8.encode('ios-name'));
  final jpegD = _insertSegment(baseJpeg, 0xFE, utf8.encode('album-only'));
  final jpegE = _insertSegment(baseJpeg, 0xFE, utf8.encode('whatsapp'));
  final jpegF = _insertSegment(baseJpeg, 0xFE, utf8.encode('pixel'));
  final jpegG = _insertSegment(baseJpeg, 0xFE, utf8.encode('pixel-pair'));
  final jpegH = _insertSegment(baseJpeg, 0xFE, utf8.encode('album-mixed-year'));
  final realMp4 = await _generateBaseMp4();

  final videoMotion = _fakeMp4(seed: 1);
  final videoPair = _fakeMp4(seed: 2);
  final videoAlbum = _fakeMp4(seed: 3);
  final motionJpeg = _makeMotionJpeg(baseJpeg, videoMotion);

  final enRoot = '$outDir/takeout-en/Takeout/Google Photos';
  final esRoot = '$outDir/takeout-es/Takeout/Google Fotos';

  _write('$enRoot/Photos from 2019/IMG_20190714_182203.jpg', jpegA);
  _write('$enRoot/Photos from 2019/IMG_20190715_101500.jpg', jpegB);
  _write(
    '$enRoot/Photos from 2019/IMG_20190715_101500.jpg.supplemental-metadata.json',
    utf8.encode(_sidecarJson(
      title: 'IMG_20190715_101500.jpg',
      takenAtUtc: DateTime.utc(2019, 7, 20, 8, 0, 0),
    )),
  );
  _write('$enRoot/Photos from 2019/MVIMG_20190716_120000.jpg', motionJpeg);
  _write('$enRoot/Photos from 2019/MVIMG_20190716_120000.mp4', videoMotion);
  _write('$enRoot/Photos from 2019/IMG_1234.jpg', jpegC);

  _write('$enRoot/Vacaciones 2019/IMG_20190714_182203.jpg', jpegA);
  _write('$enRoot/Vacaciones 2019/IMG_20190715_101500.jpg', jpegB2);
  _write('$enRoot/Vacaciones 2019/IMG_20200101_000000.jpg', jpegD);
  _write(
    '$enRoot/Vacaciones 2019/IMG_20200101_000000.jpg.json',
    utf8.encode(_sidecarJson(
      title: 'IMG_20200101_000000.jpg',
      takenAtUtc: DateTime.utc(2020, 1, 1, 0, 0, 0),
      latitude: -34.6,
      longitude: -58.4,
    )),
  );

  _write(
    '$enRoot/huerfano.jpg.json',
    utf8.encode(_sidecarJson(
      title: 'huerfano.jpg',
      takenAtUtc: DateTime.utc(2019, 1, 1, 0, 0, 0),
    )),
  );

  _write('$esRoot/Fotos del 2022/IMG-20220115-WA0001.jpg', jpegE);
  _write('$esRoot/Fotos del 2022/PXL_20220116_123456789.jpg', jpegF);
  _write('$esRoot/Fotos del 2022/PXL_20220118_090000.jpg', jpegG);
  _write('$esRoot/Fotos del 2022/PXL_20220118_090000.mp4', videoPair);
  _write('$esRoot/Cumple 2022/IMG_20211231_235959.jpg', jpegH);
  _write('$esRoot/Cumple 2022/VID_20220117_101010.mp4', videoAlbum);

  // Muestras para los tests de normalize: un JPEG y un MP4 válidos de verdad
  // (exiftool necesita un contenedor real para escribir QuickTime).
  _write('$outDir/normalize/photo.jpg', jpegA);
  _write('$outDir/normalize/video.mp4', realMp4);

  stdout.writeln('Fixtures generados en $outDir');
}

Future<Uint8List> _generateBaseJpeg() async {
  return _runFfmpeg([
    '-f',
    'lavfi',
    '-i',
    'color=c=gray:s=2x2',
    '-frames:v',
    '1',
  ], extension: '.jpg');
}

Future<Uint8List> _generateBaseMp4() async {
  return _runFfmpeg([
    '-f',
    'lavfi',
    '-i',
    'testsrc=duration=1:size=32x32:rate=10',
    '-pix_fmt',
    'yuv420p',
  ], extension: '.mp4');
}

Future<Uint8List> _runFfmpeg(
  List<String> inputArgs, {
  required String extension,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('t2s-fixtures-');
  try {
    final target = '${tempDir.path}/out$extension';
    final result = await Process.run('ffmpeg', [
      '-y',
      '-loglevel',
      'error',
      ...inputArgs,
      target,
    ]);
    if (result.exitCode != 0) {
      throw StateError('ffmpeg falló generando el fixture:\n${result.stderr}');
    }
    return File(target).readAsBytesSync();
  } finally {
    tempDir.deleteSync(recursive: true);
  }
}

/// Inserta un segmento JPEG (APP1/COM…) inmediatamente después del SOI.
Uint8List _insertSegment(Uint8List jpeg, int marker, List<int> payload) {
  final length = payload.length + 2;
  final segment = <int>[
    0xFF,
    marker,
    (length >> 8) & 0xFF,
    length & 0xFF,
    ...payload,
  ];
  return Uint8List.fromList([
    ...jpeg.sublist(0, 2),
    ...segment,
    ...jpeg.sublist(2),
  ]);
}

/// Arma un motion photo sintético: JPEG + XMP de GCamera + video appendeado.
Uint8List _makeMotionJpeg(Uint8List jpeg, Uint8List video) {
  final xmp = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:GCamera="http://ns.google.com/photos/1.0/camera/"
    GCamera:MotionPhoto="1"
    GCamera:MotionPhotoVersion="1"
    GCamera:MotionPhotoPresentationTimestampUs="0"/>
  <rdf:Description rdf:about=""
    xmlns:Container="http://ns.google.com/photos/1.0/container/"
    xmlns:Item="http://ns.google.com/photos/1.0/container/item/">
   <Container:Directory>
    <rdf:Seq>
     <rdf:li rdf:parseType="Resource">
      <Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary" Item:Length="0" Item:Padding="0"/>
     </rdf:li>
     <rdf:li rdf:parseType="Resource">
      <Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" Item:Length="${video.length}" Item:Padding="0"/>
     </rdf:li>
    </rdf:Seq>
   </Container:Directory>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>''';
  final payload = <int>[
    ...utf8.encode('http://ns.adobe.com/xap/1.0/'),
    0,
    ...utf8.encode(xmp),
  ];
  final withXmp = _insertSegment(jpeg, 0xE1, payload);
  return Uint8List.fromList([...withXmp, ...video]);
}

/// MP4 sintético mínimo: caja `ftyp` + `mdat` con bytes distintos por [seed].
Uint8List _fakeMp4({required int seed}) {
  final ftyp = <int>[
    0x00,
    0x00,
    0x00,
    0x18,
    ...'ftyp'.codeUnits,
    ...'isom'.codeUnits,
    0x00,
    0x00,
    0x02,
    0x00,
    ...'isomiso2'.codeUnits,
  ];
  final payload = List<int>.generate(64, (i) => (i + seed) & 0xFF);
  final size = payload.length + 8;
  final mdat = <int>[
    (size >> 24) & 0xFF,
    (size >> 16) & 0xFF,
    (size >> 8) & 0xFF,
    size & 0xFF,
    ...'mdat'.codeUnits,
    ...payload,
  ];
  return Uint8List.fromList([...ftyp, ...mdat]);
}

String _sidecarJson({
  required String title,
  required DateTime takenAtUtc,
  double? latitude,
  double? longitude,
}) {
  final seconds = takenAtUtc.millisecondsSinceEpoch ~/ 1000;
  final geo = {
    'latitude': latitude ?? 0.0,
    'longitude': longitude ?? 0.0,
    'altitude': 0.0,
    'latitudeSpan': 0.0,
    'longitudeSpan': 0.0,
  };
  return const JsonEncoder.withIndent('  ').convert({
    'title': title,
    'description': '',
    'imageViews': '1',
    'creationTime': {
      'timestamp': '$seconds',
      'formatted': takenAtUtc.toIso8601String(),
    },
    'photoTakenTime': {
      'timestamp': '$seconds',
      'formatted': takenAtUtc.toIso8601String(),
    },
    'geoData': geo,
    'geoDataExif': geo,
    'people': <Object>[],
    'url': 'https://photos.google.com/photo/sintetico',
  });
}

void _write(String path, List<int> bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}
