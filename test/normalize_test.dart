import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/normalize/normalize.dart';
import 'package:test/test.dart';

final bool _exiftoolAvailable = _detectExiftool();

bool _detectExiftool() {
  try {
    return Process.runSync('exiftool', ['-ver']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  group(
    'normalize (integración con exiftool)',
    skip: _exiftoolAvailable ? false : 'exiftool no disponible',
    () {
      late Directory temp;
      late Directory staging;
      late File photo;
      late File video;

      setUp(() {
        temp = Directory.systemTemp.createTempSync('t2s-normalize-');
        staging = Directory(p.join(temp.path, 'staging'));
        final folder = Directory(p.join(
          staging.path,
          'Takeout',
          'Google Photos',
          'Photos from 2020',
        ))
          ..createSync(recursive: true);

        photo = File(p.join(folder.path, 'IMG_20200101_000000.jpg'))
          ..writeAsBytesSync(
              File('fixtures-synth/normalize/photo.jpg').readAsBytesSync());
        File('${photo.path}.supplemental-metadata.json').writeAsStringSync(
          _sidecarJson(
            takenAt: 1577880000, // 2020-01-01T12:00:00Z
            latitude: -34.6,
            longitude: -58.4,
            altitude: 25,
            description: 'Playa',
          ),
        );

        video = File(p.join(folder.path, 'VID_20200101_120000.mp4'))
          ..writeAsBytesSync(
              File('fixtures-synth/normalize/video.mp4').readAsBytesSync());
        File('${video.path}.supplemental-metadata.json').writeAsStringSync(
          _sidecarJson(takenAt: 1577880000),
        );
      });

      tearDown(() {
        temp.deleteSync(recursive: true);
      });

      test('dry-run no escribe nada', () async {
        final before = photo.readAsBytesSync();

        final result = await normalizeDirectory(
          source: staging.path,
          tz: 'America/Argentina/Buenos_Aires',
          apply: false,
        );

        expect(result.total, 2);
        expect(result.planned, 2);
        expect(result.written, 0);
        expect(result.samples, isNotEmpty);
        expect(photo.readAsBytesSync(), before);
      });

      test('escribe EXIF, GPS y descripción en imágenes', () async {
        final result = await normalizeDirectory(
          source: staging.path,
          tz: 'America/Argentina/Buenos_Aires',
          apply: true,
        );

        expect(result.written, 2);
        expect(result.errors, 0);

        final tags = _exiftoolJson(photo, [
          'DateTimeOriginal',
          'OffsetTimeOriginal',
          'GPSLatitudeRef',
          'GPSLongitudeRef',
          'ImageDescription',
        ]);
        // 12:00Z en Buenos Aires (UTC-3) es 09:00 local.
        expect(tags['DateTimeOriginal'], '2020:01:01 09:00:00');
        expect(tags['OffsetTimeOriginal'], '-03:00');
        expect(tags['GPSLatitudeRef'], 'South');
        expect(tags['GPSLongitudeRef'], 'West');
        expect(tags['ImageDescription'], 'Playa');
        // El mtime es un instante: se compara como UTC para no depender de la
        // zona horaria de la máquina que corre los tests.
        expect(photo.statSync().modified.toUtc(), DateTime.utc(2020, 1, 1, 12));
      });

      test('escribe QuickTime con el instante UTC en videos', () async {
        await normalizeDirectory(
          source: staging.path,
          tz: 'America/Argentina/Buenos_Aires',
          apply: true,
        );

        // El átomo mvhd guarda el epoch UTC real (independiente del TZ de la
        // máquina): 2020-01-01T12:00:00Z.
        expect(
          _mp4CreationTimeUtc(video),
          DateTime.utc(2020, 1, 1, 12),
        );
      });

      test('es idempotente: la segunda corrida saltea', () async {
        await normalizeDirectory(
          source: staging.path,
          tz: 'America/Argentina/Buenos_Aires',
          apply: true,
        );

        final second = await normalizeDirectory(
          source: staging.path,
          tz: 'America/Argentina/Buenos_Aires',
          apply: true,
        );

        expect(second.planned, 0);
        expect(second.written, 0);
        expect(second.skipped, 2);
      });
    },
  );
}

Map<String, dynamic> _exiftoolJson(
  File file,
  List<String> tags,
) {
  final result = Process.runSync('exiftool', [
    '-j',
    for (final tag in tags) '-$tag',
    file.path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  final decoded = jsonDecode('${result.stdout}') as List<dynamic>;
  return decoded.single as Map<String, dynamic>;
}

/// Lee la fecha de creación del átomo `mvhd` (segundos desde 1904 en UTC).
DateTime? _mp4CreationTimeUtc(File file) {
  final bytes = file.readAsBytesSync();

  int uint32(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];

  // Recorre las cajas de primer nivel hasta encontrar `moov`.
  var offset = 0;
  while (offset + 8 <= bytes.length) {
    final size = uint32(offset);
    final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
    if (type == 'moov') {
      // Busca `mvhd` entre las cajas hijas de moov.
      var child = offset + 8;
      final end = offset + size;
      while (child + 8 <= end && child + 8 <= bytes.length) {
        final childSize = uint32(child);
        final childType =
            String.fromCharCodes(bytes.sublist(child + 4, child + 8));
        if (childType == 'mvhd') {
          final version = bytes[child + 8];
          final seconds = version == 1
              ? ((uint32(child + 12) << 32) | uint32(child + 16))
              : uint32(child + 12);
          const secondsBetween1904And1970 = 2082844800;
          return DateTime.fromMillisecondsSinceEpoch(
            (seconds - secondsBetween1904And1970) * 1000,
            isUtc: true,
          );
        }
        if (childSize <= 0) break;
        child += childSize;
      }
    }
    if (size <= 0) break;
    offset += size;
  }
  return null;
}

String _sidecarJson({
  required int takenAt,
  double? latitude,
  double? longitude,
  double? altitude,
  String? description,
}) {
  final geo = latitude == null
      ? null
      : {
          'latitude': latitude,
          'longitude': longitude,
          'altitude': altitude ?? 0.0,
          'latitudeSpan': 0.0,
          'longitudeSpan': 0.0,
        };
  return const JsonEncoder.withIndent('  ').convert({
    'title': 'sintetico',
    'description': description ?? '',
    'creationTime': {'timestamp': '$takenAt'},
    'photoTakenTime': {'timestamp': '$takenAt'},
    if (geo != null) 'geoData': geo,
    if (geo != null) 'geoDataExif': geo,
  });
}
