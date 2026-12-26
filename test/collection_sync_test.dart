import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/collection_sync.dart';
import 'package:lai_cui_ba/services/short_drama_follow.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

FavoriteEntry favorite(String suffix, {String? folderId, int addedAt = 100}) =>
    FavoriteEntry(
      key: 'src|site|$suffix',
      sourceId: 'src',
      title: '收藏 $suffix',
      poster: '',
      siteKey: 'site',
      vodId: suffix,
      folderId: folderId,
      addedAt: addedAt,
    );

FollowEntry follow(String suffix, {int addedAt = 100}) => FollowEntry(
      key: 'trakt|show|$suffix',
      title: '追更 $suffix',
      platform: FollowPlatform.trakt,
      externalId: suffix,
      addedAt: addedAt,
    );

ShortDramaFollow shortDrama(String suffix, {int addedAt = 100}) =>
    ShortDramaFollow(
      key: 'short-drama|site|$suffix',
      title: '短剧 $suffix',
      siteKey: 'site',
      vodId: suffix,
      addedAt: addedAt,
    );

class FakeCollectionStore implements CollectionSyncStore {
  FakeCollectionStore({
    this.favorites = const [],
    this.folders = const [],
    this.follows = const [],
    this.shortDramaFollows = const [],
  });

  @override
  List<FavoriteEntry> favorites;
  @override
  List<FavoriteFolder> get favoriteFolders => folders;
  List<FavoriteFolder> folders;
  @override
  List<FollowEntry> follows;
  @override
  List<ShortDramaFollow> shortDramaFollows;

  @override
  Future<void> applyCollectionSync(CollectionSnapshot snapshot) async {
    favorites = snapshot.favorites;
    folders = snapshot.folders;
    follows = snapshot.follows;
    shortDramaFollows = snapshot.shortDramaFollows;
  }
}

void main() {
  group('合并规则', () {
    test('同 key 取较新写入，不同 key 都保留', () {
      final merged = mergeCollections(
        local: CollectionSnapshot(
          favorites: [favorite('a'), favorite('local', addedAt: 200)],
          updated: const {'favorites': {'src|site|a': 100}},
        ),
        remote: CollectionSnapshot(
          favorites: [
            favorite('a', folderId: 'f1'),
            favorite('remote', addedAt: 120),
          ],
          updated: const {'favorites': {'src|site|a': 150}},
        ),
        now: 1000,
      ).snapshot;

      expect(merged.favorites.map((e) => e.key).toList(), [
        'src|site|local',
        'src|site|remote',
        'src|site|a',
      ]);
      expect(
        merged.favorites.firstWhere((e) => e.key == 'src|site|a').folderId,
        'f1',
      );
    });

    test('删除墓碑阻止旧记录复活，重新收藏后又恢复', () {
      final merged = mergeCollections(
        local: const CollectionSnapshot(
          deleted: {
            'favorites': {'src|site|a': 200},
            'follows': {'trakt|show|a': 200},
            'shortDrama': {'short-drama|site|a': 200},
          },
        ),
        remote: CollectionSnapshot(
          favorites: [favorite('a'), favorite('b')],
          follows: [follow('a')],
          shortDramaFollows: [shortDrama('a')],
        ),
        now: 1000,
      ).snapshot;
      expect(merged.favorites.map((e) => e.key).toList(), ['src|site|b']);
      expect(merged.follows, isEmpty);
      expect(merged.shortDramaFollows, isEmpty);
      expect(merged.deleted['favorites']!['src|site|a'], 200);

      final reAdded = mergeCollections(
        local: CollectionSnapshot(
          favorites: [favorite('a', addedAt: 300)],
          updated: const {'favorites': {'src|site|a': 300}},
          deleted: const {
            'favorites': {'src|site|a': 200},
          },
        ),
        remote: const CollectionSnapshot(),
        now: 1000,
      ).snapshot;
      expect(reAdded.favorites.map((e) => e.key).toList(), ['src|site|a']);
      expect(reAdded.deleted['favorites']!.containsKey('src|site|a'), isFalse);
    });

    test('超过 90 天的墓碑会被清理', () {
      final merged = mergeCollections(
        local: const CollectionSnapshot(
          deleted: {
            'favorites': {'src|site|old': 1000},
          },
        ),
        remote: const CollectionSnapshot(),
        now: const Duration(days: 91).inMilliseconds,
      ).snapshot;
      expect(merged.deleted['favorites'], isEmpty);
    });

    test('收藏夹顺序取较新重排的一侧，并补齐另一端新增的夹子', () {
      final merged = mergeCollections(
        local: const CollectionSnapshot(
          folders: [
            FavoriteFolder(id: '1', name: '甲'),
            FavoriteFolder(id: '2', name: '乙'),
          ],
          folderOrder: ['1', '2'],
          folderOrderAt: 300,
        ),
        remote: const CollectionSnapshot(
          folders: [
            FavoriteFolder(id: '2', name: '乙'),
            FavoriteFolder(id: '1', name: '甲'),
            FavoriteFolder(id: '3', name: '丙'),
          ],
          folderOrder: ['2', '1', '3'],
          folderOrderAt: 200,
        ),
        now: 1000,
      ).snapshot;

      expect(merged.folderOrder, ['1', '2', '3']);
      expect(merged.folderOrderAt, 300);
    });

    test('同步文件不含任何平台账号 token', () {
      final payload = CollectionSyncPayload(
        snapshot: CollectionSnapshot(
          follows: [follow('a')],
        ),
      );
      final encoded = jsonEncode(payload.toJson());
      expect(encoded, isNot(contains('accessToken')));
      expect(encoded, isNot(contains('refreshToken')));
    });
  });

  group('双端同步', () {
    late FakeWebDavSync server;
    late WebDavSyncConfig config;

    setUp(() async {
      server = await FakeWebDavSync.start();
      addTearDown(server.close);
      config = WebDavSyncConfig(
        url: server.url,
        username: 'lxy',
        password: 'secret',
        folder: 'sync',
        autoSyncCollections: true,
      );
    });

    Future<SharedPreferences> freshPrefs() async {
      SharedPreferences.setMockInitialValues({});
      return SharedPreferences.getInstance();
    }

    /// Each device gets its own SharedPreferences instance and store.
    Future<CollectionSyncService> device(
      FakeCollectionStore store, {
      SharedPreferences? prefs,
    }) async {
      final service = CollectionSyncService(store, prefs ?? await freshPrefs());
      service.clientBuilder = (cfg) =>
          WebDavSyncClient(config: cfg, http: HttpClient());
      await service.setConfig(config);
      return service;
    }

    test('设备 A 上传后设备 B 合并，A 再同步看到 B 的收藏与追更', () async {
      final a = FakeCollectionStore(
        favorites: [favorite('a')],
        follows: [follow('a')],
      );
      final b = FakeCollectionStore(
        favorites: [favorite('b', addedAt: 200)],
        shortDramaFollows: [shortDrama('b')],
      );
      final syncA = await device(a);
      final syncB = await device(b);

      expect((await syncA.syncNow()).synced, isTrue);
      expect((await syncB.syncNow()).synced, isTrue);
      expect(
        b.favorites.map((e) => e.key).toList(),
        ['src|site|b', 'src|site|a'],
      );
      expect(b.follows.map((e) => e.key).toList(), ['trakt|show|a']);
      expect(b.shortDramaFollows, hasLength(1));

      expect((await syncA.syncNow()).synced, isTrue);
      expect(a.favorites.map((e) => e.key).toList(), [
        'src|site|b',
        'src|site|a',
      ]);
      expect(a.shortDramaFollows, hasLength(1));

      final remote = CollectionSyncPayload.fromJson(
        jsonDecode(utf8.decode(server.files['/dav/sync/collection-sync.json']!)),
      );
      expect(remote.snapshot.favorites, hasLength(2));
      expect(remote.snapshot.follows, hasLength(1));
      expect(remote.snapshot.shortDramaFollows, hasLength(1));
    });

    test('一台设备取消收藏后，另一台同步不会把它带回来', () async {
      final a = FakeCollectionStore(
        favorites: [favorite('a'), favorite('b')],
      );
      final b = FakeCollectionStore(
        favorites: [favorite('a'), favorite('b')],
      );
      final syncA = await device(a);
      final prefsB = await freshPrefs();
      final syncB = await device(b, prefs: prefsB);

      await syncA.syncNow();
      await syncB.syncNow();

      a.favorites = [favorite('b')];
      await syncA.syncNow();

      expect((await syncB.syncNow()).synced, isTrue);
      expect(b.favorites.map((e) => e.key).toList(), ['src|site|b']);
      // A fresh process on B still remembers the deletion.
      final reloaded = CollectionSyncService(b, prefsB);
      reloaded.clientBuilder = (cfg) =>
          WebDavSyncClient(config: cfg, http: HttpClient());
      await reloaded.reloadConfig();
      expect(reloaded.deletedState['favorites']!['src|site|a'], isNotNull);
      expect((await reloaded.syncNow()).synced, isTrue);
      expect(b.favorites.map((e) => e.key).toList(), ['src|site|b']);
    });

    test('同步内容没变时不会重复 PUT', () async {
      final store = FakeCollectionStore(favorites: [favorite('a')]);
      final sync = await device(store);
      await sync.syncNow();
      final puts = server.requests.where((r) => r.startsWith('PUT')).length;
      expect(puts, 1);
      await sync.syncNow();
      expect(server.requests.where((r) => r.startsWith('PUT')).length, 1);
    });

    test('自动开关关闭时立即同步仍可用，自动触发则跳过', () async {
      final store = FakeCollectionStore(favorites: [favorite('a')]);
      final service = await device(store);
      await service.setConfig(config.copyWith(autoSyncCollections: false));

      expect((await service.syncNow()).status, CollectionSyncStatus.skipped);
      expect((await service.syncNow(force: true)).synced, isTrue);
      expect(
        server.files.containsKey('/dav/sync/collection-sync.json'),
        isTrue,
      );
    });

    test('服务器报错不会抛异常，保留本地收藏', () async {
      final store = FakeCollectionStore(favorites: [favorite('a')]);
      final service = await device(store);
      await service.setConfig(config.copyWith(password: 'wrong'));

      final result = await service.syncNow();
      expect(result.status, CollectionSyncStatus.failed);
      expect(result.message, '账号或密码不对');
      expect(store.favorites, hasLength(1));
    });
  });

  group('AppStore 接线', () {
    test('收藏与追更变更可被同步捕获，平台 token 仍留本机', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await AppStore.load();
      const config = WebDavSyncConfig(
        url: 'https://dav.example.com/dav/',
        username: 'u',
        password: 'p',
        autoSyncCollections: true,
      );
      await store.collectionSync.setConfig(config);
      await store.historySync.setConfig(config);

      await store.toggleFavorite(favorite('a'));
      await store.addFollow(follow('a'));
      await store.addShortDramaFollow(shortDrama('a'));
      await store.saveFollowAccount(
        const FollowAccount(
          platform: FollowPlatform.trakt,
          accessToken: 'secret-token',
          refreshToken: 'secret-refresh',
        ),
      );

      final snapshot = store.collectionSync.localSnapshotForTest();
      expect(snapshot.favorites, hasLength(1));
      expect(snapshot.follows, hasLength(1));
      expect(snapshot.shortDramaFollows, hasLength(1));
      expect(snapshot.updated['favorites']!.containsKey('src|site|a'), isTrue);
      expect(jsonEncode(snapshot.toJson()), isNot(contains('secret-token')));
      expect(store.exportBundle().containsKey('webdav_sync_config'), isFalse);
      expect((await AppStore.load()).collectionSync.enabled, isTrue);
    });
  });
}
