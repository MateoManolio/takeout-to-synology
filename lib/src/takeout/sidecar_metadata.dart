import 'dart:convert';
import 'dart:io';

/// Coordenadas GPS de un sidecar de Takeout.
class GeoPoint {
  final double latitude;
  final double longitude;
  final double? altitude;

  const GeoPoint({
    required this.latitude,
    required this.longitude,
    this.altitude,
  });
}

/// Metadatos de un sidecar `.json` de Google Takeout.
class SidecarMetadata {
  /// Fecha de captura en UTC (`photoTakenTime` o `creationTime`).
  final DateTime? takenAt;

  /// GPS de EXIF (`geoDataExif`) o el de Google (`geoData`).
  final GeoPoint? geo;

  final String? description;

  const SidecarMetadata({this.takenAt, this.geo, this.description});

  /// Parsea el sidecar; devuelve `null` si no es JSON válido.
  static SidecarMetadata? parse(File sidecar) {
    try {
      final decoded = jsonDecode(sidecar.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return null;
      return SidecarMetadata(
        takenAt: _timestamp(decoded['photoTakenTime']) ??
            _timestamp(decoded['creationTime']),
        geo: _geo(decoded),
        description: _description(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  static DateTime? _timestamp(Object? entry) {
    if (entry is! Map<String, dynamic>) return null;
    final seconds = int.tryParse('${entry['timestamp']}');
    if (seconds == null || seconds <= 0) return null;
    final date =
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    return date.year < 1900 ? null : date;
  }

  static GeoPoint? _geo(Map<String, dynamic> json) =>
      _geoFrom(json['geoDataExif']) ?? _geoFrom(json['geoData']);

  static GeoPoint? _geoFrom(Object? entry) {
    if (entry is! Map<String, dynamic>) return null;
    final latitude = _double(entry['latitude']);
    final longitude = _double(entry['longitude']);
    if (latitude == null || longitude == null) return null;
    // Takeout usa 0,0 cuando no hay ubicación.
    if (latitude == 0 && longitude == 0) return null;
    if (latitude < -90 || latitude > 90) return null;
    if (longitude < -180 || longitude > 180) return null;
    return GeoPoint(
      latitude: latitude,
      longitude: longitude,
      altitude: _double(entry['altitude']),
    );
  }

  static double? _double(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value');

  static String? _description(Map<String, dynamic> json) {
    final value = json['description'];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }
}
