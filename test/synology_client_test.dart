import 'package:takeout_to_synology/src/synology/client.dart';
import 'package:test/test.dart';

import 'support/synology_fakes.dart';

void main() {
  group('login', () {
    test('manda credenciales, OTP y guarda el sid', () async {
      final transport = FakeTransport((uri, body, headers) async {
        expect(isAuthCall(uri), isTrue);
        return {
          'success': true,
          'data': {'sid': 'SID', 'synotoken': 'TOK'},
        };
      });

      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client.login(const SynologyCredentials(
        username: 'mateo',
        password: 'secreto',
        otpCode: '123456',
      ));

      final call = transport.calls.single;
      expect(call.uri.path, '/webapi/auth.cgi');
      expect(call.body['api'], 'SYNO.API.Auth');
      expect(call.body['method'], 'login');
      expect(call.body['account'], 'mateo');
      expect(call.body['passwd'], 'secreto');
      expect(call.body['otp_code'], '123456');
      expect(call.body['format'], 'sid');
      expect(client.isLoggedIn, isTrue);
    });

    test('credenciales inválidas lanzan con código 400', () async {
      final transport = FakeTransport((uri, body, headers) async => {
            'success': false,
            'error': {'code': 400},
          });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );

      await expectLater(
        client.login(const SynologyCredentials(username: 'x', password: 'y')),
        throwsA(isA<SynologyApiException>()
            .having((error) => error.code, 'code', 400)),
      );
    });
  });

  group('call', () {
    test('incluye cookie de sesión y token', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {'success': true, 'data': <String, dynamic>{}};
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      await client.call('SYNO.Foto.Browse.Album', 'list');

      final call = transport.calls.last;
      expect(call.uri.path, '/webapi/entry.cgi');
      expect(call.body['api'], 'SYNO.Foto.Browse.Album');
      expect(call.body['method'], 'list');
      expect(call.headers['Cookie'], 'id=SID');
    });

    test('si la sesión expiró (119) se reloguea y reintenta', () async {
      var logins = 0;
      var entryCalls = 0;
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) {
          logins++;
          return loginSuccess(sid: 'SID$logins');
        }
        entryCalls++;
        if (entryCalls == 1) {
          return {
            'success': false,
            'error': {'code': 119},
          };
        }
        return {
          'success': true,
          'data': {'ok': true},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final data = await client.call('SYNO.Foto.Browse.Album', 'list');

      expect(data['ok'], isTrue);
      expect(logins, 2);
      expect(transport.calls.last.headers['Cookie'], 'id=SID2');
    });

    test('pagina listas hasta la última página', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        final offset = int.parse(body['offset']!);
        final limit = int.parse(body['limit']!);
        final all = [
          {'id': 1, 'name': 'A'},
          {'id': 2, 'name': 'B'},
          {'id': 3, 'name': 'C'},
        ];
        return {
          'success': true,
          'data': {'albums': all.skip(offset).take(limit).toList()},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final albums = await client.listAlbums(pageSize: 2);

      expect(albums.map((album) => album.name), ['A', 'B', 'C']);
      expect(
        transport.calls.where((call) => !isAuthCall(call.uri)).length,
        2,
      );
    });
  });

  group('folders e items', () {
    test('resolveFolderId recorre los segmentos', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        if (body['api']!.endsWith('Browse.Folder')) {
          final parent = body['id'];
          if (parent == null) {
            return {
              'success': true,
              'data': {
                'folders': [
                  {'id': 10, 'name': '2019'},
                ],
              },
            };
          }
          if (parent == '10') {
            return {
              'success': true,
              'data': {
                'folders': [
                  {'id': 11, 'name': '2019-07'},
                ],
              },
            };
          }
        }
        return {
          'success': true,
          'data': <String, dynamic>{},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      expect(await client.resolveFolderId(['2019', '2019-07']), 11);
    });

    test('resolveFolderId falla con un segmento inexistente', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {'folders': <Object>[]},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      await expectLater(
        client.resolveFolderId(['no-existe']),
        throwsA(isA<SynologyApiException>()),
      );
    });

    test('listPhotosInFolder parsea id, nombre y tamaño', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {
            'items': [
              {'id': 5, 'filename': 'IMG_1.jpg', 'filesize': 123},
            ],
          },
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final photos = await client.listPhotosInFolder(42);

      expect(photos.single.id, 5);
      expect(photos.single.filename, 'IMG_1.jpg');
      expect(photos.single.size, 123);
    });
  });

  group('creación y álbumes', () {
    test('createAlbum prueba la versión 2 si la 1 no está soportada', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        if (body['method'] == 'create') {
          if (body['version'] == '1') {
            return {
              'success': false,
              'error': {'code': 104},
            };
          }
          return {
            'success': true,
            'data': {
              'album': {'id': 7, 'name': body['name']},
            },
          };
        }
        return {
          'success': true,
          'data': <String, dynamic>{},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final album = await client.createAlbum('Viaje 2019');

      expect(album.id, 7);
      expect(album.name, 'Viaje 2019');
      final createCalls = transport.calls
          .where((call) => call.body['method'] == 'create')
          .toList();
      expect(createCalls.map((call) => call.body['version']), ['1', '2']);
    });

    test('addToAlbum manda lotes con el array JSON en item', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': <String, dynamic>{},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      await client.addToAlbum(9, [1, 2, 3, 4, 5], batchSize: 2);

      final adds = transport.calls
          .where((call) => call.body['method'] == 'add_item')
          .toList();
      expect(adds.map((call) => call.body['item']), ['[1,2]', '[3,4]', '[5]']);
      expect(adds.every((call) => call.body['id'] == '9'), isTrue);
    });

    test('el espacio compartido usa las APIs FotoTeam', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {
            'albums': <Object>[],
            'folders': <Object>[],
            'items': <Object>[],
          },
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      await client.listAlbums(shared: true);
      await client.listFolders(shared: true);
      await client.listPhotosInFolder(1, shared: true);
      await client.addToAlbum(1, [2], shared: true);

      final apis = transport.calls
          .where((call) => !isAuthCall(call.uri))
          .map((call) => call.body['api'])
          .toSet();
      expect(apis, {
        'SYNO.FotoTeam.Browse.Album',
        'SYNO.FotoTeam.Browse.Folder',
        'SYNO.FotoTeam.Browse.Item',
        'SYNO.FotoTeam.Album',
      });
    });
  });
}
