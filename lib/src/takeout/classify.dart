import 'dart:io';

import 'package:path/path.dart' as p;

import 'media.dart';
import '../util/filename.dart';

/// Tipo de carpeta de primer nivel dentro de la raíz de fotos del Takeout.
enum FolderKind { year, album }

/// Resultado de clasificar una carpeta de primer nivel.
class FolderClassification {
  final String name;
  final FolderKind kind;
  final int? year;
  final String reason;

  const FolderClassification({
    required this.name,
    required this.kind,
    this.year,
    required this.reason,
  });

  Map<String, Object?> toJson() => {
        'name': name,
        'kind': kind.name,
        'year': year,
        'reason': reason,
      };
}

const _skippedDirNames = {'.t2s', '@eaDir', '#recycle', '__MACOSX'};

/// `Google Photos`, `Google Fotos`, `Google Fotografías`, `照片`, `Фото`…
final _photosRootPattern =
    RegExp(r'photo|foto|fotograf|照片|фото', caseSensitive: false);

/// Detecta las raíces de fotos (`Takeout/<Google Photos>/`) a partir de
/// [source]. Acepta el staging completo, la carpeta `Takeout/` o la raíz de
/// fotos directamente.
List<Directory> findPhotosRoots(String source) {
  final dir = Directory(source);
  final takeout = Directory(p.join(dir.path, 'Takeout'));
  if (takeout.existsSync()) {
    final children = _subdirs(takeout);
    final matches = children
        .where((child) => _photosRootPattern.hasMatch(p.basename(child.path)))
        .toList();
    if (matches.isNotEmpty) return matches;
    if (children.length == 1) return children;
    return const [];
  }

  if (_containsMedia(dir, maxDepth: 2)) return [dir];

  final children = _subdirs(dir);
  final matches = children
      .where((child) => _photosRootPattern.hasMatch(p.basename(child.path)))
      .toList();
  return matches;
}

/// Clasifica una carpeta de primer nivel por nombre y contenido.
///
/// Si el nombre termina en un año, se considera carpeta de año salvo que las
/// fechas conocidas (sidecar/nombre, sin mtime) demuestren lo contrario: al
/// menos el 80% debe caer en ese año. Así `Vacaciones 2019` con fotos de 2020
/// se trata como álbum, sin depender del idioma del Takeout.
FolderClassification classifyFolder(
  String name,
  Iterable<DateTime?> knownDates,
) {
  final year = trailingYear(name);
  if (year == null) {
    return FolderClassification(
      name: name,
      kind: FolderKind.album,
      reason: 'el nombre no termina en un año',
    );
  }

  final dates = knownDates.whereType<DateTime>().toList();
  if (dates.isEmpty) {
    return FolderClassification(
      name: name,
      kind: FolderKind.year,
      year: year,
      reason: 'año en el nombre, sin fechas verificables',
    );
  }

  final matching = dates.where((date) => date.year == year).length;
  final ratio = matching / dates.length;
  if (ratio >= 0.8) {
    return FolderClassification(
      name: name,
      kind: FolderKind.year,
      year: year,
      reason: '$matching/${dates.length} fechas son de $year',
    );
  }
  return FolderClassification(
    name: name,
    kind: FolderKind.album,
    reason: 'solo $matching/${dates.length} fechas son de $year',
  );
}

final _trailingYearPattern = RegExp(r'(?:^|\D)((?:19|20)\d{2})\)?\s*$');

/// Extrae el año final del nombre (`Photos from 2019` → 2019), o `null`.
int? trailingYear(String name) {
  final match = _trailingYearPattern.firstMatch(stripNameSuffixes(name.trim()));
  return match == null ? null : int.parse(match.group(1)!);
}

bool isIgnoredDirName(String name) =>
    name.startsWith('.') || _skippedDirNames.contains(name);

bool isIgnoredFileName(String name) =>
    name.startsWith('._') || name == '.DS_Store' || name == 'Thumbs.db';

List<Directory> _subdirs(Directory dir) {
  final dirs = dir
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where((child) => !isIgnoredDirName(p.basename(child.path)))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return dirs;
}

bool _containsMedia(Directory dir, {required int maxDepth}) {
  var found = false;

  void visit(Directory current, int depth) {
    for (final entity in current.listSync(followLinks: false)) {
      if (found) return;
      if (entity is Directory) {
        if (depth < maxDepth && !isIgnoredDirName(p.basename(entity.path))) {
          visit(entity, depth + 1);
        }
        continue;
      }
      if (entity is File) {
        final name = p.basename(entity.path);
        if (isImageFile(name) || isVideoFile(name)) {
          found = true;
          return;
        }
      }
    }
  }

  try {
    visit(dir, 0);
  } on FileSystemException {
    return false;
  }
  return found;
}
