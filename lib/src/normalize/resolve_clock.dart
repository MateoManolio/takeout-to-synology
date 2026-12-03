import '../scan/scanner.dart';
import 'time_zone.dart';

/// Resuelve la fecha de un medio a un [WallClock], según su origen:
/// un instante (sidecar/mtime) o una hora local inferida del nombre.
WallClock wallClockFor(DateInfo date, TimeZoneContext context) {
  final takenAt = date.takenAt ?? DateTime.now();
  return switch (date.source) {
    DateSource.sidecar ||
    DateSource.fileMtime ||
    DateSource.unknown =>
      context.fromInstant(takenAt, hasTime: date.hasTime),
    DateSource.filename => context.fromWallTime(takenAt, hasTime: date.hasTime),
  };
}
