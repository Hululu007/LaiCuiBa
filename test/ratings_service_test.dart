import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/ratings.dart';

void main() {
  late Directory dir;
  late Future<String> Function(Uri uri, Map<String, String> headers)
      originalFetch;
  late RatingsCache originalCache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lcb-ratings-');
    originalFetch = RatingsService.fetchBody;
    originalCache = RatingsService.cache;
    RatingsService.cache = RatingsCache(directoryOverride: dir);
  });

  tearDown(() async {
    RatingsService.fetchBody = originalFetch;
    RatingsService.cache = originalCache;
    await dir.delete(recursive: true);
  });

  /// 旧用例聚焦 /search 回退链路：让联想接口返回空列表，直接走搜索。
  Future<String> noSuggest(Uri uri, Map<String, String> headers) async {
    if (uri.path == '/j/subject_suggest') return '[]';
    if (uri.path == '/movie/subject_search' || uri.path == '/search/') {
      return '';
    }
    return '{"subjects":[]}';
  }

  test('豆瓣联想 + 单条目详情命中真实「云初令 6.3」评分并缓存', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add(uri.path);
      expect(headers['Referer'], 'https://m.douban.com/');
      expect(headers['User-Agent'], contains('Mozilla/5.0'));
      if (uri.path == '/j/subject_suggest') {
        expect(uri.queryParameters['q'], '云初令');
        return jsonEncode([
          {'title': '云初令', 'year': 2026, 'type': 'movie', 'id': '37069655'},
        ]);
      }
      expect(uri.path, '/rexxar/api/v2/movie/37069655');
      return jsonEncode({
        'title': '云初令',
        'year': 2026,
        'rating': {'count': 89279, 'max': 10, 'value': 6.3},
      });
    };

    final rated = await RatingsService.instance.lookup('云初令', year: 2026);
    expect(rated, const [MediaRating(MediaRating.sourceDouban, 6.3)]);
    expect(paths, ['/j/subject_suggest', '/rexxar/api/v2/movie/37069655']);
    expect(File(RatingsService.cache.pathOf('云初令', 2026)).existsSync(), isTrue);

    // 7 天内直接读缓存，不重复请求。
    final again = await RatingsService.instance.lookup('云初令', year: 2026);
    expect(again, rated);
    expect(paths.length, 2);
  });

  test('联想无结果时回退搜索，兼容 subjects 与 contents.items 结构', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add(uri.path);
      if (uri.path == '/j/subject_suggest') return '[]';
      if (uri.path == '/movie/subject_search' || uri.path == '/search/') {
        return '';
      }
      if (paths.length == 2) {
        return jsonEncode({
          'contents': {
            'items': [
              {
                'layout': 'subject',
                'target': {
                  'id': '123456',
                  'title': '示例剧名',
                  'year': 2024,
                  'rating': {'value': 6.3},
                },
              },
            ],
          },
        });
      }
      return jsonEncode({
        'subjects': [
          {'id': '37069655', 'title': '云初令', 'year': 2026, 'rating': {'value': 6.3}},
          {'id': '37069656', 'title': '云初令·番外', 'year': 2020, 'rating': {'value': 0}},
        ],
      });
    };

    expect(
      await RatingsService.instance.lookup('示例剧名', year: 2024),
      const [MediaRating(MediaRating.sourceDouban, 6.3)],
    );
    final rated = await RatingsService.instance.lookup('云初令', year: 2026);
    expect(rated, const [MediaRating(MediaRating.sourceDouban, 6.3)]);
  });

  test('未配置 Trakt Client ID 时不请求 Trakt', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add(uri.path);
      return noSuggest(uri, headers);
    };

    final rated = await RatingsService.instance.lookup(
      '未开分新剧',
      year: 2026,
      traktClientId: '',
    );
    expect(rated, isEmpty);
    expect(paths, [
      '/j/subject_suggest',
      '/rexxar/api/v2/search',
      '/movie/subject_search',
      '/search/',
    ]);
  });

  test('配置 Client ID 后按 TMDB ID 定位 Trakt 并读 ratings 端点', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add('${uri.path}?${uri.query}');
      if (uri.path == '/j/subject_suggest' ||
          uri.path == '/rexxar/api/v2/search') {
        return noSuggest(uri, headers);
      }
      expect(headers['trakt-api-key'], 'my-client-id');
      expect(headers['trakt-api-version'], '2');
      if (uri.path == '/search/tmdb/278') {
        return jsonEncode([
          {
            'type': 'movie',
            'movie': {'title': 'Demo', 'year': 2024, 'ids': {'trakt': 123}},
          },
        ]);
      }
      expect(uri.path, '/movies/123/ratings');
      return jsonEncode({'rating': 8.2, 'votes': 100});
    };

    final rated = await RatingsService.instance.lookup(
      'Demo',
      year: 2024,
      traktClientId: 'my-client-id',
      tmdbId: 278,
      tmdbKind: 'movie',
    );
    expect(rated, [const MediaRating(MediaRating.sourceTrakt, 8.2)]);
    expect(paths.any((p) => p.startsWith('/search/tmdb/278?type=movie')), isTrue);
    expect(paths.contains('/movies/123/ratings?'), isTrue);
  });

  test('中文片名用 TMDB 原名检索 Trakt 英文条目并取公开评分', () async {
    final queries = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path == '/j/subject_suggest' ||
          uri.path == '/rexxar/api/v2/search') {
        return noSuggest(uri, headers);
      }
      if (uri.path == '/search') {
        queries.add(uri.queryParameters['query'] ?? '');
        return jsonEncode([
          {
            'type': 'movie',
            'movie': {
              'title': 'The Shawshank Redemption',
              'year': 1994,
              'ids': {'trakt': 456},
            },
          },
        ]);
      }
      expect(uri.path, '/movies/456/ratings');
      return jsonEncode({'rating': 9.163644790649414, 'votes': 1000});
    };

    final rated = await RatingsService.instance.lookup(
      '肖申克的救赎',
      year: 1994,
      originalTitle: 'The Shawshank Redemption',
      traktClientId: 'my-client-id',
    );
    expect(queries, ['The Shawshank Redemption']);
    expect(rated, [const MediaRating(MediaRating.sourceTrakt, 9.163644790649414)]);
  });

  test('云初令按 TMDB ID 补齐豆瓣 6.3 与 Trakt 8.16216 两枚评分', () async {
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path == '/j/subject_suggest') {
        return jsonEncode([
          {'title': '云初令', 'year': 2026, 'type': 'movie', 'id': '37069655'},
        ]);
      }
      if (uri.path == '/rexxar/api/v2/movie/37069655') {
        return jsonEncode({
          'title': '云初令',
          'year': 2026,
          'rating': {'value': 6.3},
        });
      }
      if (uri.path == '/search/tmdb/310818') {
        return jsonEncode([
          {
            'type': 'show',
            'show': {'title': "Yunchu's Vengeance", 'year': 2026, 'ids': {'trakt': 313957}},
          },
        ]);
      }
      expect(uri.path, '/shows/313957/ratings');
      return jsonEncode({'rating': 8.16216, 'votes': 37});
    };

    final rated = await RatingsService.instance.lookup(
      '云初令',
      year: 2026,
      traktClientId: 'my-client-id',
      tmdbId: 310818,
      tmdbKind: 'tv',
    );
    expect(rated, const [
      MediaRating(MediaRating.sourceDouban, 6.3),
      MediaRating(MediaRating.sourceTrakt, 8.16216),
    ]);
  });

  test('旧 0 分缓存不阻塞重试，查询失败也不把 0 落盘', () async {
    final cache = RatingsService.cache;
    File(cache.pathOf('示例新剧', 2026)).writeAsStringSync(jsonEncode({
      't': DateTime.now().millisecondsSinceEpoch,
      'd': {'douban': 0.0, 'trakt': 0.0},
    }));
    var calls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path == '/j/subject_suggest') return '[]';
      if (uri.path == '/movie/subject_search' || uri.path == '/search/') {
        return '';
      }
      calls++;
      if (uri.path == '/rexxar/api/v2/search') {
        return jsonEncode({
          'subjects': [
            {'id': '123456', 'title': '示例新剧', 'year': 2026, 'rating': {'value': 6.3}},
          ],
        });
      }
      if (uri.path == '/search') {
        return jsonEncode([
          {
            'type': 'show',
            'show': {
              'title': 'Example Show',
              'year': 2026,
              'ids': {'trakt': 789},
            },
          },
        ]);
      }
      expect(uri.path, '/shows/789/ratings');
      return jsonEncode({'rating': 8.1, 'votes': 10});
    };

    final rated = await RatingsService.instance.lookup(
      '示例新剧',
      year: 2026,
      originalTitle: 'Example Show',
      traktClientId: 'my-client-id',
    );
    expect(calls, 3);
    expect(rated, const [
      MediaRating(MediaRating.sourceDouban, 6.3),
      MediaRating(MediaRating.sourceTrakt, 8.1),
    ]);
    expect(
      jsonDecode(File(cache.pathOf('示例新剧', 2026)).readAsStringSync())['d'],
      {'douban': 6.3, 'trakt': 8.1},
    );
  });

  test('缓存过期后重新查询，不沿用旧分数', () async {
    final cache = RatingsService.cache;
    File(cache.pathOf('云初令', 2026)).writeAsStringSync(jsonEncode({
      't': DateTime.now()
              .subtract(const Duration(days: 8))
              .millisecondsSinceEpoch,
      'd': {'douban': 9.9},
    }));
    var calls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path == '/j/subject_suggest') return '[]';
      if (uri.path == '/movie/subject_search' || uri.path == '/search/') {
        return '';
      }
      calls++;
      return jsonEncode({
        'subjects': [
          {'id': '37069655', 'title': '云初令', 'year': 2026, 'rating': {'value': 6.3}},
        ],
      });
    };

    final rated = await RatingsService.instance.lookup('云初令', year: 2026);
    expect(rated, const [MediaRating(MediaRating.sourceDouban, 6.3)]);
    expect(calls, 1);
  });

  test('MDBList Key 与 TMDB ID 具备时补齐四源评分，100 分制不被截断', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add('${uri.path}?${uri.query}');
      if (uri.path == '/j/subject_suggest' ||
          uri.path == '/rexxar/api/v2/search') {
        return noSuggest(uri, headers);
      }
      expect(uri.path, '/tmdb/movie/278');
      expect(uri.queryParameters['apikey'], 'mdb-key');
      return jsonEncode({
        'ratings': [
          {'source': 'IMDb', 'value': 9.3},
          {'source': 'Tomatoes', 'value': 96},
          {'source': 'Popcornmeter', 'value': 89},
          {'source': 'Metacritic', 'value': 82},
          {'source': 'Metacritic User', 'value': 8.4},
          {'source': 'Letterboxd', 'value': 4.1},
        ],
      });
    };

    final rated = await RatingsService.instance.lookup(
      '示例电影',
      year: 1994,
      mdblistApiKey: 'mdb-key',
      tmdbId: 278,
      tmdbKind: 'movie',
    );
    expect(rated, const [
      MediaRating(MediaRating.sourceImdb, 9.3),
      MediaRating(MediaRating.sourceTomatoes, 96),
      MediaRating(MediaRating.sourcePopcorn, 89),
      MediaRating(MediaRating.sourceMetacritic, 82),
    ]);
    expect(paths.any((p) => p.startsWith('/tmdb/movie/278?apikey=mdb-key')), isTrue);
  });

  test('未填 MDBList Key 时不请求也不显示缓存中的四源评分', () async {
    final cache = RatingsService.cache;
    File(cache.pathOf('示例电影', 1994)).writeAsStringSync(jsonEncode({
      't': DateTime.now().millisecondsSinceEpoch,
      'd': {'imdb': 9.3, 'tomatoes': 96},
    }));
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add(uri.path);
      return noSuggest(uri, headers);
    };

    final rated = await RatingsService.instance.lookup('示例电影', year: 1994);
    expect(rated, isEmpty);
    expect(paths, [
      '/j/subject_suggest',
      '/rexxar/api/v2/search',
      '/movie/subject_search',
      '/search/',
    ]);
  });

  test('豆瓣源分与 TMDB 评分可合并成两枚并排', () {
    const source = MediaItem(
      id: 'v1',
      title: '云初令',
      score: 6.3,
      ratings: [MediaRating(MediaRating.sourceDouban, 6.3)],
    );
    final merged = source
        .withRatings(const [MediaRating(MediaRating.sourceDouban, 6.3)])
        .withTmdbMeta(const {'score': '8.0', 'tag': 'TMDB'});
    expect(merged.ratings, const [
      MediaRating(MediaRating.sourceDouban, 6.3),
      MediaRating(MediaRating.sourceTmdb, 8.0),
    ]);
  });

  test('查过但无分的来源按 TTL 负缓存，过期后再查', () async {
    final cache = RatingsService.cache;
    var calls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      calls++;
      if (uri.path == '/j/subject_suggest') return '[]';
      return '';
    };

    expect(await RatingsService.instance.lookup('无分剧', year: 2026), isEmpty);
    final firstCalls = calls;
    expect(firstCalls, greaterThan(0));
    expect(await RatingsService.instance.lookup('无分剧', year: 2026), isEmpty);
    expect(calls, firstCalls);

    final file = File(cache.pathOf('无分剧', 2026));
    final decoded = jsonDecode(file.readAsStringSync()) as Map;
    decoded['t'] = DateTime.now()
        .subtract(const Duration(days: 8))
        .millisecondsSinceEpoch;
    file.writeAsStringSync(jsonEncode(decoded));
    expect(await RatingsService.instance.lookup('无分剧', year: 2026), isEmpty);
    expect(calls, greaterThan(firstCalls));
  });

  test('MDBList 四源在 TTL 内只请求一次', () async {
    var mdblistCalls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.startsWith('/tmdb/')) {
        mdblistCalls++;
        return jsonEncode({
          'ratings': [
            {'source': 'IMDb', 'value': 8.1},
            {'source': 'Tomatoes', 'value': 91},
            {'source': 'Popcornmeter', 'value': 88},
            {'source': 'Metacritic', 'value': 79},
          ],
        });
      }
      return noSuggest(uri, headers);
    };
    for (var i = 0; i < 2; i++) {
      final rated = await RatingsService.instance.lookup(
        '缓存剧',
        year: 2024,
        mdblistApiKey: 'mdb-key',
        tmdbId: 77,
        tmdbKind: 'tv',
      );
      expect(rated.map((r) => r.source), containsAll(const [
        MediaRating.sourceImdb,
        MediaRating.sourceTomatoes,
        MediaRating.sourcePopcorn,
        MediaRating.sourceMetacritic,
      ]));
    }
    expect(mdblistCalls, 1);
  });

  test('已知 TMDB 类型时不反查另一种，避免同号电影/剧集串分', () async {
    final paths = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      paths.add('${uri.path}?${uri.query}');
      return noSuggest(uri, headers);
    };
    await RatingsService.instance.lookup(
      '某剧',
      year: 2024,
      traktClientId: 'cid',
      tmdbId: 77,
      tmdbKind: 'tv',
    );
    expect(
      paths.where((p) => p.startsWith('/search/tmdb/')).toList(),
      ['/search/tmdb/77?type=show'],
    );
  });

  test('withRatings 回填旧 score 为豆瓣，主评分不取 100 分制', () {
    const legacy = MediaItem(id: 'v1', title: '旧缓存', score: 6.3);
    final merged = legacy.withRatings(const [
      MediaRating(MediaRating.sourceImdb, 85),
      MediaRating(MediaRating.sourceTmdb, 8.1),
    ]);
    expect(
      merged.ratings,
      contains(const MediaRating(MediaRating.sourceDouban, 6.3)),
    );
    expect(merged.score, 6.3);

    const fresh = MediaItem(id: 'v2', title: '新记录');
    final onlyPercent = fresh.withRatings(
      const [MediaRating(MediaRating.sourceImdb, 85)],
    );
    expect(onlyPercent.score, isNull);
  });

  test('豆瓣入口全部失败时不写负缓存，下次仍会重试', () async {
    var calls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      calls++;
      throw const RatingsHttpException(503);
    };

    expect(
      await RatingsService.instance.lookup('断网剧', year: 2026),
      isEmpty,
    );
    final firstCalls = calls;
    expect(firstCalls, greaterThan(0));
    expect(
      RatingsService.cache.readRecord('断网剧', 2026),
      isNull,
      reason: '临时故障不能写成 7 天负缓存',
    );

    expect(
      await RatingsService.instance.lookup('断网剧', year: 2026),
      isEmpty,
    );
    expect(calls, greaterThan(firstCalls));
  });

  test('MDBList 响应缺少 ratings 时不记已查，下次仍会重试', () async {
    var mdblistCalls = 0;
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.startsWith('/tmdb/')) {
        mdblistCalls++;
        return mdblistCalls == 1
            ? jsonEncode({'error': 'invalid key'})
            : jsonEncode({
                'ratings': [
                  {'source': 'IMDb', 'value': 8.1},
                ],
              });
      }
      return noSuggest(uri, headers);
    };

    final first = await RatingsService.instance.lookup(
      '重试电影',
      year: 2024,
      mdblistApiKey: 'mdb-key',
      tmdbId: 88,
      tmdbKind: 'movie',
    );
    expect(
      first.where((r) => r.source == MediaRating.sourceImdb),
      isEmpty,
    );

    final second = await RatingsService.instance.lookup(
      '重试电影',
      year: 2024,
      mdblistApiKey: 'mdb-key',
      tmdbId: 88,
      tmdbKind: 'movie',
    );
    expect(second, contains(const MediaRating(MediaRating.sourceImdb, 8.1)));
    expect(mdblistCalls, 2);
  });

  test('HTTP 异常信息不带出 query 里的密钥', () {
    final error = RatingsHttpException(
      401,
      Uri.parse('https://api.mdblist.com/tmdb/movie/88?apikey=secret-key'),
    );
    final text = error.toString();
    expect(text, contains('HTTP 401'));
    expect(text, contains('https://api.mdblist.com/tmdb/movie/88'));
    expect(text, isNot(contains('secret-key')));
    expect(text, isNot(contains('apikey')));
  });
}
