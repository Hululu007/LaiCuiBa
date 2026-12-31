import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/image_disk_cache.dart';

void main() {
  late Directory dataDir;
  late Directory tempDir;
  late List<String> attempted;

  setUp(() async {
    dataDir = await Directory.systemTemp.createTemp('lcb_img_data_');
    tempDir = await Directory.systemTemp.createTemp('lcb_img_temp_');
    attempted = <String>[];
    ImageDiskCache.testDataRoot = dataDir;
    ImageDiskCache.testTempRoot = tempDir;
  });

  tearDown(() async {
    ImageDiskCache.testDataRoot = null;
    ImageDiskCache.testTempRoot = null;
    if (dataDir.existsSync()) dataDir.deleteSync(recursive: true);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ImageDiskCache cacheWith(
    Future<List<int>?> Function(String, Map<String, String>) fetch,
  ) =>
      ImageDiskCache(fetcher: fetch, gapOverride: ImageDiskCache.downloadGap);

  List<dynamic> readIndex(Directory root, String name) =>
      jsonDecode(File('${root.path}/$name').readAsStringSync()) as List<dynamic>;

  test('中文域名转成 punycode，Dart socket 不再把 % 当 zone id', () {
    final uri = coverUri('https://hb.小虎斑.site/assets/logo.jpg');
    expect(uri.host, 'hb.xn--yet24tmq1a.site');
    expect(uri.host, isNot(contains('%')));
    expect(uri.path, '/assets/logo.jpg');
  });

  test('ASCII 域名与非 http 部分原样保留', () {
    final uri = coverUri('https://img9.doubanio.com/p/照片.jpg?x=1');
    expect(uri.host, 'img9.doubanio.com');
    expect(uri.path, '/p/%E7%85%A7%E7%89%87.jpg');
    expect(uri.query, 'x=1');
  });

  test('下载一次后按原版索引与实体落盘，第二次命中不再请求网络', () async {
    final bytes = utf8.encode('image-bytes');
    final cache = cacheWith((url, headers) async {
      attempted.add(url);
      return bytes;
    });
    const url = 'https://img.example.com/poster.jpg';
    final first = await cache.get(url, const {'Referer': 'https://example.com/'});
    expect(first, isNotNull);
    expect(first!.existsSync(), isTrue);
    expect(attempted, [url]);

    // 实体文件在临时目录的应用专属子目录里，文件名是 UUID + 原扩展名。
    expect(first.path, contains('libCachedImageData'));
    final name = first.uri.pathSegments.last;
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.jpg$')
          .hasMatch(name),
      isTrue,
      reason: 'relativePath 沿用原版的 UUID 文件名',
    );

    // 数据根出现原版同名的索引文件，字段与原版一致。
    expect(File('${dataDir.path}/tmdbImages.json').existsSync(), isFalse);
    final entries = readIndex(dataDir, 'libCachedImageData.json');
    expect(entries, hasLength(1));
    final entry = entries.single as Map<String, dynamic>;
    expect(entry.keys.toList(),
        ['url', 'key', 'relativePath', 'eTag', 'validTill', 'touched', 'length', '_id']);
    expect(entry['url'], url);
    expect(entry['key'], url);
    expect(entry['relativePath'], name);
    expect(entry['eTag'], isNull);
    expect(entry['length'], bytes.length);
    expect(entry['_id'], 1);
    expect(entry['validTill'] as int, greaterThan(entry['touched'] as int));

    final second = await cache.get(url, const {'Referer': 'https://example.com/'});
    expect(second, isNotNull);
    expect(attempted, [url], reason: '命中索引与实体文件不应再次下载');
  });

  test('TMDB 图片单独路由到 tmdbImages 索引与实体目录', () async {
    final cache = cacheWith((url, headers) async => utf8.encode('tmdb-bytes'));
    const url = 'https://image.tmdb.org/t/p/w500/demo.png';
    final file = await cache.get(url, const {});
    expect(file, isNotNull);
    expect(file!.path, contains('tmdbImages'));
    expect(File('${dataDir.path}/libCachedImageData.json').existsSync(), isFalse);
    final entries = readIndex(dataDir, 'tmdbImages.json');
    expect(entries, hasLength(1));
    expect((entries.single as Map)['url'], url);
  });

  test('同一 URL 不同请求头共用一份缓存，键与 URL 一致', () async {
    final cache = cacheWith((url, headers) async {
      attempted.add(url);
      return utf8.encode('img');
    });
    const url = 'https://img.example.com/same.jpg';
    expect(await cache.get(url, const {'Referer': 'https://a.example/'}), isNotNull);
    expect(await cache.get(url, const {'Referer': 'https://b.example/'}), isNotNull);
    expect(attempted, [url], reason: '原版按 URL 建索引，请求头不参与键');
  });

  test('同一 URL 的并发调用共享一次下载', () async {
    var calls = 0;
    final completer = _DelayedBytes(utf8.encode('img'));
    final cache = cacheWith((url, headers) async {
      calls++;
      return completer.future;
    });
    const url = 'https://img.example.com/q.jpg';
    final futures = List.generate(8, (_) => cache.get(url, const {}));
    completer.complete();
    final results = await Future.wait(futures);
    expect(calls, 1, reason: 'in-flight 去重：8 个调用只下一次');
    expect(results.every((f) => f != null), isTrue);
  });

  test('不同 URL 串行下载，任意时刻只有一个请求在飞', () async {
    var active = 0;
    var peak = 0;
    final cache = cacheWith((url, headers) async {
      active++;
      peak = peak > active ? peak : active;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      active--;
      return utf8.encode(url);
    });
    await Future.wait([
      cache.get('https://x.example.com/a.jpg', const {}),
      cache.get('https://x.example.com/b.jpg', const {}),
      cache.get('https://x.example.com/c.jpg', const {}),
    ]);
    expect(peak, 1, reason: '串行队列避免豆瓣对短时连发风控');
  });

  test('下载失败不写索引也不留实体，下次仍会重试', () async {
    var calls = 0;
    final cache = cacheWith((url, headers) async {
      calls++;
      return calls == 1 ? null : utf8.encode('ok');
    });
    const url = 'https://img.example.com/r.jpg';
    expect(await cache.get(url, const {}), isNull);
    expect(File('${dataDir.path}/libCachedImageData.json').existsSync(), isFalse);
    final entityDir = Directory(cache.entityDirectoryPath(tmdb: false));
    expect(entityDir.existsSync(), isFalse);
    expect(await cache.get(url, const {}), isNotNull);
    expect(calls, 2);
  });

  test('临时连接失败会重试并落盘，不把封面永久停在占位图', () async {
    var calls = 0;
    final cache = cacheWith((url, headers) async {
      calls++;
      if (calls == 1) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.connectionError,
        );
      }
      return utf8.encode('qr');
    });
    final file = await cache.get('https://img.example.com/qr.png', const {});
    expect(file, isNotNull);
    expect(file!.existsSync(), isTrue);
    expect(calls, 2);
  });

  test('空标签或非法主机名的封面地址直接跳过，不占队列', () async {
    final attemptedInCache = <String>[];
    final cache = cacheWith((url, headers) async {
      attemptedInCache.add(url);
      return utf8.encode('ok');
    });
    for (final bad in [
      'https://www..com#err2026-12-29',
      'https://.example.com/a.jpg',
      'https://exa mple.com/a.jpg',
      'https:///a.jpg',
      'ftp://example.com/a.jpg',
      'not a url',
    ]) {
      expect(await cache.get(bad, const {}), isNull, reason: bad);
    }
    expect(attemptedInCache, isEmpty);
    expect(
      await cache.get('https://img.example.com/after-bad.jpg', const {}),
      isNotNull,
      reason: '坏地址不能堵住后面的正常下载',
    );
    expect(attemptedInCache, ['https://img.example.com/after-bad.jpg']);
  });

  test('fetchableCoverUri 校验主机名并保留合法地址', () {
    expect(fetchableCoverUri('https://www..com#err2026-12-29'), isNull);
    expect(fetchableCoverUri('https://.example.com/a.jpg'), isNull);
    expect(fetchableCoverUri('https://example.com./a.jpg')?.host, 'example.com.');
    expect(fetchableCoverUri('http://127.0.0.1:8080/a.jpg')?.host, '127.0.0.1');
    expect(
      fetchableCoverUri('https://hb.小虎斑.site/assets/logo.jpg')?.host,
      'hb.xn--yet24tmq1a.site',
    );
  });

  test('索引损坏按空处理，坏条目跳过', () async {
    File('${dataDir.path}/libCachedImageData.json')
        .writeAsStringSync('not json');
    var calls = 0;
    final cache = cacheWith((url, headers) async {
      calls++;
      return utf8.encode('fresh');
    });
    const url = 'https://img.example.com/after-corrupt.jpg';
    expect(await cache.get(url, const {}), isNotNull);

    // 再放一条指向目录外的坏条目，重新加载时被丢弃，不影响正常下载。
    File('${dataDir.path}/libCachedImageData.json').writeAsStringSync(jsonEncode([
      {
        'url': 'https://img.example.com/evil.jpg',
        'key': 'https://img.example.com/evil.jpg',
        'relativePath': '../escape.jpg',
        'eTag': null,
        'validTill': 1,
        'touched': 1,
        'length': 1,
        '_id': 1,
      },
    ]));
    final reloaded = cacheWith((url, headers) async {
      calls++;
      return utf8.encode('fresh-2');
    });
    const second = 'https://img.example.com/after-evil.jpg';
    expect(await reloaded.get(second, const {}), isNotNull);
    expect(calls, 2);
    final entries = readIndex(dataDir, 'libCachedImageData.json');
    expect(entries, hasLength(1));
    expect((entries.single as Map)['url'], second);
  });

  test('实体文件丢失或条目过期会重新下载', () async {
    var calls = 0;
    Future<List<int>?> fetch(String url, Map<String, String> headers) async {
      calls++;
      return utf8.encode('bytes-$calls');
    }

    const url = 'https://img.example.com/lost.jpg';
    final first = cacheWith(fetch);
    final file = await first.get(url, const {});
    expect(file, isNotNull);
    file!.deleteSync();
    expect(await cacheWith(fetch).get(url, const {}), isNotNull);
    expect(calls, 2, reason: '实体文件不见了要重下');

    // 重启后从索引读到过期的 validTill，也要重下。
    final entries = readIndex(dataDir, 'libCachedImageData.json');
    final entry = Map<String, dynamic>.from(entries.single as Map);
    entry['validTill'] = 1;
    File('${dataDir.path}/libCachedImageData.json')
        .writeAsStringSync(jsonEncode([entry]));
    expect(await cacheWith(fetch).get(url, const {}), isNotNull);
    expect(calls, 3, reason: '过期条目要重下');
  });

  test('stats 与 clear 覆盖索引条目与实体文件', () async {
    final cache = cacheWith((url, headers) async => utf8.encode('bytes-not-empty'));
    final file = await cache.get('https://img.example.com/s.jpg', const {});
    expect(file, isNotNull);
    expect(cache.stats().files, 1);
    expect(cache.stats().bytes, greaterThan(0));
    expect(cache.clear(), 1);
    expect(cache.stats().files, 0);
    expect(file!.existsSync(), isFalse);
    expect(readIndex(dataDir, 'libCachedImageData.json'), isEmpty);
    expect(File('${dataDir.path}/tmdbImages.json').existsSync(), isFalse);
  });

  test('启动迁移清理旧 image_cache 目录', () async {
    final legacy = Directory('${dataDir.path}/image_cache')
      ..createSync(recursive: true);
    File('${legacy.path}/old.img').writeAsBytesSync(const [1, 2, 3]);
    expect(migrateLegacyImageCache(dataRootOverride: dataDir), isTrue);
    expect(legacy.existsSync(), isFalse);
    expect(migrateLegacyImageCache(dataRootOverride: dataDir), isFalse);
  });
}

class _DelayedBytes {
  _DelayedBytes(this._data);
  final List<int> _data;
  final Completer<List<int>> _completer = Completer();

  Future<List<int>?> get future => _completer.future;
  void complete() => _completer.complete(_data);
}
