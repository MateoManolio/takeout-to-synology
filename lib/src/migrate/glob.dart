/// Expande un glob simple (`*`, `?`) a [RegExp]. `*` matchea cualquier
/// secuencia de caracteres y `?` exactamente uno.
RegExp globToRegExp(String glob) {
  final buffer = StringBuffer('^');
  for (var index = 0; index < glob.length; index++) {
    final char = glob[index];
    if (char == '*') {
      buffer.write('.*');
    } else if (char == '?') {
      buffer.write('.');
    } else {
      buffer.write(RegExp.escape(char));
    }
  }
  buffer.write(r'$');
  return RegExp(buffer.toString());
}

/// Compila una lista de globs de álbumes para reusar los [RegExp].
List<RegExp> compileAlbumGlobs(Iterable<String> globs) =>
    [for (final glob in globs) globToRegExp(glob)];

/// `true` si [album] matchea alguno de los [patterns].
bool matchesAnyGlob(String album, Iterable<RegExp> patterns) =>
    patterns.any((pattern) => pattern.hasMatch(album));
