import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/tmdb.dart';
import 'package:lai_cui_ba/services/tmdb_cache.dart';

void main() {
  setUp(() {
    TmdbConfig.baseUrl = TmdbConfig.defaultBase;
    TmdbConfig.apiProxy = '';
    TmdbConfig.imageProxy = '';
    TmdbConfig.serviceProxy = const {};
  });

  tearDown(() {
    TmdbConfig.baseUrl = TmdbConfig.defaultBase;
    TmdbConfig.apiProxy = '';
    TmdbConfig.imageProxy = '';
    TmdbConfig.serviceProxy = const {};
  });

  group('TmdbConfig 地址与图片', () {
    test('只填域名自动补 /3 与 /t/p，填了完整路径原样保留', () {
      expect(TmdbConfig.normalizeApiBase(''), TmdbConfig.defaultBase);
      expect(
        TmdbConfig.normalizeApiBase('api.example.com'),
        'https://api.example.com/3',
      );
      expect(
        TmdbConfig.normalizeApiBase('http://api.example.com/'),
        'http://api.example.com/3',
      );
      expect(
        TmdbConfig.normalizeApiBase('https://api.example.com/3'),
        'https://api.example.com/3',
      );
      expect(
        TmdbConfig.normalizeApiBase('https://gateway.example.com/tmdb/3/'),
        'https://gateway.example.com/tmdb/3',
      );
      expect(TmdbConfig.normalizeApiBase('ftp://bad.example.com'), TmdbConfig.defaultBase);

      expect(
        TmdbConfig.normalizeImageBase('img.example.com'),
        'https://img.example.com/t/p',
      );
      expect(
        TmdbConfig.normalizeImageBase('https://img.example.com/path'),
        'https://img.example.com/path',
      );
      expect(TmdbConfig.normalizeImageBase(''), TmdbConfig.defaultImageBase);
    });

    test('apply 读取设置：API 代理优先于接口地址，图片代理优先于默认图床', () {
      TmdbConfig.apply(
        const AppSettings(
          extra: {
            'tmdbBaseUrl': 'https://api.example.com',
            'tmdbApiProxy': 'https://proxy.example.com/tmdb/3',
            'tmdbImageProxy': 'https://img.example.com',
          },
        ),
      );
      expect(TmdbConfig.apiBase, 'https://proxy.example.com/tmdb/3');
      expect(TmdbConfig.effectiveImageBase, 'https://img.example.com/t/p');
      expect(
        TmdbConfig.imageUrl('/abc.jpg'),
        'https://img.example.com/t/p/w500/abc.jpg',
      );
      expect(
        TmdbConfig.imageUrl('abc.jpg', size: 'w1280'),
        'https://img.example.com/t/p/w1280/abc.jpg',
      );
      expect(
        TmdbConfig.imageUrl('https://other.example.com/x.jpg'),
        'https://other.example.com/x.jpg',
      );
      expect(TmdbConfig.imageUrl(''), '');

      TmdbConfig.apply(
        const AppSettings(extra: {'tmdbBaseUrl': 'https://api.example.com'}),
      );
      expect(TmdbConfig.apiBase, 'https://api.example.com/3');
      expect(
        TmdbConfig.imageUrl('/abc.jpg'),
        'https://image.tmdb.org/t/p/w500/abc.jpg',
      );
    });
  });

  group('TMDB 服务代理解析', () {
    test('未启用或没有主机时返回 null', () {
      TmdbConfig.serviceProxy = const {'enabled': false, 'host': '127.0.0.1'};
      expect(TmdbConfig.proxy, isNull);
      TmdbConfig.serviceProxy = const {'enabled': true, 'host': ''};
      expect(TmdbConfig.proxy, isNull);
    });

    test('显式字段与粘贴整条代理地址都能解析', () {
      TmdbConfig.serviceProxy = const {
        'enabled': true,
        'protocol': 'HTTP',
        'host': '127.0.0.1',
        'port': 8080,
      };
      final plain = TmdbConfig.proxy!;
      expect(plain.protocol, 'HTTP');
      expect(plain.host, '127.0.0.1');
      expect(plain.port, 8080);
      expect(plain.user, '');

      TmdbConfig.serviceProxy = const {
        'enabled': true,
        'host': 'https://user:p%40ss@proxy.example.com:9443',
      };
      final pasted = TmdbConfig.proxy!;
      expect(pasted.protocol, 'HTTPS');
      expect(pasted.host, 'proxy.example.com');
      expect(pasted.port, 9443);
      expect(pasted.user, 'user');
      expect(pasted.pass, 'p@ss');

      TmdbConfig.serviceProxy = const {
        'enabled': true,
        'host': 'socks5://demo:secret@127.0.0.1:1080',
      };
      final socks = TmdbConfig.proxy!;
      expect(socks.protocol, 'SOCKS5');
      expect(socks.host, '127.0.0.1');
      expect(socks.port, 1080);
      expect(socks.user, 'demo');
      expect(socks.pass, 'secret');
    });

    test('未填端口时按协议给默认端口', () {
      TmdbConfig.serviceProxy = const {
        'enabled': true,
        'protocol': 'http',
        'host': '127.0.0.1',
      };
      expect(TmdbConfig.proxy!.port, 8080);
      TmdbConfig.serviceProxy = const {
        'enabled': true,
        'protocol': 'https',
        'host': '127.0.0.1',
      };
      expect(TmdbConfig.proxy!.port, 443);
    });
  });

  group('TMDB 详情解析', () {
    test('图片按当前配置拼接，演员最多 12 个，季号不含特别篇', () {
      TmdbConfig.imageProxy = 'https://img.example.com';
      final detail = TmdbService.parseDetail({
        'id': 42,
        'name': '示例剧集',
        'overview': '  剧情简介  ',
        'first_air_date': '2024-05-01',
        'poster_path': '/p.jpg',
        'backdrop_path': '/b.jpg',
        'genres': [
          {'name': '剧情'},
          {'name': '悬疑'},
        ],
        'credits': {
          'cast': [
            for (var i = 0; i < 15; i++) {'name': '演员$i'},
          ],
        },
        'seasons': [
          {'season_number': 0},
          {'season_number': 1},
          {'season_number': 2},
          {'season_number': 2},
        ],
        'videos': {
          'results': [
            {
              'site': 'YouTube',
              'key': 'teaserKey',
              'type': 'Teaser',
              'published_at': '2024-01-01',
            },
            {
              'site': 'YouTube',
              'key': 'oldTrailer',
              'type': 'Trailer',
              'published_at': '2023-01-01',
            },
            {
              'site': 'YouTube',
              'key': 'newTrailer',
              'type': 'Trailer',
              'official': true,
              'published_at': '2024-06-01',
            },
            {
              'site': 'Vimeo',
              'key': 'vimeoKey',
              'type': 'Trailer',
              'published_at': '2025-01-01',
            },
          ],
        },
      }, kind: 'tv');
      expect(detail.id, 42);
      expect(detail.kind, 'tv');
      expect(detail.title, '示例剧集');
      expect(detail.overview, '剧情简介');
      expect(detail.year, 2024);
      expect(detail.poster, 'https://img.example.com/t/p/w500/p.jpg');
      expect(detail.backdrop, 'https://img.example.com/t/p/w1280/b.jpg');
      expect(detail.categories, ['剧情', '悬疑']);
      expect(detail.actors, hasLength(12));
      expect(detail.actors.first, '演员0');
      expect(detail.seasons, [1, 2]);
      expect(detail.trailerKey, 'newTrailer');

      final meta = detail.toMetaMap();
      expect(meta['id'], '42');
      expect(meta['kind'], 'tv');
      expect(meta['year'], '2024');
      expect(meta['image'], detail.poster);
      expect(meta['backdrop'], detail.backdrop);
      expect(jsonDecode(meta['actors']!), hasLength(12));
      expect(jsonDecode(meta['categories']!), ['剧情', '悬疑']);
      expect(meta['trailer'], 'newTrailer');
    });

    test('没有预告片或预告片非 YouTube 时不填 trailerKey', () {
      final noVideo = TmdbService.parseDetail(
        {'id': 1, 'title': '电影', 'release_date': '2023'},
        kind: 'movie',
      );
      expect(noVideo.trailerKey, isNull);
      expect(noVideo.poster, isNull);
      expect(noVideo.backdrop, isNull);
      expect(noVideo.year, 2023);
      expect(noVideo.toMetaMap().containsKey('trailer'), isFalse);

      final vimeoOnly = TmdbService.parseDetail({
        'id': 1,
        'title': '电影',
        'videos': {
          'results': [
            {'site': 'Vimeo', 'key': 'abc', 'type': 'Trailer'},
          ],
        },
      }, kind: 'movie');
      expect(vimeoOnly.trailerKey, isNull);
    });

    test('剧照解析按集号索引，缺失不占位', () {
      TmdbConfig.imageProxy = 'https://img.example.com';
      final stills = TmdbService.parseEpisodeStills({
        'episodes': [
          {'episode_number': 1, 'still_path': '/s1.jpg'},
          {'episode_number': 2, 'still_path': null},
          {'episode_number': 3, 'still_path': ''},
          {'episode_number': 4, 'still_path': '/s4.jpg'},
        ],
      });
      expect(stills.keys, [1, 4]);
      expect(stills[1], 'https://img.example.com/t/p/w780/s1.jpg');
      expect(stills[4], 'https://img.example.com/t/p/w780/s4.jpg');
    });
  });

  group('自动刮削匹配', () {
    late Directory dir;
    late TmdbServiceFetch originalFetch;
    late TmdbCache originalCache;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('lcb-tmdb-scrape-');
      originalFetch = TmdbService.fetchBody;
      originalCache = TmdbService.cache;
      TmdbService.cache = TmdbCache(directoryOverride: dir);
    });

    tearDown(() async {
      TmdbService.fetchBody = originalFetch;
      TmdbService.cache = originalCache;
      await dir.delete(recursive: true);
    });

    test('片名完全一致且年份吻合才取详情，并缓存匹配结果', () async {
      final paths = <String>[];
      TmdbService.fetchBody = (uri) async {
        paths.add(uri.path);
        if (uri.path.endsWith('/search/tv')) {
          return jsonEncode({
            'results': [
              {
                'id': 9,
                'name': '示例剧名',
                'first_air_date': '2024-02-01',
              },
            ],
          });
        }
        if (uri.path.endsWith('/search/movie')) {
          return jsonEncode({
            'results': [
              {
                'id': 10,
                'title': '示例剧名',
                'release_date': '1999-01-01',
              },
            ],
          });
        }
        if (uri.path.endsWith('/tv/9')) {
          return jsonEncode({
            'id': 9,
            'name': '示例剧名',
            'first_air_date': '2024-02-01',
            'poster_path': '/p.jpg',
            'backdrop_path': '/b.jpg',
            'videos': {
              'results': [
                {'site': 'YouTube', 'key': 'trailer1', 'type': 'Trailer'},
              ],
            },
          });
        }
        throw StateError('unexpected ${uri.path}');
      };

      final matched = await TmdbService.scrape(
        'KEY',
        title: '示例剧名',
        year: 2024,
      );
      expect(matched, isNotNull);
      expect(matched!.id, 9);
      expect(matched.kind, 'tv');
      expect(matched.trailerKey, 'trailer1');
      expect(paths, containsAll(['/3/search/tv', '/3/search/movie', '/3/tv/9']));

      // 第二次直接命中匹配缓存与详情缓存，不再发搜索请求。
      final before = paths.length;
      final again = await TmdbService.scrape(
        'KEY',
        title: '示例剧名',
        year: 2024,
      );
      expect(again!.id, 9);
      expect(paths.length, before);
    });

    test('年份明显对不上时不采用结果，保留源信息', () async {
      var detailCalled = false;
      TmdbService.fetchBody = (uri) async {
        if (uri.path.endsWith('/search/tv')) {
          return jsonEncode({'results': []});
        }
        if (uri.path.endsWith('/search/movie')) {
          return jsonEncode({
            'results': [
              {
                'id': 11,
                'title': '同名电影',
                'release_date': '1980-01-01',
              },
            ],
          });
        }
        detailCalled = true;
        return '{}';
      };

      final matched = await TmdbService.scrape(
        'KEY',
        title: '同名电影',
        year: 2024,
      );
      expect(matched, isNull);
      expect(detailCalled, isFalse);
    });

    test('没有可靠匹配时返回 null，不落盘匹配缓存', () async {
      TmdbService.fetchBody = (uri) async => jsonEncode({
        'results': [
          {'id': 12, 'title': '完全不同的片名', 'release_date': '2024-01-01'},
        ],
      });

      expect(
        await TmdbService.scrape('KEY', title: '目标片名', year: 2024),
        isNull,
      );
    });
  });
}

typedef TmdbServiceFetch = Future<String> Function(Uri uri);
