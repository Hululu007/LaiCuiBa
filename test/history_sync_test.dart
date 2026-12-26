import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/history_sync.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

HistoryEntry entry(String suffix, int updatedAt, {int positionMs = 1000}) =>
    HistoryEntry(
      key: 'src|site|$suffix',
      sourceId: 'src',
      siteKey: 'site',
      vodId: suffix,
      title: '片名 $suffix',
      poster: '',
      episode: '第1集',
      episodeIndex: 0,
      positionMs: positionMs,
      durationMs: 3600000,
      updatedAt: updatedAt,
    );

class FakeHistoryStore implements HistorySyncStore {
  FakeHistoryStore(this.history);

  @override
  List<HistoryEntry> history;

  @override
  Future<void> applyHistorySync(List<HistoryEntry> entries) async {
    history = List.unmodifiable(entries);
  }
}

void main() {
  group('合并规则', () {
    test('同 key 取较新进度，不同 key 都保留', () {
      final merged = mergeHistory(
        local: [entry('a', 100, positionMs: 1000), entry('local', 200)],
        remote: [entry('a', 150, positionMs: 9000), entry('remote', 120)],
        localDeleted: const {},
        remoteDeleted: const {},
        now: 1000,
      );
      expect(merged.entries.map((e) => e.key).toList(), [
        'src|site|local',
        'src|site|a',
        'src|site|remote',
      ]);
      expect(merged.entries.firstWhere((e) => e.key == 'src|site|a').positionMs, 9000);
    });

    test('删除墓碑阻止旧记录复活，重新观看后又恢复', () {
      final merged = mergeHistory(
        local: [],
        remote: [entry('a', 50), entry('b', 60)],
        localDeleted: const {'src|site|a': 100},
        remoteDeleted: const {},
        now: 1000,
      );
      expect(merged.entries.map((e) => e.key).toList(), ['src|site|b']);
      expect(merged.deleted['src|site|a'], 100);

      final reWatched = mergeHistory(
        local: [entry('a', 200)],
        remote: [entry('b', 60)],
        localDeleted: const {'src|site|a': 100},
        remoteDeleted: const {},
        now: 1000,
      );
      expect(reWatched.entries.map((e) => e.key).toList(), [
        'src|site|a',
        'src|site|b',
      ]);
      expect(reWatched.deleted.containsKey('src|site|a'), isFalse);
    });

    test('超过 90 天的墓碑会被清理', () {
      final merged = mergeHistory(
        local: const [],
        remote: const [],
        localDeleted: const {'src|site|old': 1000},
        remoteDeleted: const {},
        now: const Duration(days: 91).inMilliseconds,
      );
      expect(merged.deleted, isEmpty);
    });
  });

  group('双端同步', () {
    late FakeWebDavSync server;
    late SharedPreferences prefs;
    late WebDavSyncConfig config;

    setUp(() async {
      server = await FakeWebDavSync.start();
      addTearDown(server.close);
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      config = WebDavSyncConfig(
        url: server.url,
        username: 'lxy',
        password: 'secret',
        folder: 'sync',
        autoSyncHistory: true,
      );
    });

    HistorySyncService device(FakeHistoryStore store) {
      final service = HistorySyncService(store, prefs);
      service.clientBuilder = (cfg) =>
          WebDavSyncClient(config: cfg, http: HttpClient());
      return service;
    }

    test('设备 A 上传后设备 B 合并，进度取较新，A 再同步看到 B 的进度', () async {
      final a = FakeHistoryStore([entry('a', 100, positionMs: 1000)]);
      final b = FakeHistoryStore([entry('b', 200, positionMs: 5000)]);
      final syncA = device(a);
      final syncB = device(b);

      for (final service in [syncA, syncB]) {
        await service.setConfig(config);
      }

      expect((await syncA.syncNow()).synced, isTrue);
      expect((await syncB.syncNow()).synced, isTrue);
      expect(
        b.history.map((e) => e.key).toList(),
        ['src|site|b', 'src|site|a'],
      );
      expect((await syncA.syncNow()).synced, isTrue);
      expect(a.history.map((e) => e.key).toList(), ['src|site|b', 'src|site|a']);

      final remote = HistorySyncPayload.fromJson(
        jsonDecode(utf8.decode(server.files['/dav/sync/history-sync.json']!)),
      );
      expect(remote.entries, hasLength(2));
    });

    test('在一台设备删除记录后，另一台同步不会把它带回来', () async {
      final a = FakeHistoryStore([entry('a', 100), entry('b', 110)]);
      final b = FakeHistoryStore([entry('a', 100), entry('b', 110)]);
      final syncA = device(a);
      final syncB = device(b);
      await syncA.setConfig(config);
      await syncB.setConfig(config);

      await syncA.syncNow();
      await syncB.syncNow();

      a.history = [entry('b', 110)];
      syncA.onHistoryChanged(removedKeys: ['src|site|a']);
      await syncA.syncNow();

      expect((await syncB.syncNow()).synced, isTrue);
      expect(b.history.map((e) => e.key).toList(), ['src|site|b']);
      expect(syncB.deleted.containsKey('src|site|a'), isTrue);
      // A fresh process on B still remembers the deletion.
      final reloaded = device(FakeHistoryStore(b.history));
      await reloaded.reloadConfig();
      expect(reloaded.deleted.containsKey('src|site|a'), isTrue);
      expect((await reloaded.syncNow()).entries, 1);
      expect(b.history.map((e) => e.key).toList(), ['src|site|b']);
    });

    test('自动开关关闭时立即同步仍可用，自动触发则跳过', () async {
      final store = FakeHistoryStore([entry('a', 100)]);
      final sync = device(store);
      await sync.setConfig(config.copyWith(autoSyncHistory: false));

      expect((await sync.syncNow()).status, HistorySyncStatus.skipped);
      expect((await sync.syncNow(force: true)).synced, isTrue);
      expect(server.files.containsKey('/dav/sync/history-sync.json'), isTrue);
    });

    test('服务器报错不会抛异常，保留本地历史', () async {
      final store = FakeHistoryStore([entry('a', 100)]);
      final sync = device(store);
      await sync.setConfig(config.copyWith(password: 'wrong'));

      final result = await sync.syncNow();
      expect(result.status, HistorySyncStatus.failed);
      expect(result.message, '账号或密码不对');
      expect(store.history, hasLength(1));
    });
  });

  group('AppStore 接线', () {
    test('删除观看历史写入墓碑，且配置独立存储', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await AppStore.load();
      await store.putHistory(entry('x', 100));
      expect(store.history, hasLength(1));

      await store.removeHistory('src|site|x');
      expect(store.historySync.deleted.containsKey('src|site|x'), isTrue);

      await store.historySync.setConfig(
        const WebDavSyncConfig(url: 'https://dav.example', username: 'u', password: 'p'),
      );
      expect(store.exportBundle().containsKey('webdav_sync_config'), isFalse);
      expect((await AppStore.load()).historySync.enabled, isFalse);
      expect((await AppStore.load()).webdavConfig.load(), completes);
    });
  });
}
