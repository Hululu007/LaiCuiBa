import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/services/image_disk_cache.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tmdb.dart';
import 'package:lai_cui_ba/services/tmdb_cache.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';
import 'package:lai_cui_ba/ui/widgets/media_card.dart';

/// 原版同款「首页 TMDB 数据」：默认显示 TMDB 推荐，点击后搜索播放资源。
void main() {
  late Directory cacheDir;
  late Future<String> Function(Uri) originalFetch;
  late TmdbCache originalCache;

  setUp(() async {
    AppStore.seedSampleUserData = false;
    AppStore.seedSampleSource = false;
    SharedPreferences.setMockInitialValues({});
    cacheDir = await Directory.systemTemp.createTemp('lcb-home-tmdb-');
    originalFetch = TmdbService.fetchBody;
    originalCache = TmdbService.cache;
    TmdbService.cache = TmdbCache(directoryOverride: cacheDir);
    ImageDiskCache.testFetcher = (_, _) async => null;
    ImageDiskCache.testDataRoot = null;
    ImageDiskCache.testTempRoot = null;
    ImageDiskCache.resetForTesting();
  });

  tearDown(() async {
    TmdbService.fetchBody = originalFetch;
    TmdbService.cache = originalCache;
    ImageDiskCache.testFetcher = null;
    ImageDiskCache.resetForTesting();
    await cacheDir.delete(recursive: true);
  });

  Future<AppStore> storeWith({
    required bool tmdbHome,
    String apiKey = '',
  }) async {
    final store = await AppStore.load();
    await store.updateSettings(
      store.settings.copyWith(
        tmdbApiKey: apiKey,
        extra: {...store.settings.extra, 'tmdbHomeData': tmdbHome},
      ),
    );
    return store;
  }

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('开启首页 TMDB 数据但没配置 Key 时提示去设置，不发请求', (tester) async {
    var fetched = false;
    TmdbService.fetchBody = (_) async {
      fetched = true;
      return '{}';
    };
    final store = await storeWith(tmdbHome: true);
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(store: store, child: const HomePage()),
      ),
    );
    await tester.pump();

    expect(find.text('还没有配置 TMDB'), findsOneWidget);
    expect(fetched, isFalse);
  });

  testWidgets('显示 TMDB 热门电影与剧集，点条目改为搜索片名', (tester) async {
    TmdbService.fetchBody = (uri) async {
      if (uri.path.endsWith('/trending/movie/week')) {
        return jsonEncode({
          'results': [
            {
              'id': 101,
              'title': '示例电影',
              'poster_path': '/m.jpg',
              'release_date': '2024-01-01',
            },
          ],
        });
      }
      if (uri.path.endsWith('/trending/tv/week')) {
        return jsonEncode({
          'results': [
            {
              'id': 202,
              'name': '示例剧集',
              'poster_path': '/t.jpg',
              'first_air_date': '2024-02-01',
            },
          ],
        });
      }
      throw StateError('unexpected ${uri.path}');
    };
    final searched = <String>[];
    final store = await storeWith(tmdbHome: true, apiKey: 'demo-key');
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: store,
          child: HomePage(onSearchTitle: searched.add),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('TMDB 热门电影'), findsOneWidget);
    expect(find.text('TMDB 热门剧集'), findsOneWidget);
    expect(find.byType(PosterCard), findsNWidgets(2));

    await tester.tap(find.byType(PosterCard).first);
    await tester.pump();
    expect(searched, hasLength(1));
    expect(searched.single, anyOf('示例电影', '示例剧集'));

    await disposeTree(tester);
  });

  testWidgets('TMDB 推荐加载失败时给出可重试提示', (tester) async {
    TmdbService.fetchBody = (uri) async =>
        throw const FormatException('TMDB API Key 无效');
    final store = await storeWith(tmdbHome: true, apiKey: 'bad-key');
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(store: store, child: const HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('TMDB 推荐加载失败'), findsOneWidget);
    expect(find.text('TMDB 推荐加载失败，请检查 Key、接口或网络'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('关闭首页 TMDB 数据时不进入 TMDB 推荐视图', (tester) async {
    final store = await storeWith(tmdbHome: false, apiKey: 'demo-key');
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(store: store, child: const HomePage()),
      ),
    );
    await tester.pump();

    expect(find.text('TMDB 热门电影'), findsNothing);
    expect(find.text('还没有配置 TMDB'), findsNothing);
  });
}
