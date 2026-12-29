import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/ratings.dart';
import 'package:lai_cui_ba/services/script_runtime.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tmdb.dart';
import 'package:lai_cui_ba/services/tmdb_cache.dart';
import 'package:lai_cui_ba/services/tvbox_source.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';
import 'package:lai_cui_ba/ui/widgets/hero_banner.dart';
import 'package:lai_cui_ba/ui/widgets/score_badge.dart';

import 'support/fake_py_host.dart';

/// 首页轮播的 TMDB 评分与简介：1.1.9 在标题下显示绿→蓝渐变「TMDB」徽章 + 分数，
/// 再显示两行剧情简介，而不是猫源的绿「豆」徽章与黑色「TMDB」标签叠加。
void main() {
  late Directory dir;
  late Future<String> Function(Uri uri) originalFetch;
  late TmdbCache originalCache;
  late Future<String> Function(Uri uri, Map<String, String> headers)
      originalRatingsFetch;
  late RatingsCache originalRatingsCache;

  setUp(() async {
    AppStore.seedSampleUserData = false;
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('lcb-hero-tmdb-');
    originalFetch = TmdbService.fetchBody;
    originalCache = TmdbService.cache;
    TmdbService.cache = TmdbCache(directoryOverride: dir);
    originalRatingsFetch = RatingsService.fetchBody;
    originalRatingsCache = RatingsService.cache;
    RatingsService.cache = RatingsCache(directoryOverride: dir);
    RatingsService.fetchBody =
        (uri, headers) async => jsonEncode({'subjects': []});
    TmdbConfig.baseUrl = TmdbConfig.defaultBase;
    TmdbConfig.apiProxy = '';
    TmdbConfig.imageProxy = '';
  });

  tearDown(() async {
    TmdbService.fetchBody = originalFetch;
    TmdbService.cache = originalCache;
    RatingsService.fetchBody = originalRatingsFetch;
    RatingsService.cache = originalRatingsCache;
    await dir.delete(recursive: true);
  });

  test('详情解析 vote_average 并经 toMetaMap / withTmdbMeta 回填', () {
    final detail = TmdbService.parseDetail(const {
      'id': 77,
      'name': '示例剧名',
      'overview': '示例简介内容',
      'vote_average': 8.4,
      'first_air_date': '2024-01-01',
    }, kind: 'tv');
    expect(detail.score, 8.4);
    final meta = detail.toMetaMap();
    expect(meta['score'], '8.4');
    // tag 属于源备注，不能被 TMDB 元数据覆盖。
    expect(meta.containsKey('tag'), isFalse);
    expect(meta['overview'], '示例简介内容');

    const source = MediaItem(
      id: 'v1',
      title: '示例剧名',
      score: 7.1,
      ratings: [MediaRating(MediaRating.sourceDouban, 7.1)],
      tag: '更新至24集',
      playLines: [PlayLine(name: '示例线路')],
    );
    final merged = source.withTmdbMeta(meta);
    expect(merged.score, 8.4);
    expect(merged.tag, '更新至24集');
    expect(merged.overview, '示例简介内容');
    expect(merged.playLines, source.playLines);
    // 豆瓣与 TMDB 各自保留一份评分，不再互相覆盖。
    expect(merged.ratings, const [
      MediaRating(MediaRating.sourceDouban, 7.1),
      MediaRating(MediaRating.sourceTmdb, 8.4),
    ]);
    // 缓存往返后两枚评分仍在。
    final roundTrip = MediaItem.fromJson(merged.toJson());
    expect(roundTrip.ratings, merged.ratings);

    // TMDB 没有评分时保留原有评分，不用 0 覆盖。
    final noVote = TmdbService.parseDetail(
      {'id': 78, 'title': '示例电影', 'vote_average': 0},
      kind: 'movie',
    );
    expect(noVote.score, isNull);
    final noVoteMerged = source.withTmdbMeta(noVote.toMetaMap());
    expect(noVoteMerged.score, 7.1);
    expect(noVoteMerged.ratings, const [
      MediaRating(MediaRating.sourceDouban, 7.1),
    ]);
  });

  testWidgets('ScoreBadge 按来源渲染 TMDB 渐变、Trakt 圆圈勾与豆瓣绿标',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              ScoreBadge(score: 8.4, label: 'TMDB'),
              SizedBox(width: 16),
              ScoreBadge(score: 8.2, label: 'Trakt'),
              SizedBox(width: 16),
              ScoreBadge(score: 8.0),
            ],
          ),
        ),
      ),
    );
    expect(find.text('TMDB'), findsOneWidget);
    expect(find.text('豆'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('8.4'), findsOneWidget);
    expect(find.text('8.2'), findsOneWidget);
    expect(find.text('8.0'), findsOneWidget);
    final tmdbBadge = tester.widget<Container>(
      find.ancestor(
        of: find.text('TMDB'),
        matching: find.byType(Container),
      ),
    );
    expect(tmdbBadge.padding, const EdgeInsets.symmetric(horizontal: 2));
    expect(tmdbBadge.constraints?.maxHeight, 13);
    final tmdbDeco = tmdbBadge.decoration as BoxDecoration;
    expect(tmdbDeco.color, isNull);
    expect(tmdbDeco.gradient, isA<LinearGradient>());
    expect(
      (tmdbDeco.gradient as LinearGradient).colors,
      [const Color(0xFF01D277), const Color(0xFF01B5E1)],
    );
    expect(
      tester.widget<Text>(find.text('TMDB')).style?.color,
      const Color(0xFF0D253F),
    );
    final traktBadge = tester.widget<Container>(
      find.ancestor(
        of: find.byIcon(Icons.check),
        matching: find.byType(Container),
      ),
    );
    expect(traktBadge.constraints?.maxWidth, 16);
    expect((traktBadge.decoration as BoxDecoration).shape, BoxShape.circle);
    expect(
      ((traktBadge.decoration as BoxDecoration).gradient as LinearGradient).colors,
      [const Color(0xFFDC2947), const Color(0xFFB23898)],
    );
  });

  testWidgets('RatingRow 按原版顺序并排渲染 TMDB、Trakt 与豆瓣各自的徽章与分数',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RatingRow(
            ratings: [
              MediaRating(MediaRating.sourceDouban, 6.3),
              MediaRating(MediaRating.sourceTmdb, 8.0),
              MediaRating(MediaRating.sourceTrakt, 8.2),
            ],
          ),
        ),
      ),
    );
    expect(find.text('豆'), findsOneWidget);
    expect(find.text('6.3'), findsOneWidget);
    expect(find.text('TMDB'), findsOneWidget);
    expect(find.text('8.0'), findsOneWidget);
    expect(find.text('8.2'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    final tmdbLeft = tester.getRect(find.text('TMDB')).left;
    final traktLeft = tester.getRect(find.byIcon(Icons.check)).left;
    final doubanLeft = tester.getRect(find.text('豆')).left;
    expect(tmdbLeft, lessThan(traktLeft));
    expect(traktLeft, lessThan(doubanLeft));
  });

  testWidgets('RatingRow 渲染 MDBList 四枚徽章与 100 分制整数分数', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RatingRow(
            ratings: [
              MediaRating(MediaRating.sourceDouban, 6.3),
              MediaRating(MediaRating.sourceTmdb, 8.4),
              MediaRating(MediaRating.sourceTrakt, 9.2),
              MediaRating(MediaRating.sourceImdb, 9.3),
              MediaRating(MediaRating.sourceTomatoes, 96),
              MediaRating(MediaRating.sourcePopcorn, 89),
              MediaRating(MediaRating.sourceMetacritic, 82),
            ],
          ),
        ),
      ),
    );
    for (final label in ['豆', 'TMDB', 'IMDb', '番茄', '爆米花', 'MC']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final value in ['6.3', '8.4', '9.2', '9.3', '96', '89', '82']) {
      expect(find.text(value), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('HeroBanner 显示 TMDB 徽章与两行简介，不叠黑色 TMDB 标签',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HeroBanner(
            items: [
              MediaItem(
                id: 'tmdb-77',
                title: '示例剧名',
                score: 8.4,
                tag: 'TMDB',
                overview: '这是一段用于验证轮播简介显示的示例剧情简介。',
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('TMDB'), findsOneWidget);
    expect(find.text('8.4'), findsOneWidget);
    expect(find.text('豆'), findsNothing);
    expect(find.textContaining('示例剧情简介'), findsOneWidget);
  });

  testWidgets('TMDB 评分排与猫源备注同时保留，不用 TMDB 覆盖画质/集数', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HeroBanner(
            items: [
              MediaItem(
                id: 'v1',
                title: '示例剧名',
                score: 8.4,
                tag: 'TC中字',
                ratings: [
                  MediaRating(MediaRating.sourceDouban, 6.3),
                  MediaRating(MediaRating.sourceTmdb, 8.4),
                ],
                overview: '这是一段用于验证轮播简介显示的示例剧情简介。',
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('TMDB'), findsOneWidget);
    expect(find.text('8.4'), findsOneWidget);
    expect(find.text('TC中字'), findsOneWidget);
    expect(find.text('豆'), findsOneWidget);
    expect(find.text('6.3'), findsOneWidget);
  });

  testWidgets('首页轮播异步补齐 TMDB 评分与简介', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    TmdbService.fetchBody = (uri) async {
      if (uri.path.endsWith('/search/tv')) {
        return jsonEncode({
          'results': [
            {'id': 77, 'name': '示例剧名', 'first_air_date': '2024-01-01'},
          ],
        });
      }
      if (uri.path.endsWith('/search/movie')) {
        return jsonEncode({'results': []});
      }
      if (uri.path.endsWith('/tv/77')) {
        return jsonEncode({
          'id': 77,
          'name': '示例剧名',
          'overview': '示例剧情简介',
          'vote_average': 8.4,
          'first_air_date': '2024-01-01',
        });
      }
      return '{}';
    };
    // 猫源没有评分备注，由 RatingsService 按片名补查豆瓣分与 MDBList 四源。
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.startsWith('/tmdb/')) {
        expect(uri.path, '/tmdb/show/77');
        expect(uri.queryParameters['apikey'], 'mdb-key');
        return jsonEncode({
          'ratings': [
            {'source': 'IMDb', 'value': 8.1},
            {'source': 'Tomatoes', 'value': 91},
            {'source': 'Popcornmeter', 'value': 88},
            {'source': 'Metacritic', 'value': 79},
          ],
        });
      }
      return jsonEncode({
        'subjects': [
          {
            'id': '12345',
            'title': '示例剧名',
            'year': 2024,
            'rating': {'value': 6.3},
          },
        ],
      });
    };

    final host = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't1', 'type_name': '热门'},
              ],
            }),
        'category': (_) => jsonEncode({
              'list': [
                {
                  'vod_id': 'v1',
                  'vod_name': '示例剧名',
                  'vod_year': 2024,
                  'vod_remarks': 'TC中字',
                  'vod_pic': 'https://img.example.com/p.jpg',
                },
              ],
            }),
      },
    );
    final store = await AppStore.load();
    final id = await store.addSource(
      const SourceInfo(
        id: 'py-1',
        type: 'py',
        name: '示例源',
        url: 'http://example.com/main.py',
      ),
    );
    store.scripts = _FakeSources(
      TvBoxSource(host: host, key: 'py-1', path: 'main.py'),
    );
    await store.selectSource(id);
    await store.updateSettings(
      store.settings.copyWith(
        tmdbApiKey: 'demo-key',
        homeBannerEnabled: true,
        extra: <String, dynamic>{
          ...store.settings.extra,
          'mdblistApiKey': 'mdb-key',
        },
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.text('TMDB'), findsOneWidget);
    expect(find.text('8.4'), findsOneWidget);
    // 猫源豆瓣评分不被 TMDB 覆盖，两枚徽章同排显示各自分数。
    expect(find.text('豆'), findsOneWidget);
    expect(find.text('6.3'), findsOneWidget);
    // MDBList 四枚按 TMDB ID 补齐，100 分制以整数显示。
    expect(find.text('IMDb'), findsOneWidget);
    expect(find.text('8.1'), findsOneWidget);
    expect(find.text('番茄'), findsOneWidget);
    expect(find.text('91'), findsOneWidget);
    expect(find.text('爆米花'), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('MC'), findsOneWidget);
    expect(find.text('79'), findsOneWidget);
    expect(find.text('示例剧情简介'), findsOneWidget);
    // 自动刮削后源备注仍原样保留。
    expect(find.text('TC中字'), findsWidgets);
  });

  testWidgets('切源后同 vod_id 不沿用旧源的轮播补齐数据', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    TmdbService.fetchBody = (uri) async {
      if (uri.path.endsWith('/search/tv') ||
          uri.path.endsWith('/search/movie')) {
        final query = uri.queryParameters['query'] ?? '';
        return jsonEncode({
          'results': [
            {
              'id': query == '乙剧' ? 88 : 77,
              'name': query,
              'first_air_date': '2024-01-01',
            },
          ],
        });
      }
      if (uri.path.endsWith('/tv/77')) {
        return jsonEncode({
          'id': 77,
          'name': '甲剧',
          'overview': '甲剧专属简介',
          'vote_average': 8.4,
          'first_air_date': '2024-01-01',
        });
      }
      if (uri.path.endsWith('/tv/88')) {
        return jsonEncode({
          'id': 88,
          'name': '乙剧',
          'overview': '乙剧专属简介',
          'vote_average': 7.2,
          'first_air_date': '2024-01-01',
        });
      }
      return '{}';
    };
    RatingsService.fetchBody = (uri, headers) async =>
        jsonEncode({'subjects': []});

    final hostA = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't1', 'type_name': '热门'},
              ],
            }),
        'category': (_) => jsonEncode({
              'list': [
                {
                  'vod_id': 'v1',
                  'vod_name': '甲剧',
                  'vod_year': 2024,
                  'vod_remarks': '更新至12集',
                },
              ],
            }),
      },
    );
    final hostB = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't1', 'type_name': '热门'},
              ],
            }),
        'category': (_) => jsonEncode({
              'list': [
                {
                  'vod_id': 'v1',
                  'vod_name': '乙剧',
                  'vod_year': 2024,
                  'vod_remarks': '全20集',
                },
              ],
            }),
      },
    );
    final store = await AppStore.load();
    final idA = await store.addSource(
      const SourceInfo(
        id: 'py-a',
        type: 'py',
        name: '甲源',
        url: 'http://example.com/a.py',
      ),
    );
    final idB = await store.addSource(
      const SourceInfo(
        id: 'py-b',
        type: 'py',
        name: '乙源',
        url: 'http://example.com/b.py',
      ),
    );
    store.scripts = _FakeSourcesPair({
      'http://example.com/a.py':
          TvBoxSource(host: hostA, key: 'py-a', path: 'a.py'),
      'http://example.com/b.py':
          TvBoxSource(host: hostB, key: 'py-b', path: 'b.py'),
    });
    await store.selectSource(idA);
    await store.updateSettings(
      store.settings.copyWith(tmdbApiKey: 'demo-key', homeBannerEnabled: true),
    );

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('甲剧专属简介'), findsWidgets);
    expect(find.text('8.4'), findsWidgets);

    await store.selectSource(idB);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('乙剧专属简介'), findsWidgets);
    expect(find.text('7.2'), findsWidgets);
    expect(find.text('甲剧专属简介'), findsNothing);
    expect(find.text('8.4'), findsNothing);
  });

  testWidgets('切源时旧源在途补齐不会写进新源缓存', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final gate = Completer<String>();
    final queries = <String>[];
    TmdbService.fetchBody = (uri) async {
      if (uri.path.endsWith('/search/tv') ||
          uri.path.endsWith('/search/movie')) {
        final query = uri.queryParameters['query'] ?? '';
        queries.add(query);
        if (query == '甲剧') return gate.future;
        return jsonEncode({
          'results': [
            {
              'id': 88,
              'name': query,
              'first_air_date': '2024-01-01',
            },
          ],
        });
      }
      if (uri.path.endsWith('/tv/77')) {
        return jsonEncode({
          'id': 77,
          'name': '甲剧',
          'overview': '甲剧专属简介',
          'vote_average': 8.4,
          'first_air_date': '2024-01-01',
        });
      }
      if (uri.path.endsWith('/tv/88')) {
        return jsonEncode({
          'id': 88,
          'name': '乙剧',
          'overview': '乙剧专属简介',
          'vote_average': 7.2,
          'first_air_date': '2024-01-01',
        });
      }
      return '{}';
    };
    RatingsService.fetchBody = (uri, headers) async =>
        jsonEncode({'subjects': []});

    final hostA = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't1', 'type_name': '热门'},
              ],
            }),
        'category': (_) => jsonEncode({
              'list': [
                {
                  'vod_id': 'v1',
                  'vod_name': '甲剧',
                  'vod_year': 2024,
                  'vod_remarks': '更新至12集',
                },
              ],
            }),
      },
    );
    final hostB = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't1', 'type_name': '热门'},
              ],
            }),
        'category': (_) => jsonEncode({
              'list': [
                {
                  'vod_id': 'v1',
                  'vod_name': '乙剧',
                  'vod_year': 2024,
                  'vod_remarks': '更新至12集',
                },
              ],
            }),
      },
    );
    final store = await AppStore.load();
    final idA = await store.addSource(
      const SourceInfo(
        id: 'py-a',
        type: 'py',
        name: '甲源',
        url: 'http://example.com/a.py',
      ),
    );
    final idB = await store.addSource(
      const SourceInfo(
        id: 'py-b',
        type: 'py',
        name: '乙源',
        url: 'http://example.com/b.py',
      ),
    );
    store.scripts = _FakeSourcesPair({
      'http://example.com/a.py':
          TvBoxSource(host: hostA, key: 'py-a', path: 'a.py'),
      'http://example.com/b.py':
          TvBoxSource(host: hostB, key: 'py-b', path: 'b.py'),
    });
    await store.selectSource(idA);
    await store.updateSettings(
      store.settings.copyWith(tmdbApiKey: 'demo-key', homeBannerEnabled: true),
    );

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    for (var i = 0; i < 6 && !queries.contains('甲剧'); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(queries, contains('甲剧'), reason: '甲源首页应已发起轮播补齐');
    expect(find.text('甲剧'), findsWidgets);

    // 切源到乙源；等 _syncFeed 改完 _askedId（post-frame），但别让下一帧先
    // 更新 _heroTmdbSig，此时正是旧回调可能带着新源身份写入的窗口。
    await store.selectSource(idB);
    await tester.pump();
    gate.complete(
      jsonEncode({
        'results': [
          {'id': 77, 'name': '甲剧', 'first_air_date': '2024-01-01'},
        ],
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.text('甲剧专属简介'), findsNothing);
    expect(find.text('乙剧专属简介'), findsWidgets);
    expect(find.text('7.2'), findsWidgets);
  });
}

class _FakeSourcesPair implements ScriptSources {
  _FakeSourcesPair(this.sources);

  /// Keyed by source URL, since [AppStore.addSource] may assign its own id.
  final Map<String, TvBoxSource> sources;

  @override
  Future<TvBoxSource?> sourceFor({
    required SourceInfo source,
    required SiteInfo site,
  }) async =>
      sources[source.url];

  @override
  Future<List<SiteInfo>?> expandSites(SourceInfo source) async => null;

  @override
  String? get lastError => null;

  @override
  Future<void> dispose() async {}
}

class _FakeSources implements ScriptSources {
  _FakeSources(this.source);

  final TvBoxSource source;

  @override
  Future<TvBoxSource?> sourceFor({
    required SourceInfo source,
    required SiteInfo site,
  }) async =>
      this.source;

  @override
  Future<List<SiteInfo>?> expandSites(SourceInfo source) async => null;

  @override
  String? get lastError => null;

  @override
  Future<void> dispose() async {}
}
