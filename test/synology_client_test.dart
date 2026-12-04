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
  });

  group('álbumes', () {
    test('pagina la lista y usa la clave list', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        final offset = int.parse(body['offset']!);
        final limit = int.parse(body['limit']!);
        final all = [
          {'id': 1, 'name': 'A', 'type': 'normal'},
          {'id': 2, 'name': 'B', 'type': 'normal'},
          {'id': 3, 'name': 'C', 'type': 'normal'},
        ];
        return {
          'success': true,
          'data': {'list': all.skip(offset).take(limit).toList()},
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
    });

    test('ignora los álbumes condicionales', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {
            'list': [
              {'id': 1, 'name': 'Normal', 'type': 'normal'},
              {'id': 2, 'name': 'Condicional', 'type': 'condition'},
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

      final albums = await client.listAlbums();

      expect(albums.map((album) => album.name), ['Normal']);
    });

    test('createAlbum usa NormalAlbum (versión 1 y fallback a 2)', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        if (body['api'] == 'SYNO.Foto.Browse.NormalAlbum' &&
            body['method'] == 'create') {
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
      expect(
          createCalls.every(
              (call) => call.body['api'] == 'SYNO.Foto.Browse.NormalAlbum'),
          isTrue);
    });

    test('createAlbum tolera una respuesta con data.id', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {'id': 9},
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final album = await client.createAlbum('Cumple');

      expect(album.id, 9);
      expect(album.name, 'Cumple');
    });

    test('addToAlbum manda lotes a NormalAlbum', () async {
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
      expect(
        adds.every(
            (call) => call.body['api'] == 'SYNO.Foto.Browse.NormalAlbum'),
        isTrue,
      );
    });

    test('el espacio compartido no expone álbumes', () async {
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

      await expectLater(
        client.listAlbums(shared: true),
        throwsA(isA<UnsupportedError>()),
      );
      await expectLater(
        client.addToAlbum(1, [2], shared: true),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('carpetas e items', () {
    test('resolveFolderId recorre por ruta', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        if (body['api']!.endsWith('Browse.Folder')) {
          final parent = body['id'];
          if (parent == null) {
            return {
              'success': true,
              'data': {
                'list': [
                  {'id': 10, 'name': '/2019'},
                ],
              },
            };
          }
          if (parent == '10') {
            return {
              'success': true,
              'data': {
                'list': [
                  {'id': 11, 'name': '/2019/2019-07'},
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
          'data': {'list': <Object>[]},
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

    test('listPhotosInFolder parsea la clave list', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        return {
          'success': true,
          'data': {
            'list': [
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

    test('el espacio compartido usa FotoTeam y list_parents', () async {
      final transport = FakeTransport((uri, body, headers) async {
        if (isAuthCall(uri)) return loginSuccess();
        if (body['method'] == 'list_parents') {
          return {
            'success': true,
            'data': {
              'list': [
                {'id': 1, 'name': '/'},
                {'id': 153, 'name': '/2019'},
              ],
            },
          };
        }
        return {
          'success': true,
          'data': {
            'list': <Object>[],
          },
        };
      });
      final client = SynologyClient(
        baseUri: Uri.parse('https://nas.local:5001'),
        transport: transport,
      );
      await client
          .login(const SynologyCredentials(username: 'u', password: 'p'));

      final root = await client.listFolders(shared: true);
      expect(root.map((folder) => folder.name), ['/', '/2019']);
      expect(
        transport.calls.last.body['api'],
        'SYNO.FotoTeam.Browse.Folder',
      );
      expect(transport.calls.last.body['method'], 'list_parents');

      await client.listFolders(parentId: 153, shared: true);
      expect(transport.calls.last.body['method'], 'list');

      await client.listPhotosInFolder(1, shared: true);
      expect(
        transport.calls.last.body['api'],
        'SYNO.FotoTeam.Browse.Item',
      );
    });
  });
}
