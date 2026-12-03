import 'dart:io';

import 'package:takeout_to_synology/src/takeout/sidecar_metadata.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('t2s-sidecar-meta-');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  File sidecar(String contents) {
    final file = File('${dir.path}/sidecar.json');
    file.writeAsStringSync(contents);
    return file;
  }

  test('parsea fecha, GPS y descripción', () {
    final metadata = SidecarMetadata.parse(sidecar('''
{
  "title": "IMG_1.jpg",
  "description": "Playa",
  "photoTakenTime": {"timestamp": "1577880000"},
  "geoDataExif": {"latitude": -34.6, "longitude": -58.4, "altitude": 25.0},
  "geoData": {"latitude": -34.5, "longitude": -58.3, "altitude": 0.0}
}
'''));

    expect(metadata, isNotNull);
    expect(metadata!.takenAt, DateTime.utc(2020, 1, 1, 12));
    expect(metadata.geo!.latitude, -34.6);
    expect(metadata.geo!.longitude, -58.4);
    expect(metadata.geo!.altitude, 25.0);
    expect(metadata.description, 'Playa');
  });

  test('prefiere geoDataExif y cae a geoData', () {
    final metadata = SidecarMetadata.parse(sidecar('''
{
  "photoTakenTime": {"timestamp": "1577880000"},
  "geoData": {"latitude": 10.0, "longitude": 20.0, "altitude": 0.0}
}
'''));
    expect(metadata!.geo!.latitude, 10.0);
    expect(metadata.geo!.longitude, 20.0);
  });

  test('ignora el GPS 0,0 (sin ubicación)', () {
    final metadata = SidecarMetadata.parse(sidecar('''
{
  "photoTakenTime": {"timestamp": "1577880000"},
  "geoData": {"latitude": 0.0, "longitude": 0.0, "altitude": 0.0}
}
'''));
    expect(metadata!.geo, isNull);
  });

  test('usa creationTime si falta photoTakenTime', () {
    final metadata = SidecarMetadata.parse(sidecar('''
{"creationTime": {"timestamp": "1577880000"}}
'''));
    expect(metadata!.takenAt, DateTime.utc(2020, 1, 1, 12));
  });

  test('timestamp 0 o inválido devuelve null', () {
    final metadata = SidecarMetadata.parse(sidecar('''
{"photoTakenTime": {"timestamp": "0"}}
'''));
    expect(metadata, isNotNull);
    expect(metadata!.takenAt, isNull);
  });

  test('JSON inválido devuelve null', () {
    expect(SidecarMetadata.parse(sidecar('{no es json')), isNull);
  });
}
