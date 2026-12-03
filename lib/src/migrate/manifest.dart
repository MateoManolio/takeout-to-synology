import 'dart:convert';
import 'dart:io';

/// Acciones posibles de una entrada del manifiesto.
const manifestActions = {
  'imported',
  'skipped-existing',
  'skipped-duplicate',
  'skipped-motion-duplicate',
  'error',
};

/// Una línea del manifiesto JSONL del destino.
class ManifestEntry {
  final String sha256;
  final int size;
  final String src;
  final String sourceUser;
  final String? sourceRoot;
  final String dateSource;
  final DateTime? takenAt;
  final String? destRel;
  final String destRoot;
  final int? destSize;
  final String? destSha256;
  final List<String> albums;
  final List<String> occurrences;
  final bool? motionEmbedded;
  final String? motionVideoAction;
  final String action;
  final String? duplicateOf;
  final String? error;
  final DateTime timestamp;

  const ManifestEntry({
    required this.sha256,
    required this.size,
    required this.src,
    required this.sourceUser,
    required this.sourceRoot,
    required this.dateSource,
    required this.takenAt,
    required this.destRel,
    required this.destRoot,
    required this.destSize,
    required this.destSha256,
    required this.albums,
    required this.occurrences,
    required this.motionEmbedded,
    required this.motionVideoAction,
    required this.action,
    required this.duplicateOf,
    required this.error,
    required this.timestamp,
  });

  Map<String, Object?> toJson() => {
        'v': 1,
        'sha256': sha256,
        'size': size,
        'src': src,
        'sourceUser': sourceUser,
        if (sourceRoot != null) 'sourceRoot': sourceRoot,
        if (takenAt != null) 'takenAt': takenAt!.toUtc().toIso8601String(),
        'dateSource': dateSource,
        if (destRel != null) 'dest': destRel,
        'destRoot': destRoot,
        if (destSize != null) 'destSize': destSize,
        if (destSha256 != null) 'destSha256': destSha256,
        'albums': albums,
        'occurrences': occurrences,
        if (motionEmbedded != null || motionVideoAction != null)
          'motion': {
            if (motionEmbedded != null) 'embedded': motionEmbedded,
            if (motionVideoAction != null) 'videoAction': motionVideoAction,
          },
        'action': action,
        if (duplicateOf != null) 'duplicateOf': duplicateOf,
        if (error != null) 'error': error,
        'ts': timestamp.toUtc().toIso8601String(),
      };

  static ManifestEntry? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final sha256 = json['sha256'];
    final action = json['action'];
    if (sha256 is! String || action is! String) return null;
    if (!manifestActions.contains(action)) return null;

    final destRoot = json['destRoot'];
    final takenAtRaw = json['takenAt'];
    DateTime? takenAt;
    if (takenAtRaw is String) takenAt = DateTime.tryParse(takenAtRaw);
    final timestampRaw = json['ts'];
    final timestamp = timestampRaw is String
        ? (DateTime.tryParse(timestampRaw) ?? DateTime.now())
        : DateTime.now();

    return ManifestEntry(
      sha256: sha256,
      size: json['size'] is int ? json['size'] as int : 0,
      src: json['src'] is String ? json['src'] as String : '',
      sourceUser:
          json['sourceUser'] is String ? json['sourceUser'] as String : '',
      sourceRoot:
          json['sourceRoot'] is String ? json['sourceRoot'] as String? : null,
      dateSource:
          json['dateSource'] is String ? json['dateSource'] as String : '',
      takenAt: takenAt,
      destRel: json['dest'] is String ? json['dest'] as String : null,
      destRoot: destRoot is String ? destRoot : '',
      destSize: json['destSize'] is int ? json['destSize'] as int : null,
      destSha256:
          json['destSha256'] is String ? json['destSha256'] as String : null,
      albums: _stringList(json['albums']),
      occurrences: _stringList(json['occurrences']),
      motionEmbedded: _motionEmbedded(json['motion']),
      motionVideoAction: _motionVideoAction(json['motion']),
      action: action,
      duplicateOf:
          json['duplicateOf'] is String ? json['duplicateOf'] as String : null,
      error: json['error'] is String ? json['error'] as String : null,
      timestamp: timestamp,
    );
  }

  static List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    return [
      for (final item in value)
        if (item is String) item
    ];
  }

  static bool? _motionEmbedded(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final embedded = value['embedded'];
    return embedded is bool ? embedded : null;
  }

  static String? _motionVideoAction(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final action = value['videoAction'];
    return action is String ? action : null;
  }
}

/// Log append-only del manifiesto en `<dest>/.t2s/manifest.jsonl`.
class ManifestLog {
  final File file;

  ManifestLog(this.file);

  List<ManifestEntry> load() {
    if (!file.existsSync()) return const [];
    final entries = <ManifestEntry>[];
    for (final line in file.readAsLinesSync()) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final entry = ManifestEntry.fromJson(jsonDecode(trimmed));
        if (entry != null) entries.add(entry);
      } catch (_) {
        // Línea corrupta: se ignora y sigue (el manifiesto es un log).
      }
    }
    return entries;
  }

  void append(ManifestEntry entry) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }
}

/// Índice global de hashes ya importados, para deduplicar entre cuentas y
/// entre corridas. Se arma leyendo los manifiestos de todos los destinos.
class ImportRegistry {
  final Map<String, ManifestEntry> _byHash;
  final Set<String> _recorded = {};

  ImportRegistry(this._byHash);

  factory ImportRegistry.fromManifests(Iterable<File> manifestFiles) {
    final entries = <String, ManifestEntry>{};
    final registry = ImportRegistry(entries);
    for (final file in manifestFiles) {
      for (final entry in ManifestLog(file).load()) {
        registry._record(entry);
        if (entry.action != 'imported' && entry.action != 'skipped-existing') {
          continue;
        }
        entries.putIfAbsent(entry.sha256, () => entry);
      }
    }
    return registry;
  }

  ManifestEntry? lookup(String sha256) => _byHash[sha256];

  void register(ManifestEntry entry) {
    if (entry.action != 'imported' && entry.action != 'skipped-existing') {
      return;
    }
    _byHash.putIfAbsent(entry.sha256, () => entry);
    _record(entry);
  }

  /// `true` si ese medio ya dejó una línea con la misma acción en ese destino
  /// para esa cuenta (para no inflar el manifiesto al re-ejecutar).
  bool hasRecord({
    required String destRoot,
    required String sha256,
    required String action,
    required String sourceUser,
  }) =>
      _recorded.contains(_key(destRoot, sha256, action, sourceUser));

  void markRecorded({
    required String destRoot,
    required String sha256,
    required String action,
    required String sourceUser,
  }) {
    _recorded.add(_key(destRoot, sha256, action, sourceUser));
  }

  void _record(ManifestEntry entry) {
    _recorded.add(
        _key(entry.destRoot, entry.sha256, entry.action, entry.sourceUser));
  }

  static String _key(
    String destRoot,
    String sha256,
    String action,
    String sourceUser,
  ) =>
      '$destRoot\u0000$sha256\u0000$action\u0000$sourceUser';

  int get length => _byHash.length;
}
