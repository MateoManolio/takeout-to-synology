import 'dart:io';

import 'package:toml/toml.dart';

/// Configuración de conexión a Synology Photos (`[synology]` del TOML).
class SynologyConfig {
  final String? url;
  final String? username;
  final String session;
  final bool verifyTls;

  const SynologyConfig({
    this.url,
    this.username,
    this.session = 'webui',
    this.verifyTls = true,
  });
}

/// Un mapeo takeout → destino personal de Synology (tabla `[[users]]` del TOML).
class UserMapping {
  final String? name;
  final String? zips;
  final String takeout;
  final String home;
  final String? owner;
  final String? dsmUser;
  final String? dsmPasswordEnv;

  const UserMapping({
    this.name,
    this.zips,
    required this.takeout,
    required this.home,
    this.owner,
    this.dsmUser,
    this.dsmPasswordEnv,
  });

  Map<String, Object?> toJson() => {
        if (name != null) 'name': name,
        if (zips != null) 'zips': zips,
        'takeout': takeout,
        'home': home,
        if (owner != null) 'owner': owner,
        if (dsmUser != null) 'dsm_user': dsmUser,
        if (dsmPasswordEnv != null) 'dsm_password_env': dsmPasswordEnv,
      };
}

/// Configuración de t2s.
///
/// Prioridad: flags del CLI > variables de entorno `T2S_*` > archivo TOML >
/// defaults. El archivo por defecto es `./t2s.toml` si existe.
class T2sConfig {
  static const motionPolicies = {'detect', 'keep', 'mux'};
  static const duplicateVideoPolicies = {'archive', 'purge', 'keep'};
  static const missingDestPolicies = {'warn', 'fail', 'fallback'};

  final String? tz;
  final String folderTemplate;
  final String motionPolicy;
  final String duplicateVideos;
  final String onMissingDest;
  final String? sharedRoot;
  final List<String> sharedAlbums;
  final List<UserMapping> users;
  final String? staging;
  final String? fallbackDest;
  final SynologyConfig synology;

  const T2sConfig({
    this.tz,
    this.folderTemplate = '{yyyy}/{yyyy-MM}',
    this.motionPolicy = 'detect',
    this.duplicateVideos = 'archive',
    this.onMissingDest = 'warn',
    this.sharedRoot,
    this.sharedAlbums = const [],
    this.users = const [],
    this.staging,
    this.fallbackDest,
    this.synology = const SynologyConfig(),
  });

  /// Carga la configuración desde [path], o desde `./t2s.toml` si existe y
  /// [autoDiscover] es true, y superpone las variables de entorno de [env].
  ///
  /// Lanza [FormatException] si el archivo no existe o hay valores inválidos.
  static T2sConfig load({
    String? path,
    Map<String, String>? env,
    bool autoDiscover = true,
  }) {
    final environment = env ?? Platform.environment;
    final file = _resolveFile(path, autoDiscover);
    final table = file == null ? const <String, Object?>{} : _parse(file);

    String? envOr(String envKey, String? fileValue) =>
        environment['T2S_$envKey'] ?? fileValue;

    final synologyTable = table['synology'];
    final synologyMap = synologyTable is Map
        ? Map<String, Object?>.from(synologyTable)
        : const <String, Object?>{};
    final synology = SynologyConfig(
      url: environment['T2S_SYNOLOGY_URL'] ?? _string(synologyMap, 'url'),
      username: environment['T2S_SYNOLOGY_USERNAME'] ??
          _string(synologyMap, 'username'),
      session: environment['T2S_SYNOLOGY_SESSION'] ??
          _string(synologyMap, 'session') ??
          'webui',
      verifyTls: _bool(
        environment['T2S_SYNOLOGY_VERIFY_TLS'],
        _bool(synologyMap['verify_tls'], true),
      ),
    );

    final config = T2sConfig(
      tz: envOr('TZ', _string(table, 'tz')),
      folderTemplate:
          envOr('FOLDER_TEMPLATE', _string(table, 'folder_template')) ??
              '{yyyy}/{yyyy-MM}',
      motionPolicy:
          envOr('MOTION_POLICY', _string(table, 'motion_policy')) ?? 'detect',
      duplicateVideos:
          envOr('DUPLICATE_VIDEOS', _string(table, 'duplicate_videos')) ??
              'archive',
      onMissingDest:
          envOr('ON_MISSING_DEST', _string(table, 'on_missing_dest')) ?? 'warn',
      sharedRoot: envOr('SHARED_ROOT', _string(table, 'shared_root')),
      sharedAlbums: _stringList(table, 'shared_albums') ?? const [],
      users: _users(table['users']),
      staging: envOr('STAGING', _string(table, 'staging')),
      fallbackDest: envOr('FALLBACK_DEST', _string(table, 'fallback_dest')),
      synology: synology,
    );
    config._validate();
    return config;
  }

  void _validate() {
    void check(String label, String value, Set<String> allowed) {
      if (!allowed.contains(value)) {
        throw FormatException(
            '$label inválido: "$value" (permitidos: ${allowed.join(', ')})');
      }
    }

    check('motion_policy', motionPolicy, motionPolicies);
    check('duplicate_videos', duplicateVideos, duplicateVideoPolicies);
    check('on_missing_dest', onMissingDest, missingDestPolicies);
    if (onMissingDest == 'fallback' &&
        (fallbackDest == null || fallbackDest!.isEmpty)) {
      throw const FormatException(
          'on_missing_dest = "fallback" requiere "fallback_dest"');
    }
    final url = synology.url;
    if (url != null && url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        throw FormatException('synology.url inválida: "$url" '
            '(ejemplo: https://192.168.0.88:5001)');
      }
    }
  }

  static File? _resolveFile(String? path, bool autoDiscover) {
    if (path != null) {
      final file = File(path);
      if (!file.existsSync()) {
        throw FormatException('No existe el archivo de configuración: $path');
      }
      return file;
    }
    if (!autoDiscover) return null;
    final defaultFile = File('t2s.toml');
    return defaultFile.existsSync() ? defaultFile : null;
  }

  static Map<String, Object?> _parse(File file) {
    try {
      return Map<String, Object?>.from(
          TomlDocument.parse(file.readAsStringSync()).toMap());
    } catch (error) {
      throw FormatException('TOML inválido en ${file.path}: $error');
    }
  }

  static String? _string(Map<String, Object?> table, String key) {
    final value = table[key];
    if (value == null) return null;
    if (value is String) return value;
    throw FormatException('"$key" debe ser un string, se encontró: $value');
  }

  static List<String>? _stringList(Map<String, Object?> table, String key) {
    final value = table[key];
    if (value == null) return null;
    if (value is List && value.every((item) => item is String)) {
      return value.cast<String>();
    }
    throw FormatException(
        '"$key" debe ser una lista de strings, se encontró: $value');
  }

  static List<UserMapping> _users(Object? value) {
    if (value == null) return const [];
    if (value is! List) {
      throw const FormatException(
          '"users" debe ser una lista de tablas [[users]]');
    }
    return [
      for (final item in value)
        if (item is Map)
          UserMapping(
            name: item['name'] is String ? item['name'] as String : null,
            zips: item['zips'] is String ? item['zips'] as String : null,
            takeout: _requiredString(item, 'takeout'),
            home: _requiredString(item, 'home'),
            owner: item['owner'] is String ? item['owner'] as String : null,
            dsmUser:
                item['dsm_user'] is String ? item['dsm_user'] as String : null,
            dsmPasswordEnv: item['dsm_password_env'] is String
                ? item['dsm_password_env'] as String
                : null,
          )
        else
          throw FormatException('Entrada de "users" inválida: $item'),
    ];
  }

  static bool _bool(Object? value, bool fallback) {
    if (value == null) return fallback;
    if (value is bool) return value;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    throw FormatException('Valor booleano inválido: $value');
  }

  static String _requiredString(Map<Object?, Object?> table, String key) {
    final value = table[key];
    if (value is String && value.isNotEmpty) return value;
    throw FormatException('"$key" es obligatorio en cada entrada de [[users]]');
  }
}
