import '../takeout/sidecar_metadata.dart';
import 'time_zone.dart';

/// Arma los argumentos de exiftool (sin `-overwrite_original`) para un archivo.
///
/// Imágenes: fecha EXIF en hora local + `OffsetTimeOriginal`, GPS y descripción.
/// Videos: fechas QuickTime con el instante UTC y `FileModifyDate` con offset
/// explícito, para que el resultado no dependa de la zona del NAS.
List<String> buildMetadataArgs({
  required String path,
  required bool isVideo,
  required WallClock clock,
  GeoPoint? geo,
  String? description,
}) {
  final args = <String>[];

  if (isVideo) {
    final utc = formatExifDate(clock.instantUtc);
    args.addAll([
      '-QuickTime:CreateDate=$utc',
      '-QuickTime:ModifyDate=$utc',
      '-QuickTime:TrackCreateDate=$utc',
      '-QuickTime:TrackModifyDate=$utc',
      '-QuickTime:MediaCreateDate=$utc',
      '-QuickTime:MediaModifyDate=$utc',
    ]);
  } else {
    final wall = formatExifDate(clock.wallTime);
    args.addAll([
      '-DateTimeOriginal=$wall',
      '-CreateDate=$wall',
      '-ModifyDate=$wall',
      '-OffsetTimeOriginal=${clock.offset}',
      '-OffsetTime=${clock.offset}',
    ]);

    if (geo != null) {
      args.addAll([
        '-GPSLatitude=${geo.latitude.abs().toStringAsFixed(6)}',
        '-GPSLatitudeRef=${geo.latitude < 0 ? 'S' : 'N'}',
        '-GPSLongitude=${geo.longitude.abs().toStringAsFixed(6)}',
        '-GPSLongitudeRef=${geo.longitude < 0 ? 'W' : 'E'}',
        if (geo.altitude != null) ...[
          '-GPSAltitude=${geo.altitude!.abs().toStringAsFixed(2)}',
          '-GPSAltitudeRef=${geo.altitude! < 0 ? '1' : '0'}',
        ],
      ]);
    }

    if (description != null && description.isNotEmpty) {
      args.add('-ImageDescription=$description');
    }
  }

  args
    ..add('-FileModifyDate=${formatExifDate(clock.wallTime)}${clock.offset}')
    ..add(path);
  return args;
}
