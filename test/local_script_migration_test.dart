import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/local_file_scheme.dart';
import 'package:lai_cui_ba/services/store.dart';

void main() {
  late Directory temp;
  late Directory scripts;
  late Directory liveLocal;

  setUp(() async {
    AppStore.seedSampleUserData = false;
    temp = await Directory.systemTemp.createTemp('lcb_migrate_test_');
    scripts = Directory('${temp.path}${Platform.pathSeparator}stored');
    liveLocal = Directory('${temp.path}${Platform.pathSeparator}live_local');
    AppStore.localScriptDirOverride = scripts;
    AppStore.liveLocalDirOverride = liveLocal;
  });

  tearDown(() {
    AppStore.localScriptDirOverride = null;
    AppStore.liveLocalDirOverride = null;
    AppStore.seedSampleUserData = true;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<void> seed(List<SourceInfo> sources) async {
    SharedPreferences.setMockInitialValues({
      'seeded': true,
      'sources': jsonEncode(sources.map((s) => s.toJson()).toList()),
    });
  }

  Future<File> onDesktop(String name, String body) =>
      File('${temp.path}${Platform.pathSeparator}$name')
          .writeAsBytes(utf8.encode(body));

  test('an old Desktop py source is copied and gets a site written back',
      () async {
    final desktop = await onDesktop('本地源.py', '# spider\n');
    await seed([
      SourceInfo(
        id: 'py-old',
        type: 'py',
        name: '本地源',
        url: desktop.path,
      ),
    ]);

    final store = await AppStore.load();
    final source = store.sources.single;

    // The staged copy is addressed with the `pyfile:` scheme, so the record
    // says "this is a local file" instead of leaving the reader to guess.
    expect(source.url, startsWith('${LocalFileScheme.py}:'));
    expect(source.url, contains('stored'), reason: '配置应指向数据目录副本');
    expect(File(LocalFileScheme.pathOf(source.url)!).existsSync(), isTrue);
    expect(source.sites, hasLength(1));
    expect(source.sites.single.key, 'py-old');
    expect(source.sites.single.api, source.url);
  });

  test('deleting the Desktop original after migration leaves the source intact',
      () async {
    final desktop = await onDesktop('待删源.py', 'v = 1\n');
    await seed([
      SourceInfo(id: 'py-del', type: 'py', name: 'del', url: desktop.path),
    ]);

    final first = await AppStore.load();
    final staged = first.sources.single.url;
    desktop.deleteSync();

    final reloaded = await AppStore.load();
    expect(reloaded.sources.single.url, staged);
    expect(File(LocalFileScheme.pathOf(staged)!).existsSync(), isTrue);
  });

  test('migration is idempotent across reloads', () async {
    final desktop = await onDesktop('idem.py', 'x\n');
    await seed([
      SourceInfo(id: 'py-idem', type: 'py', name: 'idem', url: desktop.path),
    ]);

    final first = await AppStore.load();
    final second = await AppStore.load();
    expect(second.sources.single.url, first.sources.single.url);
    expect(second.sources.single.sites, hasLength(1));
  });

  test('a source with existing sites keeps them; only url changes', () async {
    final desktop = await onDesktop('keep.py', 'y\n');
    await seed([
      SourceInfo(
        id: 'py-keep',
        type: 'py',
        name: 'keep',
        url: desktop.path,
        sites: const [
          SiteInfo(key: 'custom-key', name: '自定义平台', api: 'custom-key'),
        ],
      ),
    ]);

    final source = (await AppStore.load()).sources.single;
    expect(source.url, contains('stored'));
    expect(source.sites.single.key, 'custom-key');
    expect(source.sites.single.api, 'custom-key');
  });

  test('remote .py urls and non-script sources are not staged', () async {
    await seed([
      const SourceInfo(
        id: 'py-remote',
        type: 'py',
        name: 'remote',
        url: 'https://example.com/main.py',
      ),
      const SourceInfo(
        id: 'tv-1',
        type: 'tvbox',
        name: 'config',
        url: 'https://example.com/cfg.json',
      ),
    ]);

    final sources = (await AppStore.load()).sources;
    expect(sources.first.url, 'https://example.com/main.py');
    expect(sources.first.sites, isEmpty);
    expect(sources.last.url, 'https://example.com/cfg.json');
  });

  // Records written before the scheme existed hold a bare path. They have to
  // be rewritten in place, otherwise the reader keeps refusing them.
  group('存量裸路径改写为前缀地址', () {
    test('a live list is copied into live_local and addressed with livefile:',
        () async {
      final desktop = await onDesktop('旧直播列表.txt', '#EXTM3U\n#EXTINF:-1,A\n');
      await seed([
        SourceInfo(
          id: 'live-old',
          type: 'live',
          name: '旧直播列表',
          url: desktop.path,
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, startsWith('${LocalFileScheme.live}:'));
      expect(source.url, contains('live_local'));
      final copy = LocalFileScheme.pathOf(source.url)!;
      expect(File(copy).existsSync(), isTrue);
      expect(liveLocal.listSync(), hasLength(1));
    });

    test('a py source keeps its staged copy and gains pyfile:', () async {
      final desktop = await onDesktop('旧脚本.py', 'x = 1\n');
      await seed([
        SourceInfo(id: 'py-scheme', type: 'py', name: '旧脚本', url: desktop.path),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, startsWith('${LocalFileScheme.py}:'));
      expect(source.url, contains('stored'));
      expect(source.sites.single.api, source.url);
    });

    test('a local config is addressed with configfile:', () async {
      final desktop = await onDesktop('旧配置.json', '{"sites":[]}');
      await seed([
        SourceInfo(
          id: 'cfg-scheme',
          type: 'tvbox',
          name: '旧配置',
          url: desktop.path,
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, startsWith('${LocalFileScheme.config}:'));
      expect(LocalFileScheme.pathOf(source.url), desktop.path);
    });

    test('a remote url is left alone', () async {
      await seed([
        const SourceInfo(
          id: 'live-remote',
          type: 'live',
          name: 'remote',
          url: 'https://example.com/list.m3u',
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, 'https://example.com/list.m3u');
      // Nothing was copied: a remote address has no local copy to make.
      expect(liveLocal.existsSync(), isFalse);
    });

    test('the rewrite runs once and does not change the record again',
        () async {
      final desktop = await onDesktop('幂等.txt', 'body\n');
      await seed([
        SourceInfo(id: 'live-idem', type: 'live', name: '幂等', url: desktop.path),
      ]);

      final first = (await AppStore.load()).sources.single.url;
      final second = (await AppStore.load()).sources.single.url;

      expect(second, first);
      expect(liveLocal.listSync(), hasLength(1));
    });
  });
}
