import 'dart:convert';
import 'dart:math';

import 'transport.dart';

/// Credenciales de una cuenta de DSM.
class SynologyCredentials {
  final String username;
  final String password;
  final String? otpCode;
  final String session;

  const SynologyCredentials({
    required this.username,
    required this.password,
    this.otpCode,
    this.session = 'webui',
  });
}

/// Error devuelto por la API de DSM.
class SynologyApiException implements Exception {
  final String api;
  final String method;
  final int? code;
  final String message;

  const SynologyApiException({
    required this.api,
    required this.method,
    this.code,
    required this.message,
  });

  @override
  String toString() =>
      'Synology API $api.$method${code == null ? '' : ' (código $code)'}: '
      '$message';
}

class SynologyAlbum {
  final int id;
  final String name;

  const SynologyAlbum({required this.id, required this.name});
}

class SynologyFolder {
  final int id;
  final String name;

  const SynologyFolder({required this.id, required this.name});
}

class SynologyPhoto {
  final int id;
  final String filename;
  final int? size;

  const SynologyPhoto({required this.id, required this.filename, this.size});
}

/// Cliente mínimo de la API no oficial de Synology Photos (`SYNO.Foto` y
/// `SYNO.FotoTeam`).
///
/// Los nombres de API/método son los que usa la web de DSM 7; pueden variar
/// entre versiones. `docs/SYNOLOGY-API.md` documenta los endpoints y cómo
/// validarlos contra un NAS real con `t2s albums --check`.
class SynologyClient {
  final Uri baseUri;
  final SynologyTransport transport;

  SynologyCredentials? _credentials;
  String? _sid;
  String? _synoToken;

  SynologyClient({required this.baseUri, SynologyTransport? transport})
      : transport = transport ?? HttpSynologyTransport();

  bool get isLoggedIn => _sid != null;

  Future<void> login(SynologyCredentials credentials) async {
    _credentials = credentials;
    final body = <String, String>{
      'api': 'SYNO.API.Auth',
      'version': '3',
      'method': 'login',
      'account': credentials.username,
      'passwd': credentials.password,
      'session': credentials.session,
      'format': 'sid',
      'enable_syno_token': 'yes',
      if (credentials.otpCode != null && credentials.otpCode!.isNotEmpty)
        'otp_code': credentials.otpCode!,
    };

    final json = await transport.post(_endpoint('auth.cgi'), body);
    if (json['success'] != true) {
      final code = _errorCode(json);
      throw SynologyApiException(
        api: 'SYNO.API.Auth',
        method: 'login',
        code: code,
        message: _messageFor(code),
      );
    }

    final data = json['data'];
    final map = data is Map<String, dynamic> ? data : const <String, dynamic>{};
    final sid = map['sid'];
    if (sid is! String || sid.isEmpty) {
      throw const SynologyApiException(
        api: 'SYNO.API.Auth',
        method: 'login',
        message: 'La respuesta no trae sid',
      );
    }
    _sid = sid;
    _synoToken = map['synotoken'] is String ? map['synotoken'] as String : null;
  }

  Future<void> logout() async {
    if (_sid == null) return;
    try {
      await transport.post(
        _endpoint('auth.cgi'),
        {
          'api': 'SYNO.API.Auth',
          'version': '1',
          'method': 'logout',
          'session': _credentials?.session ?? 'webui',
        },
        headers: _headers(),
      );
    } catch (_) {
      // El logout es best-effort.
    } finally {
      _sid = null;
      _synoToken = null;
    }
  }

  /// Llama a `entry.cgi` y devuelve `data`. Reintenta una vez si la sesión
  /// expiró (código 119) y hasta 3 veces ante errores de red.
  Future<Map<String, dynamic>> call(
    String api,
    String method, {
    int version = 1,
    Map<String, String> params = const {},
  }) async {
    final body = <String, String>{
      'api': api,
      'version': '$version',
      'method': method,
      ...params,
    };

    var attempt = 0;
    while (true) {
      attempt++;
      try {
        final json = await transport.post(_endpoint('entry.cgi'), body,
            headers: _headers());
        if (json['success'] == true) {
          final data = json['data'];
          return data is Map<String, dynamic> ? data : const {};
        }
        final code = _errorCode(json);
        if (code == 119 && _credentials != null && attempt == 1) {
          await login(_credentials!);
          continue;
        }
        throw SynologyApiException(
          api: api,
          method: method,
          code: code,
          message: _messageFor(code),
        );
      } on SynologyTransportException {
        if (attempt >= 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
      }
    }
  }

  /// Prueba versiones 1 y 2 de una API (DSM 7 devuelve 104 si no soporta la
  /// versión pedida).
  Future<Map<String, dynamic>> _callAnyVersion(
    String api,
    String method, {
    Map<String, String> params = const {},
    List<int> versions = const [1, 2],
  }) async {
    SynologyApiException? lastError;
    for (final version in versions) {
      try {
        return await call(api, method, version: version, params: params);
      } on SynologyApiException catch (error) {
        if (error.code != 104) rethrow;
        lastError = error;
      }
    }
    throw lastError!;
  }

  Future<List<Map<String, dynamic>>> _listPaged(
    String api,
    String method,
    String key,
    Map<String, String> params, {
    int pageSize = 100,
  }) async {
    final results = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      final data = await _callAnyVersion(
        api,
        method,
        params: {...params, 'offset': '$offset', 'limit': '$pageSize'},
      );
      final raw = data[key];
      final page = raw is List
          ? raw.whereType<Map<String, dynamic>>().toList()
          : <Map<String, dynamic>>[];
      results.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return results;
  }

  Future<List<SynologyAlbum>> listAlbums({
    bool shared = false,
    int pageSize = 100,
  }) async {
    if (shared) {
      throw UnsupportedError('Synology Photos no expone álbumes para el '
          'espacio compartido en esta versión de DSM');
    }
    final items = await _listPaged(
      'SYNO.Foto.Browse.Album',
      'list',
      'list',
      const {},
      pageSize: pageSize,
    );
    return [
      for (final item in items)
        if (item['id'] is int &&
            item['name'] is String &&
            (item['type'] == null || item['type'] == 'normal'))
          SynologyAlbum(id: item['id'] as int, name: item['name'] as String),
    ];
  }

  Future<SynologyAlbum> createAlbum(String name, {bool shared = false}) async {
    if (shared) {
      throw UnsupportedError('Synology Photos no expone álbumes para el '
          'espacio compartido en esta versión de DSM');
    }
    final data = await _callAnyVersion(
      'SYNO.Foto.Browse.NormalAlbum',
      'create',
      params: {'name': name},
    );
    final album = data['album'];
    int? id;
    String? albumName;
    if (album is Map<String, dynamic> && album['id'] is int) {
      id = album['id'] as int;
      final value = album['name'];
      if (value is String) albumName = value;
    } else if (data['id'] is int) {
      id = data['id'] as int;
    }
    if (id == null) {
      throw const SynologyApiException(
        api: 'SYNO.Foto.Browse.NormalAlbum',
        method: 'create',
        message: 'La respuesta no trae el álbum creado',
      );
    }
    return SynologyAlbum(id: id, name: albumName ?? name);
  }

  /// Lista carpetas hijas. `parentId == null` lista la raíz del espacio.
  Future<List<SynologyFolder>> listFolders({
    int? parentId,
    bool shared = false,
    int pageSize = 500,
  }) async {
    final api =
        shared ? 'SYNO.FotoTeam.Browse.Folder' : 'SYNO.Foto.Browse.Folder';
    List<Map<String, dynamic>> items;
    if (shared && parentId == null) {
      // En el espacio compartido la raíz se lista con list_parents.
      final data = await _callAnyVersion(api, 'list_parents');
      final raw = data['list'];
      items = raw is List
          ? raw.whereType<Map<String, dynamic>>().toList()
          : <Map<String, dynamic>>[];
    } else {
      items = await _listPaged(
        api,
        'list',
        'list',
        {if (parentId != null) 'id': '$parentId'},
        pageSize: pageSize,
      );
    }
    return [
      for (final item in items)
        if (item['id'] is int && item['name'] is String)
          SynologyFolder(id: item['id'] as int, name: item['name'] as String),
    ];
  }

  /// Resuelve una ruta relativa a la raíz del espacio (por ejemplo
  /// `2019/2019-07`) al `folder_id` que usa la API.
  Future<int> resolveFolderId(
    List<String> segments, {
    bool shared = false,
  }) async {
    var current = 0;
    final visited = <String>[];
    for (final segment in segments) {
      visited.add(segment);
      final expectedPath = '/${visited.join('/')}';
      var folders = await listFolders(
        parentId: current == 0 ? null : current,
        shared: shared,
      );
      // En el espacio compartido, si la raíz no devolvió la carpeta, el
      // listado con id=1 suele ser el nivel superior de /photo.
      if (folders.isEmpty && current == 0 && shared) {
        folders = await listFolders(parentId: 1, shared: shared);
      }
      SynologyFolder? found;
      for (final folder in folders) {
        if (folder.name == expectedPath) {
          found = folder;
          break;
        }
      }
      found ??= _folderByLeaf(folders, segment);
      if (found == null) {
        throw SynologyApiException(
          api: shared
              ? 'SYNO.FotoTeam.Browse.Folder'
              : 'SYNO.Foto.Browse.Folder',
          method: 'list',
          message: 'No se encontró la carpeta "$segment" '
              '(¿el destino configurado es la raíz Photos del usuario?)',
        );
      }
      current = found.id;
    }
    return current;
  }

  static SynologyFolder? _folderByLeaf(
    List<SynologyFolder> folders,
    String segment,
  ) {
    for (final folder in folders) {
      final parts = folder.name.split('/').where((part) => part.isNotEmpty);
      if (parts.isNotEmpty && parts.last == segment) return folder;
    }
    return null;
  }

  Future<List<SynologyPhoto>> listPhotosInFolder(
    int folderId, {
    bool shared = false,
    int pageSize = 200,
  }) async {
    final api = shared ? 'SYNO.FotoTeam.Browse.Item' : 'SYNO.Foto.Browse.Item';
    final items = await _listPaged(
      api,
      'list',
      'list',
      {'folder_id': '$folderId'},
      pageSize: pageSize,
    );
    return [
      for (final item in items)
        if (item['id'] is int && item['filename'] is String)
          SynologyPhoto(
            id: item['id'] as int,
            filename: item['filename'] as String,
            size: item['filesize'] is int ? item['filesize'] as int : null,
          ),
    ];
  }

  /// Agrega fotos a un álbum en lotes (la API recibe un array JSON en `item`).
  Future<void> addToAlbum(
    int albumId,
    List<int> photoIds, {
    bool shared = false,
    int batchSize = 100,
  }) async {
    if (shared) {
      throw UnsupportedError('Synology Photos no expone álbumes para el '
          'espacio compartido en esta versión de DSM');
    }
    if (photoIds.isEmpty) return;
    final size = max(1, batchSize);
    for (var start = 0; start < photoIds.length; start += size) {
      final batch = photoIds.sublist(start, min(start + size, photoIds.length));
      await _callAnyVersion(
        'SYNO.Foto.Browse.NormalAlbum',
        'add_item',
        params: {'id': '$albumId', 'item': jsonEncode(batch)},
      );
    }
  }

  void close() => transport.close();

  Uri _endpoint(String script) {
    final base = baseUri.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base/webapi/$script');
  }

  Map<String, String> _headers() => {
        if (_sid != null) 'Cookie': 'id=$_sid',
        if (_synoToken != null) 'X-SYNO-TOKEN': _synoToken!,
      };

  static int? _errorCode(Map<String, dynamic> json) {
    final error = json['error'];
    if (error is Map<String, dynamic>) {
      final code = error['code'];
      return code is int ? code : null;
    }
    return null;
  }

  static String _messageFor(int? code) => switch (code) {
        100 => 'error desconocido de DSM',
        101 => 'parámetro inválido',
        102 => 'API no encontrada (¿versión de DSM distinta?)',
        103 => 'método no encontrado',
        104 => 'versión de API no soportada',
        105 => 'sin privilegios (¿el usuario tiene acceso a Synology Photos?)',
        106 => 'sesión expirada',
        107 => 'login duplicado',
        119 => 'sesión inválida',
        400 => 'usuario o contraseña incorrectos',
        401 => 'cuenta invitada sin permiso',
        402 => 'permiso denegado',
        403 => 'se requiere código OTP (2FA)',
        404 => 'código OTP inválido',
        407 => 'demasiadas sesiones abiertas',
        _ => 'error de la API',
      };
}
