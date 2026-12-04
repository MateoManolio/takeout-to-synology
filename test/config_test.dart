import 'dart:io';

import 'package:takeout_to_synology/src/config/config.dart';
import 'package:test/test.dart';

void main() {
  group('T2sConfig.load', () {
    test('usa defaults sin archivo ni entorno', () {
      final config = T2sConfig.load(env: {}, autoDiscover: false);
      expect(config.motionPolicy, 'detect');
      expect(config.duplicateVideos, 'archive');
      expect(config.onMissingDest, 'warn');
      expect(config.folderTemplate, '{yyyy}/{yyyy-MM}');
      expect(config.sharedAlbums, isEmpty);
      expect(config.users, isEmpty);
      expect(config.tz, isNull);
    });

    test('lee un archivo TOML completo', () {
      final dir = Directory.systemTemp.createTempSync('t2s-config-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/t2s.toml')..writeAsStringSync('''
tz = "America/Argentina/Buenos_Aires"
folder_template = "{yyyy}"
motion_policy = "keep"
duplicate_videos = "purge"
on_missing_dest = "fail"
shared_root = "/volume1/photo/Familia"
shared_albums = ["Vacaciones en Bariloche", "Navidad*"]
staging = "/vol0/takeout/mateo"

[[users]]
takeout = "/vol0/takeout/mateo"
home = "/volume1/homes/mateo/Photos"
owner = "mateo"

[[users]]
takeout = "/vol0/takeout/ana"
home = "/volume1/homes/ana/Photos"
''');

      final config = T2sConfig.load(path: file.path, env: {});

      expect(config.tz, 'America/Argentina/Buenos_Aires');
      expect(config.folderTemplate, '{yyyy}');
      expect(config.motionPolicy, 'keep');
      expect(config.duplicateVideos, 'purge');
      expect(config.onMissingDest, 'fail');
      expect(config.sharedRoot, '/volume1/photo/Familia');
      expect(config.sharedAlbums, ['Vacaciones en Bariloche', 'Navidad*']);
      expect(config.staging, '/vol0/takeout/mateo');
      expect(config.users, hasLength(2));
      expect(config.users.first.owner, 'mateo');
      expect(config.users.last.owner, isNull);
    });

    test('las variables de entorno pisan al archivo', () {
      final dir = Directory.systemTemp.createTempSync('t2s-config-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/t2s.toml')
        ..writeAsStringSync('motion_policy = "keep"\n');

      final config = T2sConfig.load(
        path: file.path,
        env: {'T2S_MOTION_POLICY': 'mux', 'T2S_TZ': 'UTC'},
      );

      expect(config.motionPolicy, 'mux');
      expect(config.tz, 'UTC');
    });

    test('rechaza valores inválidos', () {
      expect(
        () => T2sConfig.load(env: {'T2S_MOTION_POLICY': 'romper'}),
        throwsFormatException,
      );
      expect(
        () => T2sConfig.load(env: {'T2S_DUPLICATE_VIDEOS': 'nada'}),
        throwsFormatException,
      );
      expect(
        () => T2sConfig.load(env: {'T2S_ON_MISSING_DEST': 'explotar'}),
        throwsFormatException,
      );
    });

    test('rechaza un archivo inexistente', () {
      expect(
        () => T2sConfig.load(path: '/no/existe/t2s.toml', env: {}),
        throwsFormatException,
      );
    });

    test('lee name y fallback_dest de los usuarios y la config', () {
      final dir = Directory.systemTemp.createTempSync('t2s-config-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/t2s.toml')..writeAsStringSync('''
on_missing_dest = "fallback"
fallback_dest = "/volume1/photo/importados"

[[users]]
name = "mateo"
takeout = "/vol0/takeout/mateo"
home = "/volume1/homes/mateo/Photos"
''');

      final config = T2sConfig.load(path: file.path, env: {});
      expect(config.onMissingDest, 'fallback');
      expect(config.fallbackDest, '/volume1/photo/importados');
      expect(config.users.single.name, 'mateo');
    });

    test('fallback sin fallback_dest es inválido', () {
      expect(
        () => T2sConfig.load(env: {'T2S_ON_MISSING_DEST': 'fallback'}),
        throwsFormatException,
      );
    });

    test('lee la sección synology y los campos dsm de users', () {
      final dir = Directory.systemTemp.createTempSync('t2s-config-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/t2s.toml')..writeAsStringSync('''
[synology]
url = "https://192.168.0.88:5001"
username = "admin"
session = "webui"
verify_tls = false

[[users]]
name = "mateo"
takeout = "/vol0/takeout/mateo"
home = "/volume1/homes/mateo/Photos"
dsm_user = "mateo"
dsm_password_env = "T2S_PASSWORD_MATEO"
''');

      final config = T2sConfig.load(path: file.path, env: {});
      expect(config.synology.url, 'https://192.168.0.88:5001');
      expect(config.synology.username, 'admin');
      expect(config.synology.session, 'webui');
      expect(config.synology.verifyTls, isFalse);
      expect(config.users.single.dsmUser, 'mateo');
      expect(config.users.single.dsmPasswordEnv, 'T2S_PASSWORD_MATEO');
    });

    test('el entorno pisa la sección synology', () {
      final config = T2sConfig.load(env: {
        'T2S_SYNOLOGY_URL': 'http://nas.local:5000',
        'T2S_SYNOLOGY_USERNAME': 'otro',
        'T2S_SYNOLOGY_VERIFY_TLS': 'false',
      });
      expect(config.synology.url, 'http://nas.local:5000');
      expect(config.synology.username, 'otro');
      expect(config.synology.verifyTls, isFalse);
    });

    test('rechaza una url de synology inválida', () {
      expect(
        () => T2sConfig.load(env: {'T2S_SYNOLOGY_URL': 'ftp://nas'}),
        throwsFormatException,
      );
    });
  });
}
