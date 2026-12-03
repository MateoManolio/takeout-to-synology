/// Tipo de archivo dentro de un Takeout.
enum MediaKind { image, video, sidecar, other }

const _imageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'heic',
  'heif',
  'avif',
  'bmp',
  'tif',
  'tiff',
  'dng',
  'cr2',
  'cr3',
  'nef',
  'arw',
  'raf',
  'rw2',
  'orf',
  'raw',
  'srw',
  'pef',
  'jxl',
};

const _videoExtensions = {
  'mp4',
  'm4v',
  'mov',
  '3gp',
  'avi',
  'mkv',
  'webm',
  'mpg',
  'mpeg',
  'wmv',
  'flv',
  'ts',
  'm2ts',
  'mts',
};

/// Clasifica un archivo por su extensión. `.json` es sidecar; `.MP` (Pixel)
/// cuenta como video; `.MP.jpg` como imagen.
MediaKind mediaKindOf(String filename) {
  final lower = filename.toLowerCase();
  if (lower.endsWith('.json')) return MediaKind.sidecar;
  final dot = lower.lastIndexOf('.');
  if (dot <= 0) return MediaKind.other;
  final extension = lower.substring(dot + 1);
  if (_imageExtensions.contains(extension)) return MediaKind.image;
  if (_videoExtensions.contains(extension) || lower.endsWith('.mp')) {
    return MediaKind.video;
  }
  return MediaKind.other;
}

bool isImageFile(String filename) => mediaKindOf(filename) == MediaKind.image;

bool isVideoFile(String filename) => mediaKindOf(filename) == MediaKind.video;

bool isSidecarFile(String filename) =>
    mediaKindOf(filename) == MediaKind.sidecar;
