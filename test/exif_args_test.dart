import 'package:takeout_to_synology/src/normalize/exif_args.dart';
import 'package:takeout_to_synology/src/normalize/time_zone.dart';
import 'package:takeout_to_synology/src/takeout/sidecar_metadata.dart';
import 'package:test/test.dart';

void main() {
  final clock = WallClock(
    wallTime: _wall,
    instantUtc: _utc,
    offset: '-03:00',
    hasTime: true,
  );

  test('imagen: EXIF local, GPS y descripción', () {
    final args = buildMetadataArgs(
      path: '/tmp/a.jpg',
      isVideo: false,
      clock: clock,
      geo: const GeoPoint(latitude: -34.6, longitude: -58.4, altitude: 25),
      description: 'Playa',
    );

    expect(args, contains('-DateTimeOriginal=2020:01:01 09:00:00'));
    expect(args, contains('-CreateDate=2020:01:01 09:00:00'));
    expect(args, contains('-ModifyDate=2020:01:01 09:00:00'));
    expect(args, contains('-OffsetTimeOriginal=-03:00'));
    expect(args, contains('-GPSLatitude=34.600000'));
    expect(args, contains('-GPSLatitudeRef=S'));
    expect(args, contains('-GPSLongitude=58.400000'));
    expect(args, contains('-GPSLongitudeRef=W'));
    expect(args, contains('-GPSAltitude=25.00'));
    expect(args, contains('-GPSAltitudeRef=0'));
    expect(args, contains('-ImageDescription=Playa'));
    expect(args, contains('-FileModifyDate=2020:01:01 09:00:00-03:00'));
    expect(args.last, '/tmp/a.jpg');
    expect(args.any((arg) => arg.startsWith('-QuickTime:')), isFalse);
  });

  test('GPS positivo usa refs N/E', () {
    final args = buildMetadataArgs(
      path: '/tmp/a.jpg',
      isVideo: false,
      clock: clock,
      geo: const GeoPoint(
        latitude: 41.9,
        longitude: 12.5,
        altitude: -12,
      ),
    );

    expect(args, contains('-GPSLatitudeRef=N'));
    expect(args, contains('-GPSLongitudeRef=E'));
    expect(args, contains('-GPSAltitudeRef=1'));
    expect(args, contains('-GPSAltitude=12.00'));
  });

  test('sin GPS ni descripción no agrega esos tags', () {
    final args = buildMetadataArgs(
      path: '/tmp/a.jpg',
      isVideo: false,
      clock: clock,
    );

    expect(args.any((arg) => arg.startsWith('-GPS')), isFalse);
    expect(args.any((arg) => arg.startsWith('-ImageDescription')), isFalse);
  });

  test('video: QuickTime con el instante UTC', () {
    final args = buildMetadataArgs(
      path: '/tmp/a.mp4',
      isVideo: true,
      clock: clock,
      description: 'ignorada',
    );

    expect(args, contains('-QuickTime:CreateDate=2020:01:01 12:00:00'));
    expect(args, contains('-QuickTime:TrackCreateDate=2020:01:01 12:00:00'));
    expect(args, contains('-QuickTime:MediaCreateDate=2020:01:01 12:00:00'));
    expect(args.any((arg) => arg.startsWith('-DateTimeOriginal')), isFalse);
    expect(args, contains('-FileModifyDate=2020:01:01 09:00:00-03:00'));
    expect(args.last, '/tmp/a.mp4');
  });
}

final _wall = DateTime(2020, 1, 1, 9);
final _utc = DateTime.utc(2020, 1, 1, 12);
