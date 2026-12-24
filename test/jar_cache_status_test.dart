import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/services/jar_address.dart';
import 'package:lai_cui_ba/services/jar_cache_status.dart';

void main() {
  late Directory temp;
  late Directory cache;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('lcb_jar_status_');
    cache = Directory(p.join(temp.path, 'jars'))..createSync(recursive: true);
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  void write(String name) {
    File(p.join(cache.path, name)).writeAsStringSync('jar');
  }

  group('jar 状态判定', () {
    test('没有 spider 字段的源不显示状态', () {
      final info = jarRuntimeInfoWith('', JarCacheIndex.read(cacheDir: cache));

      expect(info.state, JarRuntimeState.none);
      expect(jarRuntimeLabel(info), isEmpty);
    });

    test('本地 jar 随包携带，不需要下载', () {
      final info = jarRuntimeInfoWith(
        'file:///C:/pack/tvbox/custom_spider_cat.jar',
        JarCacheIndex.read(cacheDir: cache),
      );

      expect(info.state, JarRuntimeState.local);
      expect(info.needsDownload, isFalse);
      expect(jarRuntimeLabel(info), contains('本地 jar'));
    });

    test('远程 jar 还没下过', () {
      final info = jarRuntimeInfoWith(
        'https://cdn.example/spider.jar',
        JarCacheIndex.read(cacheDir: cache),
      );

      expect(info.state, JarRuntimeState.remote);
      expect(info.needsDownload, isTrue);
      expect(jarRuntimeLabel(info), contains('未下载'));
    });

    test('远程 jar 已缓存', () {
      const url = 'https://cdn.example/spider.jar';
      write(jarCacheFileName(jarCacheUrlHash(url), null));

      final info = jarRuntimeInfoWith(url, JarCacheIndex.read(cacheDir: cache));

      expect(info.state, JarRuntimeState.cached);
      expect(info.needsDownload, isFalse);
      expect(jarRuntimeLabel(info), contains('已缓存'));
    });

    test('声明了 md5 时只有同名的那份才算命中', () {
      const url = 'https://cdn.example/spider.jar';
      const digest = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      // 裸名的那份不是这个地址声明的 digest，不算数。
      write(jarCacheFileName(jarCacheUrlHash(url), null));

      final missed = jarRuntimeInfoWith(
        '$url;md5;$digest',
        JarCacheIndex.read(cacheDir: cache),
      );
      expect(missed.state, JarRuntimeState.remote);

      write(jarCacheFileName(jarCacheUrlHash(url), digest));
      final hit = jarRuntimeInfoWith(
        '$url;md5;$digest',
        JarCacheIndex.read(cacheDir: cache),
      );
      expect(hit.state, JarRuntimeState.cached);
    });

    test('md5 是远程校验文档时按 URL 哈希找同源文件', () {
      const url = 'https://cdn.example/spider.jar';
      // 校验文档要联网才知道 digest，离线只能按地址派生的文件名判断。
      write(jarCacheFileName(jarCacheUrlHash(url), null));

      final info = jarRuntimeInfoWith(
        '$url;md5;https://cdn.example/spider.md5',
        JarCacheIndex.read(cacheDir: cache),
      );

      expect(info.state, JarRuntimeState.cached);
      expect(info.cacheFile, 'url_${jarCacheUrlHash(url)}.jar');
    });

    test('两个地址声明同一个 md5 时共用一份缓存', () {
      const first = 'https://a.example/spider.jar';
      const second = 'https://b.example/mirror/spider.jar';
      const digest = 'cccccccccccccccccccccccccccccccc';
      write(jarCacheFileName(jarCacheUrlHash(first), digest));

      final info = jarRuntimeInfoWith(
        '$second;md5;$digest',
        JarCacheIndex.read(cacheDir: cache),
      );

      expect(info.state, JarRuntimeState.cached);
      expect(info.cacheFile, '$digest.jar');
    });

    test('别的地址的缓存不算命中', () {
      write(
        jarCacheFileName(
          jarCacheUrlHash('https://cdn.example/other.jar'),
          null,
        ),
      );

      final info = jarRuntimeInfoWith(
        'https://cdn.example/spider.jar',
        JarCacheIndex.read(cacheDir: cache),
      );

      expect(info.state, JarRuntimeState.remote);
    });
  });

  group('与运行时同一套口径', () {
    // 这是这份代码存在的全部理由：卡片说「已缓存」而运行时正在重下，
    // 用户会以为这个源离线可用。
    test('缓存文件名与 JarStager 的命名规则一致', () {
      // JarStager._cacheName 现在直接委托给 jarCacheFileName，两边不可能
      // 再漂移；这里锁住规则本身，免得将来有人只改一边。
      //
      // 直接声明了 md5 的按内容寻址命名，与原版一致；没声明的只能由地址
      // 派生，否则离线时卡片和运行时都算不出这个名字。
      expect(
        jarCacheFileName('abc', null),
        'url_abc.jar',
      );
      expect(
        jarCacheFileName('abc', 'd' * 32),
        '${'d' * 32}.jar',
      );
    });

    test('URL 哈希是地址本体的 md5，不含 ;md5; 后缀', () {
      const url = 'https://cdn.example/spider.jar';
      const digest = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
      final parsed = JarAddress.parse('$url;md5;$digest');

      // 寻址只认地址本体：`;md5;` 是校验信息，改了它缓存名也不能变。
      expect(
        jarCacheUrlHash(parsed.location),
        jarCacheUrlHash(url),
        reason: '后缀是校验信息，不参与寻址',
      );
    });

    test('判定用的地址与 JarAddress 的解析一致', () {
      const url = 'https://cdn.example/spider.jar';
      const digest = 'ffffffffffffffffffffffffffffffff';
      final parsed = JarAddress.parse('$url;md5;$digest');

      expect(parsed.location, url);
      expect(parsed.md5, digest);
      expect(jarCacheUrlHash(parsed.location), jarCacheUrlHash(url));
    });

    test('目录读不出来时按没有缓存处理，不抛异常', () {
      final missing = Directory(p.join(temp.path, 'nope'));

      final info = jarRuntimeInfoWith(
        'https://cdn.example/spider.jar',
        JarCacheIndex.read(cacheDir: missing),
      );

      expect(info.state, JarRuntimeState.remote);
    });
  });
}
