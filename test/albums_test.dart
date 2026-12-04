import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:takeout_to_synology/src/synology/albums.dart';
import 'package:takeout_to_synology/src/synology/client.dart';
import 'package:test/test.dart';

import 'support/synology_fakes.dart';

class FakeNas {
  final Map<String, Map<String, int>> albumIds = {
    'personal': {},
    'shared': {},
  };
  final Map<String, Map<int, Map<String, int>>> folders = {
    'personal': {},
    'shared': {},
  };
  final Map<String, Map<int, List<Map<String, Object?>>>> photos = {
    'personal': {},
    'shared': {},
  };
  final Map<String, Map<int, String>> folderPaths = {
    'personal': {0: ''},
    'shared': {0: ''},
  };
  final List<({String space, int albumId, List<int> ids})> added = [];
  int _next = 1000;

  Map<String, dynamic> handle(
    Uri uri,
    Map<String, String> body,
    Map<String, String> headers,
  ) {
    if (isAuthCall(uri)) {
      if (body['method'] == 'logout') return {'success': true};
      return loginSuccess();
    }
    final api = body['api'] ?? '';
    final method = body['method'] ?? '';
    final space = api.startsWith('SYNO.FotoTeam') ? 'shared' : 'personal';

    if (api == 'SYNO.Foto.Browse.Album' && method == 'list') {
      final list = albumIds[space]!
          .entries
          .map((entry) => {
                'id': entry.value,
                'name': entry.key,
                'type': 'normal',
              })
          .toList();
      return {
        'success': true,
        'data': {'list': _page(list, body)}
      };
    }
    if (api == 'SYNO.Foto.Browse.NormalAlbum' && method == 'create') {
      final name = body['name']!;
      final id = _next++;
      albumIds[space]![name] = id;
      return {
        'success': true,
        'data': {
          'album': {'id': id, 'name': name},
        },
      };
    }
    if (api == 'SYNO.Foto.Browse.NormalAlbum' && method == 'add_item') {
      final id = int.parse(body['id']!);
      final ids = (jsonDecode(body['item']!) as List).cast<int>();
      added.add((space: space, albumId: id, ids: ids));
      return {'success': true, 'data': <String, dynamic>{}};
    }
    if (api.endsWith('Browse.Folder')) {
      if (method == 'list_parents') {
        final children = folders[space]![0] ?? {};
        final items = [
          {'id': 1, 'name': '/'},
          for (final entry in children.entries)
            _folder(space, 0, entry.key, entry.value),
        ];
        return {
          'success': true,
          'data': {'list': items}
        };
      }
      final parent = int.tryParse(body['id'] ?? '') ?? 0;
      final children = folders[space]![parent] ?? {};
      final items = [
        for (final entry in children.entries)
          _folder(space, parent, entry.key, entry.value),
      ];
      return {
        'success': true,
        'data': {'list': _page(items, body)}
      };
    }
    if (api.endsWith('Browse.Item') && method == 'list') {
      final folder = int.parse(body['folder_id']!);
      final items = photos[space]![folder] ?? const [];
      return {
        'success': true,
        'data': {'list': _page(items, body)}
      };
    }
    return {
      'success': false,
      'error': {'code': 103},
    };
  }

  Map<String, Object?> _folder(
    String space,
    int parent,
    String name,
    int id,
  ) {
    final prefix = folderPaths[space]![parent] ?? '';
    final full = prefix.isEmpty ? '/$name' : '$prefix/$name';
    folderPaths[space]![id] = full;
    return {'id': id, 'name': full};
  }

  List<Map<String, Object?>> _page(
    List<Map<String, Object?>> all,
    Map<String, String> body,
  ) {
    final offset = int.tryParse(body['offset'] ?? '0') ?? 0;
    final limit = int.tryParse(body['limit'] ?? '100') ?? 100;
    return all.skip(offset).take(limit).toList();
  }
}

void main() {
  late Directory temp;
  late String personalRoot;
  late String sharedRoot;
  late FakeNas nas;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('t2s-albums-');
    personalRoot = p.join(temp.path, 'home', 'Mateo', 'Photos');
    sharedRoot = p.join(temp.path, 'photo');
    Directory(personalRoot).createSync(recursive: true);
    Directory(sharedRoot).createSync(recursive: true);
    nas = FakeNas();
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  SynologySpace personalSpace() => SynologySpace(
        root: personalRoot,
        shared: false,
        credentials:
            const SynologyCredentials(username: 'Mateo', password: 'p'),
      );

  SynologySpace sharedSpace() => SynologySpace(
        root: sharedRoot,
        shared: true,
        credentials:
            const SynologyCredentials(username: 'admin', password: 'p'),
      );

  void writeManifest(String root, List<Map<String, Object?>> entries) {
    final file = File(p.join(root, '.t2s', 'manifest.jsonl'));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      entries.map((entry) => '${jsonEncode(entry)}\n').join(),
    );
  }

  Map<String, Object?> entryJson({
    required String root,
    required String src,
    String? dest,
    List<String> albums = const [],
    String action = 'imported',
    String? duplicateOf,
    int size = 100,
    int? destSize = 110,
    String user = 'mateo',
  }) =>
      {
        'v': 1,
        'sha256': src,
        'size': size,
        'src': src,
        'sourceUser': user,
        'destRoot': root,
        if (dest != null) 'dest': dest,
        if (destSize != null) 'destSize': destSize,
        'albums': albums,
        'action': action,
        if (duplicateOf != null) 'duplicateOf': duplicateOf,
        'ts': DateTime.now().toIso8601String(),
      };

  void seedNas() {
    nas.folders['personal']![0] = {'2019': 1, '2020': 2};
    nas.folders['personal']![1] = {'2019-07': 3};
    nas.folders['personal']![2] = {'2020-01': 4};
    nas.photos['personal']![3] = [
      {'id': 501, 'filename': 'IMG_1.jpg', 'filesize': 110},
    ];
    nas.photos['personal']![4] = [
      {'id': 502, 'filename': 'IMG_2.jpg', 'filesize': 220},
    ];

    nas.folders['shared']![0] = {'2019': 101};
    nas.folders['shared']![101] = {'2019-07': 102};
    nas.photos['shared']![102] = [
      {'id': 601, 'filename': 'IMG_4.jpg', 'filesize': 120},
    ];
  }

  SynologyClient Function(Uri) clientFor(FakeNas fake) =>
      (uri) => SynologyClient(
          baseUri: uri,
          transport: FakeTransport(
            (uri, body, headers) async => fake.handle(uri, body, headers),
          ));

  test('arma el plan desde el manifiesto y avisa duplicados de otra cuenta',
      () {
    writeManifest(personalRoot, [
      entryJson(
        root: personalRoot,
        src: 'a',
        dest: '2019/2019-07/IMG_1.jpg',
        albums: ['Vacaciones 2019'],
      ),
      entryJson(
        root: personalRoot,
        src: 'b',
        dest: '2020/2020-01/IMG_2.jpg',
        albums: ['Cumple'],
      ),
      entryJson(
        root: personalRoot,
        src: 'c',
        action: 'skipped-duplicate',
        duplicateOf: p.join(sharedRoot, '2019/2019-07/IMG_4.jpg'),
        albums: ['Familia'],
      ),
    ]);

    final plan = buildSpaceAlbumsPlan(personalSpace());

    expect(plan.albums.keys, unorderedEquals(['Vacaciones 2019', 'Cumple']));
    expect(plan.albums['Vacaciones 2019']!.single.filename, 'IMG_1.jpg');
    expect(plan.warnings, hasLength(1));
  });

  test('dry-run resuelve fotos pero no crea ni agrega nada', () async {
    writeManifest(personalRoot, [
      entryJson(
        root: personalRoot,
        src: 'a',
        dest: '2019/2019-07/IMG_1.jpg',
        albums: ['Vacaciones 2019'],
        destSize: 110,
      ),
      entryJson(
        root: personalRoot,
        src: 'b',
        dest: '2020/2020-01/IMG_2.jpg',
        albums: ['Cumple'],
        destSize: 220,
      ),
    ]);
    seedNas();
    final uri = Uri.parse('http://nas.local:5000');

    final result = await runAlbums(
      spaces: [personalSpace()],
      baseUri: uri,
      clientFactory: clientFor(nas),
    );

    expect(result.created, 0);
    expect(result.added, 0);
    expect(nas.added, isEmpty);
    expect(nas.albumIds['personal'], isEmpty);
    final albums = result.spaces.single.albums;
    expect(albums.map((album) => album.album),
        unorderedEquals(['Vacaciones 2019', 'Cumple']));
    expect(albums.every((album) => !album.existed && !album.created), isTrue);
    expect(albums.fold<int>(0, (sum, album) => sum + album.matched), 2);
  });

  test('apply crea los álbumes y agrega las fotos', () async {
    writeManifest(personalRoot, [
      entryJson(
        root: personalRoot,
        src: 'a',
        dest: '2019/2019-07/IMG_1.jpg',
        albums: ['Vacaciones 2019'],
        destSize: 110,
      ),
      entryJson(
        root: personalRoot,
        src: 'b',
        dest: '2020/2020-01/IMG_2.jpg',
        albums: ['Cumple'],
        destSize: 220,
      ),
    ]);
    seedNas();
    final uri = Uri.parse('http://nas.local:5000');

    final result = await runAlbums(
      spaces: [personalSpace()],
      baseUri: uri,
      options: const AlbumsRunOptions(apply: true),
      clientFactory: clientFor(nas),
    );

    expect(result.created, 2);
    expect(result.added, 2);
    expect(nas.albumIds['personal']!.keys,
        containsAll(['Vacaciones 2019', 'Cumple']));
    expect(nas.added.expand((call) => call.ids).toSet(), {501, 502});
  });

  test('el espacio compartido se informa como no soportado para álbumes',
      () async {
    writeManifest(sharedRoot, [
      entryJson(
        root: sharedRoot,
        src: 's',
        dest: '2019/2019-07/IMG_4.jpg',
        albums: ['Familia'],
        destSize: 120,
      ),
    ]);
    seedNas();
    final uri = Uri.parse('http://nas.local:5000');

    final plan = buildSpaceAlbumsPlan(sharedSpace());
    expect(plan.albums['Familia'], hasLength(1));

    final result = await runAlbums(
      spaces: [sharedSpace()],
      baseUri: uri,
      options: const AlbumsRunOptions(apply: true),
      clientFactory: clientFor(nas),
    );

    expect(result.errors, 0);
    expect(result.created, 0);
    expect(result.added, 0);
    expect(result.spaces.single.albums, isEmpty);
    expect(
      result.spaces.single.warnings.join(' '),
      contains('espacio compartido'),
    );
    expect(nas.added, isEmpty);
  });

  test('espera la indexación cuando el archivo todavía no aparece', () async {
    writeManifest(personalRoot, [
      entryJson(
        root: personalRoot,
        src: 'a',
        dest: '2019/2019-07/IMG_1.jpg',
        albums: ['Vacaciones 2019'],
      ),
    ]);
    seedNas();
    nas.photos['personal']![3] = [];
    var itemCalls = 0;
    final uri = Uri.parse('http://nas.local:5000');

    final transport = FakeTransport((uri, body, headers) async {
      final isItemList =
          body['api']!.endsWith('Browse.Item') && body['method'] == 'list';
      if (isItemList) {
        itemCalls++;
        if (itemCalls >= 2) {
          nas.photos['personal']![3] = [
            {'id': 501, 'filename': 'IMG_1.jpg', 'filesize': 110},
          ];
        }
      }
      return nas.handle(uri, body, headers);
    });

    final result = await runAlbums(
      spaces: [personalSpace()],
      baseUri: uri,
      options: const AlbumsRunOptions(
        apply: true,
        wait: Duration(seconds: 2),
        pollInterval: Duration(milliseconds: 10),
      ),
      clientFactory: (_) => SynologyClient(baseUri: uri, transport: transport),
    );

    expect(result.spaces.single.albums.single.matched, 1);
    expect(nas.added.single.ids, [501]);
  });

  test('un error de login se reporta por espacio sin romper el resto',
      () async {
    writeManifest(personalRoot, [
      entryJson(
        root: personalRoot,
        src: 'a',
        dest: '2019/2019-07/IMG_1.jpg',
        albums: ['Vacaciones 2019'],
      ),
    ]);
    final uri = Uri.parse('http://nas.local:5000');
    final transport = FakeTransport((uri, body, headers) async => {
          'success': false,
          'error': {'code': 400},
        });

    final result = await runAlbums(
      spaces: [personalSpace()],
      baseUri: uri,
      clientFactory: (_) => SynologyClient(baseUri: uri, transport: transport),
    );

    expect(result.errors, 1);
    expect(result.spaces.single.error, contains('400'));
  });
}
