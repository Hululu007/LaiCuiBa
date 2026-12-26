import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_info.dart';
import '../models/models.dart';
import 'short_drama_follow.dart';
import 'webdav_sync.dart';

const String _kFavorites = 'favorites';
const String _kFolders = 'folders';
const String _kFollows = 'follows';
const String _kShortDrama = 'shortDrama';

/// One device's view of the four synced collections, with per-key change times
/// and deletion tombstones.
///
/// `updated` tracks when a key was last written on any device; `deleted` tracks
/// when a key was removed. Platform login tokens (`FollowAccount`) are never
/// part of this snapshot — they stay local-only.
@immutable
class CollectionSnapshot {
  const CollectionSnapshot({
    this.favorites = const [],
    this.folders = const [],
    this.follows = const [],
    this.shortDramaFollows = const [],
    this.updated = const {},
    this.deleted = const {},
    this.folderOrder = const [],
    this.folderOrderAt = 0,
  });

  final List<FavoriteEntry> favorites;
  final List<FavoriteFolder> folders;
  final List<FollowEntry> follows;
  final List<ShortDramaFollow> shortDramaFollows;
  final Map<String, Map<String, int>> updated;
  final Map<String, Map<String, int>> deleted;
  final List<String> folderOrder;
  final int folderOrderAt;

  static CollectionSnapshot of(CollectionSyncStore store) =>
      CollectionSnapshot(
        favorites: store.favorites,
        folders: store.favoriteFolders,
        follows: store.follows,
        shortDramaFollows: store.shortDramaFollows,
        folderOrder: [for (final folder in store.favoriteFolders) folder.id],
      );

  Map<String, dynamic> toJson() => {
    _kFavorites: [for (final entry in favorites) entry.toJson()],
    _kFolders: [for (final entry in folders) entry.toJson()],
    _kFollows: [for (final entry in follows) entry.toJson()],
    _kShortDrama: [for (final entry in shortDramaFollows) entry.toJson()],
    'updated': _sortedStampMaps(updated),
    'deleted': _sortedStampMaps(deleted),
    'folderOrder': folderOrder,
    'folderOrderAt': folderOrderAt,
  };

  static CollectionSnapshot fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('远端收藏与追更文件格式不对');
    }
    final map = Map<String, dynamic>.from(raw);
    return CollectionSnapshot(
      favorites: _decode(map[_kFavorites], FavoriteEntry.fromJson),
      folders: _decode(map[_kFolders], FavoriteFolder.fromJson),
      follows: _decode(map[_kFollows], FollowEntry.fromJson),
      shortDramaFollows: _decode(
        map[_kShortDrama],
        ShortDramaFollow.fromJson,
      ),
      updated: _decodeStampMaps(map['updated']),
      deleted: _decodeStampMaps(map['deleted']),
      folderOrder: [
        for (final item in map['folderOrder'] is List
            ? map['folderOrder'] as List
            : const [])
          if (item is String) item,
      ],
      folderOrderAt: map['folderOrderAt'] is int
          ? map['folderOrderAt'] as int
          : 0,
    );
  }
}

/// The small file pushed to WebDAV by collection auto-sync.
class CollectionSyncPayload {
  const CollectionSyncPayload({
    required this.snapshot,
    this.syncedAt,
  });

  static const fileName = 'collection-sync.json';
  static const kind = 'collection-sync';

  final CollectionSnapshot snapshot;
  final DateTime? syncedAt;

  Map<String, dynamic> toJson({DateTime? now}) => {
    'app': LcbAppInfo.name,
    'kind': kind,
    'syncedAt': (syncedAt ?? now ?? DateTime.now()).toIso8601String(),
    ...snapshot.toJson(),
  };

  /// Content-only encoding used to decide whether a PUT is needed.
  String canonicalJson() => jsonEncode(snapshot.toJson());

  static CollectionSyncPayload fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('远端收藏与追更文件格式不对');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['kind'] != null && map['kind'] != kind) {
      throw const FormatException('远端文件不是收藏与追更同步文件');
    }
    return CollectionSyncPayload(snapshot: CollectionSnapshot.fromJson(map));
  }
}

/// Result of a two-way merge of the four collections.
class CollectionSyncMerge {
  const CollectionSyncMerge(this.snapshot);

  final CollectionSnapshot snapshot;
}

/// Keeps the newer write for each stable key, lets deletions win over older
/// entries from other devices, resolves folder ordering by its own timestamp,
/// and prunes tombstones older than 90 days.
///
/// Merge is by stable key only: entries whose resource id differs on another
/// device are kept as their own records rather than guessed at by title.
CollectionSyncMerge mergeCollections({
  required CollectionSnapshot local,
  required CollectionSnapshot remote,
  int? now,
}) {
  final current = now ?? DateTime.now().millisecondsSinceEpoch;
  final updated = <String, Map<String, int>>{};
  final deleted = <String, Map<String, int>>{};

  final favorites = _mergeCollection<FavoriteEntry>(
    name: _kFavorites,
    local: local.favorites,
    remote: remote.favorites,
    localUpdated: local.updated[_kFavorites] ?? const {},
    remoteUpdated: remote.updated[_kFavorites] ?? const {},
    localDeleted: local.deleted[_kFavorites] ?? const {},
    remoteDeleted: remote.deleted[_kFavorites] ?? const {},
    keyOf: (e) => e.key,
    fallbackAt: (e) => e.addedAt,
    compare: _byAddedAt<FavoriteEntry>((e) => e.addedAt, (e) => e.key),
    now: current,
    outUpdated: updated,
    outDeleted: deleted,
  );
  final folders = _mergeCollection<FavoriteFolder>(
    name: _kFolders,
    local: local.folders,
    remote: remote.folders,
    localUpdated: local.updated[_kFolders] ?? const {},
    remoteUpdated: remote.updated[_kFolders] ?? const {},
    localDeleted: local.deleted[_kFolders] ?? const {},
    remoteDeleted: remote.deleted[_kFolders] ?? const {},
    keyOf: (e) => e.id,
    fallbackAt: (_) => 0,
    compare: (a, b) => a.id.compareTo(b.id),
    now: current,
    outUpdated: updated,
    outDeleted: deleted,
  );
  final follows = _mergeCollection<FollowEntry>(
    name: _kFollows,
    local: local.follows,
    remote: remote.follows,
    localUpdated: local.updated[_kFollows] ?? const {},
    remoteUpdated: remote.updated[_kFollows] ?? const {},
    localDeleted: local.deleted[_kFollows] ?? const {},
    remoteDeleted: remote.deleted[_kFollows] ?? const {},
    keyOf: (e) => e.key,
    fallbackAt: (e) => e.addedAt,
    compare: _byAddedAt<FollowEntry>((e) => e.addedAt, (e) => e.key),
    now: current,
    outUpdated: updated,
    outDeleted: deleted,
  );
  final shortDrama = _mergeCollection<ShortDramaFollow>(
    name: _kShortDrama,
    local: local.shortDramaFollows,
    remote: remote.shortDramaFollows,
    localUpdated: local.updated[_kShortDrama] ?? const {},
    remoteUpdated: remote.updated[_kShortDrama] ?? const {},
    localDeleted: local.deleted[_kShortDrama] ?? const {},
    remoteDeleted: remote.deleted[_kShortDrama] ?? const {},
    keyOf: (e) => e.key,
    fallbackAt: (e) => e.addedAt,
    compare: _byAddedAt<ShortDramaFollow>((e) => e.addedAt, (e) => e.key),
    now: current,
    outUpdated: updated,
    outDeleted: deleted,
  );

  // Folder order is its own piece of state: the most recently reordered side
  // wins, with any folders known only to the other side appended in order.
  final survivingIds = {for (final folder in folders) folder.id};
  final localOrder = [
    for (final id in local.folderOrder)
      if (survivingIds.contains(id)) id,
  ];
  final remoteOrder = [
    for (final id in remote.folderOrder)
      if (survivingIds.contains(id)) id,
  ];
  final localWins = local.folderOrderAt >= remote.folderOrderAt;
  final order = <String>[
    ...(localWins ? localOrder : remoteOrder),
    for (final id in (localWins ? remoteOrder : localOrder))
      if (!(localWins ? localOrder : remoteOrder).contains(id)) id,
  ];
  for (final folder in folders) {
    if (!order.contains(folder.id)) order.add(folder.id);
  }
  final orderedFolders = [
    for (final id in order)
      for (final folder in folders)
        if (folder.id == id) folder,
  ];

  return CollectionSyncMerge(
    CollectionSnapshot(
      favorites: favorites,
      folders: orderedFolders,
      follows: follows,
      shortDramaFollows: shortDrama,
      updated: updated,
      deleted: deleted,
      folderOrder: order,
      folderOrderAt: localWins ? local.folderOrderAt : remote.folderOrderAt,
    ),
  );
}

/// Minimal store surface needed by [CollectionSyncService].
abstract class CollectionSyncStore {
  List<FavoriteEntry> get favorites;
  List<FavoriteFolder> get favoriteFolders;
  List<FollowEntry> get follows;
  List<ShortDramaFollow> get shortDramaFollows;

  /// Replaces the four synced collections in one pass, leaving accounts and
  /// all other store state untouched.
  Future<void> applyCollectionSync(CollectionSnapshot snapshot);
}

enum CollectionSyncStatus { skipped, synced, failed }

class CollectionSyncResult {
  const CollectionSyncResult({
    required this.status,
    this.message = '',
    this.favorites = 0,
    this.follows = 0,
  });

  final CollectionSyncStatus status;
  final String message;
  final int favorites;
  final int follows;

  bool get synced => status == CollectionSyncStatus.synced;
}

/// Drives the `collection-sync.json` two-way sync on the same lifecycle events
/// and 3-minute timer as history sync, plus the manual 「立即同步」 row.
///
/// Change timestamps are derived by diffing the store against the last synced
/// snapshot kept in a local-only prefs key. That avoids instrumenting every
/// mutation path while still catching edits made while sync was off.
class CollectionSyncService {
  CollectionSyncService(this._store, this._prefs, {HttpClient? http}) {
    _http = http;
  }

  static const stateKey = 'webdav_sync_collection_state';

  final CollectionSyncStore _store;
  final SharedPreferences _prefs;
  HttpClient? _http;

  /// Test seam: builds a client against a local fake WebDAV server.
  @visibleForTesting
  WebDavSyncClient Function(WebDavSyncConfig config)? clientBuilder;

  WebDavSyncConfig _config = const WebDavSyncConfig();
  bool _configLoaded = false;
  Map<String, dynamic> _state = {};
  bool _running = false;
  bool _dirty = false;
  Future<CollectionSyncResult>? _inFlight;

  DateTime? lastSyncedAt;
  String? lastError;

  bool get enabled => _config.isConfigured && _config.autoSyncCollections;
  WebDavSyncConfig get config => _config;

  Future<void> reloadConfig() async {
    _config = await WebDavSyncConfigStore(_prefs).load();
    final raw = _prefs.getString(stateKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _state = Map<String, dynamic>.from(decoded);
        } else {
          _state = {};
        }
      } on FormatException {
        _state = {};
      }
    } else {
      _state = {};
    }
    _configLoaded = true;
  }

  Future<void> setConfig(WebDavSyncConfig config) async {
    await WebDavSyncConfigStore(_prefs).save(config);
    _config = config;
    _configLoaded = true;
  }

  Future<void> _persistState() =>
      _prefs.setString(stateKey, jsonEncode(_state));

  /// Coalesced fire-and-forget sync: safe to call from every trigger.
  void kick() {
    if (!enabled) return;
    if (_running) {
      _dirty = true;
      return;
    }
    _running = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      do {
        _dirty = false;
        final result = await syncNow();
        lastSyncedAt = result.synced ? DateTime.now() : lastSyncedAt;
        lastError = result.status == CollectionSyncStatus.failed
            ? result.message
            : null;
      } while (_dirty && enabled);
    } finally {
      _running = false;
    }
  }

  Future<CollectionSyncResult> syncNow({bool force = false}) async {
    while (_inFlight != null) {
      await _inFlight;
    }
    final run = _performSync(force: force);
    _inFlight = run;
    try {
      return await run;
    } finally {
      _inFlight = null;
    }
  }

  Future<CollectionSyncResult> _performSync({required bool force}) async {
    if (!_configLoaded) await reloadConfig();
    if (!_config.isConfigured) {
      return const CollectionSyncResult(
        status: CollectionSyncStatus.skipped,
        message: '请先配置 WebDAV 服务器',
      );
    }
    if (!enabled && !force) {
      return const CollectionSyncResult(
        status: CollectionSyncStatus.skipped,
        message: '自动同步未开启',
      );
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final localSnapshot = _localSnapshot(now);
    final client = clientBuilder?.call(_config) ??
        WebDavSyncClient(config: _config, http: _http);
    try {
      await client.ensureFolder();
      CollectionSyncPayload remote;
      Uint8List? remoteBytes;
      try {
        remoteBytes = await client.readFile(CollectionSyncPayload.fileName);
        remote = CollectionSyncPayload.fromJson(
          jsonDecode(utf8.decode(remoteBytes)),
        );
      } on WebDavSyncException catch (e) {
        if (!e.isNotFound) rethrow;
        remote = const CollectionSyncPayload(
          snapshot: CollectionSnapshot(),
        );
      } on FormatException {
        // A corrupt remote snapshot must not wipe local data; overwrite it.
        remote = const CollectionSyncPayload(
          snapshot: CollectionSnapshot(),
        );
      }

      final merged = mergeCollections(
        local: localSnapshot,
        remote: remote.snapshot,
        now: now,
      ).snapshot;
      await _store.applyCollectionSync(merged);
      _state = merged.toJson();
      await _persistState();

      final payload = CollectionSyncPayload(snapshot: merged, syncedAt: DateTime.now());
      final canonical = payload.canonicalJson();
      final unchanged = remoteBytes != null &&
          _canonicalOf(remoteBytes) == canonical;
      if (!unchanged) {
        await client.writeFile(
          CollectionSyncPayload.fileName,
          utf8.encode(jsonEncode(payload.toJson())),
        );
      }
      return CollectionSyncResult(
        status: CollectionSyncStatus.synced,
        favorites: merged.favorites.length +
            merged.folders.length,
        follows: merged.follows.length +
            merged.shortDramaFollows.length,
      );
    } on Object catch (e) {
      final message = e is WebDavSyncException ? e.message : '同步失败：$e';
      lastError = message;
      return CollectionSyncResult(
        status: CollectionSyncStatus.failed,
        message: message,
      );
    } finally {
      client.close();
    }
  }

  /// Builds the local snapshot with per-key timestamps derived from the diff
  /// against `_state` (the last merged snapshot). On the very first sync the
  /// existing local records become the baseline, using their stored `addedAt`
  /// where available so they do not spuriously beat a newer remote edit.
  CollectionSnapshot _localSnapshot(int now) {
    final hasBaseline = _state.containsKey('favorites');
    final base = hasBaseline
        ? CollectionSnapshot.fromJson(_state)
        : const CollectionSnapshot();
    final current = CollectionSnapshot.of(_store);

    final updated = <String, Map<String, int>>{};
    final deleted = <String, Map<String, int>>{};
    int folderOrderAt = base.folderOrderAt;

    void diff<T>({
      required String name,
      required List<T> entries,
      required List<T> previous,
      required String Function(T) keyOf,
      int Function(T)? baselineAt,
    }) {
      final before = {
        for (final entry in previous) keyOf(entry): jsonEncode(entry),
      };
      final after = {
        for (final entry in entries) keyOf(entry): entry,
      };
      final stamps = <String, int>{
        for (final item in (base.updated[name] ?? const <String, int>{}).entries)
          item.key: item.value,
      };
      final tombstones = <String, int>{
        for (final item in (base.deleted[name] ?? const <String, int>{}).entries)
          item.key: item.value,
      };
      for (final entry in entries) {
        final key = keyOf(entry);
        if (key.isEmpty) continue;
        final was = before[key];
        if (was == null) {
          stamps[key] = hasBaseline
              ? now
              : (baselineAt?.call(entry) ?? 0);
          tombstones.remove(key);
        } else if (was != jsonEncode(entry)) {
          stamps[key] = now;
        }
      }
      for (final key in before.keys) {
        if (!after.containsKey(key)) tombstones[key] = now;
      }
      updated[name] = stamps;
      deleted[name] = tombstones;
    }

    diff(
      name: _kFavorites,
      entries: current.favorites,
      previous: base.favorites,
      keyOf: (e) => e.key,
      baselineAt: (e) => e.addedAt,
    );
    diff(
      name: _kFolders,
      entries: current.folders,
      previous: base.folders,
      keyOf: (e) => e.id,
    );
    diff(
      name: _kFollows,
      entries: current.follows,
      previous: base.follows,
      keyOf: (e) => e.key,
      baselineAt: (e) => e.addedAt,
    );
    diff(
      name: _kShortDrama,
      entries: current.shortDramaFollows,
      previous: base.shortDramaFollows,
      keyOf: (e) => e.key,
      baselineAt: (e) => e.addedAt,
    );

    if (current.folderOrder.join('\u0000') !=
        base.folderOrder.join('\u0000')) {
      folderOrderAt = now;
    }

    return CollectionSnapshot(
      favorites: current.favorites,
      folders: current.folders,
      follows: current.follows,
      shortDramaFollows: current.shortDramaFollows,
      updated: updated,
      deleted: deleted,
      folderOrder: current.folderOrder,
      folderOrderAt: folderOrderAt,
    );
  }

  @visibleForTesting
  Map<String, Map<String, int>> get deletedState =>
      _decodeStampMaps(_state['deleted']);

  @visibleForTesting
  CollectionSnapshot localSnapshotForTest() =>
      _localSnapshot(DateTime.now().millisecondsSinceEpoch);

  static String? _canonicalOf(List<int> remoteBytes) {
    try {
      return CollectionSyncPayload.fromJson(
        jsonDecode(utf8.decode(remoteBytes)),
      ).canonicalJson();
    } on Object {
      return null;
    }
  }
}

List<T> _decode<T>(
  Object? raw,
  T Function(Map<String, dynamic>) fromJson,
) => [
  if (raw is List)
    for (final item in raw)
      if (item is Map) fromJson(Map<String, dynamic>.from(item)),
];

Map<String, Map<String, int>> _decodeStampMaps(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, Map<String, int>>{};
  for (final entry in raw.entries) {
    if (entry.key is! String || entry.value is! Map) continue;
    final stamps = <String, int>{};
    for (final item in (entry.value as Map).entries) {
      if (item.key is String && item.value is int) {
        stamps[item.key as String] = item.value as int;
      }
    }
    out[entry.key as String] = stamps;
  }
  return out;
}

Map<String, Map<String, int>> _sortedStampMaps(
  Map<String, Map<String, int>> source,
) => {
  for (final name in source.keys.toList()..sort())
    name: Map<String, int>.fromEntries(
      source[name]!.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key)),
    ),
};

Map<String, int> _maxMap(Map<String, int> a, Map<String, int> b) {
  final out = Map<String, int>.from(a);
  for (final entry in b.entries) {
    final current = out[entry.key] ?? 0;
    if (entry.value > current) out[entry.key] = entry.value;
  }
  return out;
}

int Function(T, T) _byAddedAt<T>(
  int Function(T) addedAt,
  String Function(T) keyOf,
) =>
    (a, b) {
      final byTime = addedAt(b).compareTo(addedAt(a));
      return byTime != 0 ? byTime : keyOf(a).compareTo(keyOf(b));
    };

List<T> _mergeCollection<T>({
  required String name,
  required List<T> local,
  required List<T> remote,
  required Map<String, int> localUpdated,
  required Map<String, int> remoteUpdated,
  required Map<String, int> localDeleted,
  required Map<String, int> remoteDeleted,
  required String Function(T) keyOf,
  required int Function(T) fallbackAt,
  required int Function(T, T) compare,
  required int now,
  required Map<String, Map<String, int>> outUpdated,
  required Map<String, Map<String, int>> outDeleted,
}) {
  final tombstones = _maxMap(localDeleted, remoteDeleted);
  final byKey = <String, T>{};
  final times = <String, int>{};
  for (final entry in local) {
    final key = keyOf(entry);
    if (key.isEmpty) continue;
    byKey[key] = entry;
    times[key] = localUpdated[key] ?? fallbackAt(entry);
  }
  for (final entry in remote) {
    final key = keyOf(entry);
    if (key.isEmpty) continue;
    final at = remoteUpdated[key] ?? fallbackAt(entry);
    final current = times[key];
    if (!byKey.containsKey(key) || at > (current ?? 0)) {
      byKey[key] = entry;
      times[key] = at;
    }
  }

  // A deletion at t kills any copy written at or before t; a later write
  // (re-adding on another device) is new state and wins legitimately.
  byKey.removeWhere((key, _) {
    final deletedAt = tombstones[key];
    return deletedAt != null && deletedAt >= (times[key] ?? 0);
  });
  times.removeWhere((key, _) => !byKey.containsKey(key));
  tombstones.removeWhere((key, at) {
    final entryAt = times[key];
    return entryAt != null && at < entryAt;
  });
  final cutoff = now - const Duration(days: 90).inMilliseconds;
  tombstones.removeWhere((_, at) => at < cutoff);

  outUpdated[name] = times;
  outDeleted[name] = tombstones;
  final list = byKey.values.toList()..sort(compare);
  return list;
}
