import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_info.dart';
import '../models/models.dart';
import 'webdav_sync.dart';

/// The one small file pushed to WebDAV by history auto-sync.
///
/// It is intentionally not a full backup: entries are keyed by the stable
/// `sourceId|siteKey|vodId`, and [deleted] carries deletion tombstones so a
/// record removed on one device is never resurrected by another device's copy.
class HistorySyncPayload {
  const HistorySyncPayload({
    this.entries = const [],
    this.deleted = const {},
  });

  static const fileName = 'history-sync.json';
  static const kind = 'history-sync';

  final List<HistoryEntry> entries;
  final Map<String, int> deleted;

  Map<String, dynamic> toJson({DateTime? now}) => {
    'app': LcbAppInfo.name,
    'kind': kind,
    'syncedAt': (now ?? DateTime.now()).toIso8601String(),
    'entries': [for (final entry in entries) entry.toJson()],
    'deleted': deleted,
  };

  /// Content-only encoding used to decide whether a PUT is needed. Excluding
  /// `syncedAt` avoids uploading the same snapshot twice in a row.
  String canonicalJson() => jsonEncode({
    'kind': kind,
    'entries': [for (final entry in entries) entry.toJson()],
    'deleted': deleted,
  });

  static HistorySyncPayload fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('远端观看历史文件格式不对');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['kind'] != null && map['kind'] != kind) {
      throw const FormatException('远端文件不是观看历史同步文件');
    }
    final entries = <HistoryEntry>[];
    if (map['entries'] is List) {
      for (final item in map['entries'] as List) {
        if (item is Map) {
          entries.add(HistoryEntry.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final deleted = <String, int>{};
    if (map['deleted'] is Map) {
      for (final entry in (map['deleted'] as Map).entries) {
        final key = entry.key;
        if (key is String && entry.value is int) {
          deleted[key] = entry.value as int;
        }
      }
    }
    return HistorySyncPayload(entries: entries, deleted: deleted);
  }
}

/// Result of a two-way history merge.
class HistorySyncMerge {
  const HistorySyncMerge({required this.entries, required this.deleted});

  final List<HistoryEntry> entries;
  final Map<String, int> deleted;
}

/// Keeps the newer progress for each key, lets deletions win over older
/// entries from other devices, and prunes tombstones older than 90 days.
///
/// Merge is by stable key only: a record whose resource id differs on another
/// device is kept as its own entry rather than guessed at by title.
HistorySyncMerge mergeHistory({
  required List<HistoryEntry> local,
  required List<HistoryEntry> remote,
  required Map<String, int> localDeleted,
  required Map<String, int> remoteDeleted,
  int? now,
}) {
  final tombstones = <String, int>{...localDeleted};
  for (final entry in remoteDeleted.entries) {
    final current = tombstones[entry.key] ?? 0;
    if (entry.value > current) tombstones[entry.key] = entry.value;
  }

  final byKey = <String, HistoryEntry>{
    for (final entry in local) entry.key: entry,
  };
  for (final entry in remote) {
    final current = byKey[entry.key];
    if (current == null || entry.updatedAt > current.updatedAt) {
      byKey[entry.key] = entry;
    }
  }

  // A deletion at t kills any copy written at or before t; a later watch
  // (re-watching on another device) is new progress and wins legitimately.
  byKey.removeWhere((key, entry) {
    final deletedAt = tombstones[key];
    return deletedAt != null && deletedAt >= entry.updatedAt;
  });
  // Re-watching a deleted entry makes its old tombstone obsolete.
  tombstones.removeWhere((key, _) {
    final entry = byKey[key];
    return entry != null && tombstones[key]! < entry.updatedAt;
  });

  final cutoff =
      (now ?? DateTime.now().millisecondsSinceEpoch) -
      const Duration(days: 90).inMilliseconds;
  tombstones.removeWhere((_, at) => at < cutoff);

  final entries = byKey.values.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return HistorySyncMerge(entries: entries, deleted: tombstones);
}

/// Minimal store surface needed by [HistorySyncService], so the service can
/// be tested without constructing the whole [AppStore].
abstract class HistorySyncStore {
  List<HistoryEntry> get history;
  Future<void> applyHistorySync(List<HistoryEntry> entries);
}

enum HistorySyncStatus { skipped, synced, failed }

class HistorySyncResult {
  const HistorySyncResult({
    required this.status,
    this.message = '',
    this.entries = 0,
  });

  final HistorySyncStatus status;
  final String message;
  final int entries;

  bool get synced => status == HistorySyncStatus.synced;
}

/// Drives the `history-sync.json` two-way sync on lifecycle events, a 3-minute
/// foreground timer, history changes and the manual "立即同步" row.
///
/// Config and tombstones live in their own shared_preferences keys, never in
/// the backup bundle. All network errors are caught and surfaced as a status
/// rather than crashing the app or a lifecycle callback.
class HistorySyncService {
  HistorySyncService(this._store, this._prefs, {HttpClient? http}) {
    _http = http;
  }

  static const tombstonesKey = 'webdav_sync_history_tombstones';

  final HistorySyncStore _store;
  final SharedPreferences _prefs;
  HttpClient? _http;

  /// Test seam: builds a client against a local fake WebDAV server.
  @visibleForTesting
  WebDavSyncClient Function(WebDavSyncConfig config)? clientBuilder;

  WebDavSyncConfig _config = const WebDavSyncConfig();
  bool _configLoaded = false;
  Map<String, int> _deleted = const {};
  bool _running = false;
  bool _dirty = false;
  Future<HistorySyncResult>? _inFlight;

  DateTime? lastSyncedAt;
  String? lastError;

  bool get enabled => _config.isConfigured && _config.autoSyncHistory;
  WebDavSyncConfig get config => _config;
  Map<String, int> get deleted => Map.unmodifiable(_deleted);

  /// Loads the local-only config and deletion tombstones.
  Future<void> reloadConfig() async {
    _config = await WebDavSyncConfigStore(_prefs).load();
    final raw = _prefs.getString(tombstonesKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _deleted = {
            for (final entry in decoded.entries)
              if (entry.key is String && entry.value is int)
                entry.key as String: entry.value as int,
          };
        }
      } on FormatException {
        _deleted = const {};
      }
    } else {
      _deleted = const {};
    }
    _configLoaded = true;
  }

  Future<void> setConfig(WebDavSyncConfig config) async {
    await WebDavSyncConfigStore(_prefs).save(config);
    _config = config;
    _configLoaded = true;
  }

  Future<void> _persistTombstones() =>
      _prefs.setString(tombstonesKey, jsonEncode(_deleted));

  /// Called by the store whenever history is written or deleted. Deletions are
  /// remembered locally even when auto-sync is off, so enabling it later does
  /// not resurrect entries removed before.
  void onHistoryChanged({Iterable<String> removedKeys = const []}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    final updated = Map<String, int>.from(_deleted);
    for (final key in removedKeys) {
      if (key.isEmpty) continue;
      updated[key] = now;
      changed = true;
    }
    if (changed) {
      _deleted = updated;
      unawaited(_persistTombstones());
    }
    kick();
  }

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
        lastError = result.status == HistorySyncStatus.failed
            ? result.message
            : null;
      } while (_dirty && enabled);
    } finally {
      _running = false;
    }
  }

  /// Performs one two-way sync. [force] lets 「立即同步」 run even when the
  /// auto-sync switch is off, as long as a server is configured.
  Future<HistorySyncResult> syncNow({bool force = false}) async {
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

  Future<HistorySyncResult> _performSync({required bool force}) async {
    if (!_configLoaded) await reloadConfig();
    if (!_config.isConfigured) {
      return const HistorySyncResult(
        status: HistorySyncStatus.skipped,
        message: '请先配置 WebDAV 服务器',
      );
    }
    if (!enabled && !force) {
      return const HistorySyncResult(
        status: HistorySyncStatus.skipped,
        message: '自动同步未开启',
      );
    }

    final client = clientBuilder?.call(_config) ??
        WebDavSyncClient(config: _config, http: _http);
    try {
      await client.ensureFolder();
      HistorySyncPayload remote;
      Uint8List? remoteBytes;
      try {
        remoteBytes = await client.readFile(HistorySyncPayload.fileName);
        remote = HistorySyncPayload.fromJson(jsonDecode(utf8.decode(remoteBytes)));
      } on WebDavSyncException catch (e) {
        if (!e.isNotFound) rethrow;
        remote = const HistorySyncPayload();
      } on FormatException {
        // A corrupt remote snapshot must not wipe local history; overwrite it
        // with the local state instead.
        remote = const HistorySyncPayload();
      }

      final merged = mergeHistory(
        local: _store.history,
        remote: remote.entries,
        localDeleted: _deleted,
        remoteDeleted: remote.deleted,
      );
      await _store.applyHistorySync(merged.entries);
      if (!_deleted.equals(merged.deleted)) {
        _deleted = merged.deleted;
        await _persistTombstones();
      }

      final payload = HistorySyncPayload(
        entries: merged.entries,
        deleted: merged.deleted,
      );
      final content = utf8.encode(payload.canonicalJson());
      final unchanged = remoteBytes != null &&
          _canonicalOf(remoteBytes) == payload.canonicalJson();
      if (!unchanged) {
        await client.writeFile(HistorySyncPayload.fileName, content);
      }
      return HistorySyncResult(
        status: HistorySyncStatus.synced,
        entries: merged.entries.length,
      );
    } on Object catch (e) {
      final message = e is WebDavSyncException ? e.message : '同步失败：$e';
      lastError = message;
      return HistorySyncResult(status: HistorySyncStatus.failed, message: message);
    } finally {
      client.close();
    }
  }

  static String? _canonicalOf(List<int> remoteBytes) {
    try {
      return HistorySyncPayload.fromJson(
        jsonDecode(utf8.decode(remoteBytes)),
      ).canonicalJson();
    } on Object {
      return null;
    }
  }
}

extension on Map<String, int> {
  bool equals(Map<String, int> other) {
    if (length != other.length) return false;
    for (final entry in entries) {
      if (other[entry.key] != entry.value) return false;
    }
    return true;
  }
}
