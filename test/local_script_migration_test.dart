import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/local_file_scheme.dart';
import 'package:lai_cui_ba/services/local_script_store.dart'
    show appDataDirectoryOverride;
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
    appDataDirectoryOverride = null;
    AppStore.localScriptDirOverride = null;
    AppStore.liveLocalDirOverride = null;
    AppStore.seedSampleUserData = true;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<void> seed(
    List<SourceInfo> sources, {
    Map<String, Object> extra = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      'seeded': true,
      'sources': jsonEncode(sources.map((s) => s.toJson()).toList()),
      ...extra,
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

  // The copies used to live in `pysrc/local/`, named after the path they came
  // from. They are content-addressed under `py_local/` now, so the stored
  // records have to be moved with them -- the old names cannot be derived
  // from the new ones.
  group('存量副本搬到 py_local', () {
    test('副本按内容寻址重新落位，记录改指新地址，旧副本清掉', () async {
      appDataDirectoryOverride = temp;
      // 用生产目录规则（不再注入 stored/），才能验证搬到 py_local/。
      AppStore.localScriptDirOverride = null;

      final legacyDir = Directory(
        '${temp.path}${Platform.pathSeparator}pysrc'
        '${Platform.pathSeparator}local',
      )..createSync(recursive: true);
      final legacyFile = File(
        '${legacyDir.path}${Platform.pathSeparator}旧源_a1b2c3d4.py',
      )..writeAsStringSync('x = 1\n');

      await seed([
        SourceInfo(
          id: 'py-move',
          type: 'py',
          name: '旧源',
          url: 'pyfile:${legacyFile.path}',
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, startsWith('${LocalFileScheme.py}:'));
      final moved = LocalFileScheme.pathOf(source.url)!;
      expect(moved, contains('py_local'));
      expect(moved, endsWith('spider.py'));
      expect(File(moved).existsSync(), isTrue);
      expect(File(moved).readAsStringSync(), 'x = 1\n');
      expect(source.sites.single.api, source.url);

      // 旧副本没人引用了，随旧目录一起清掉。
      expect(legacyFile.existsSync(), isFalse);
      expect(legacyDir.existsSync(), isFalse);
    });

    test('站点仍是裸旧路径时也要随副本一起改到新地址', () async {
      appDataDirectoryOverride = temp;
      AppStore.localScriptDirOverride = null;

      final legacyDir = Directory(
        '${temp.path}${Platform.pathSeparator}pysrc'
        '${Platform.pathSeparator}local',
      )..createSync(recursive: true);
      final legacyFile = File(
        '${legacyDir.path}${Platform.pathSeparator}咕噜咕噜_e824bc7a.py',
      )..writeAsStringSync('y = 2\n');

      await seed([
        SourceInfo(
          id: 'py-bare-site',
          type: 'py',
          name: '咕噜咕噜',
          // url 已带 pyfile: 前缀，site.api 还是没前缀的旧裸路径；旧迁移按
          // 字符串相等比较会漏掉它，然后把旧副本当无引用文件删掉。
          url: 'pyfile:${legacyFile.path}',
          sites: [
            SiteInfo(key: 'py-bare-site', name: '咕噜咕噜', api: legacyFile.path),
          ],
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(source.url, contains('py_local'));
      expect(source.sites.single.api, source.url);
      expect(File(LocalFileScheme.pathOf(source.url)!).existsSync(), isTrue);
      expect(legacyFile.existsSync(), isFalse);
      expect(legacyDir.existsSync(), isFalse);
    });

    test('已迁移过的设备：站点还指旧路径时启动修复为 url 的副本', () async {
      appDataDirectoryOverride = temp;
      AppStore.localScriptDirOverride = null;

      final copy = File(
        '${temp.path}${Platform.pathSeparator}py_local'
        '${Platform.pathSeparator}f32d5997b4d530883a556e1781434c57'
        '${Platform.pathSeparator}spider.py',
      )..createSync(recursive: true);
      copy.writeAsStringSync('z = 3\n');
      final staleApi = '${temp.path}${Platform.pathSeparator}pysrc'
          '${Platform.pathSeparator}local'
          '${Platform.pathSeparator}咕噜咕噜_e824bc7a.py';

      await seed(
        [
          SourceInfo(
            id: '1796967477127313-0',
            type: 'py',
            name: '咕噜咕噜',
            url: 'pyfile:${copy.path}',
            sites: [
              SiteInfo(
                key: '1796967477127313-0',
                name: '咕噜咕噜',
                api: staleApi,
              ),
            ],
          ),
        ],
        extra: const {
          'localScriptsStaged': true,
          'localFileSchemeMigrated': true,
          'localScriptDirMigrated': true,
        },
      );

      final first = (await AppStore.load()).sources.single;
      expect(first.sites.single.api, first.url);
      expect(File(LocalFileScheme.pathOf(first.url)!).existsSync(), isTrue);

      final second = (await AppStore.load()).sources.single;
      expect(second.toJson(), first.toJson());
    });

    test('非自动生成的站点或脚本副本无效时不改', () async {
      appDataDirectoryOverride = temp;
      AppStore.localScriptDirOverride = null;

      final copy = File(
        '${temp.path}${Platform.pathSeparator}py_local'
        '${Platform.pathSeparator}abc${Platform.pathSeparator}spider.py',
      )..createSync(recursive: true);
      copy.writeAsStringSync('w = 4\n');
      final staleApi = '${temp.path}${Platform.pathSeparator}pysrc'
          '${Platform.pathSeparator}local${Platform.pathSeparator}custom.py';

      await seed(
        [
          SourceInfo(
            id: 'py-custom-site',
            type: 'py',
            name: '多站点源',
            url: 'pyfile:${copy.path}',
            sites: [
              SiteInfo(key: 'another-key', name: '自定义', api: staleApi),
              SiteInfo(key: 'second', name: '第二', api: staleApi),
            ],
          ),
        ],
        extra: const {
          'localScriptsStaged': true,
          'localFileSchemeMigrated': true,
          'localScriptDirMigrated': true,
        },
      );

      final source = (await AppStore.load()).sources.single;
      expect(source.sites.every((site) => site.api == staleApi), isTrue);
    });

    test('不在旧目录里的记录不动', () async {
      appDataDirectoryOverride = temp;
      final desktop = await onDesktop('桌面源.py', 'y = 1\n');
      await seed([
        SourceInfo(
          id: 'py-outside',
          type: 'py',
          name: '桌面源',
          url: 'pyfile:${desktop.path}',
        ),
      ]);

      final source = (await AppStore.load()).sources.single;

      expect(LocalFileScheme.pathOf(source.url), desktop.path);
    });
  });

  test('本地直播列表的频道数按新口径重算一次', () async {
    // 卡片上的频道数是持久化的值，用的是旧口径（#EXTINF 行数 360）。
    // 列表是内容寻址的副本，文件不会再变，所以启动时重数一次就对上了。
    appDataDirectoryOverride = temp;
    final listFile = File(
      '${temp.path}${Platform.pathSeparator}列表.txt',
    )..writeAsStringSync(
      '#EXTM3U\n'
      '#EXTINF:-1 group-title="央视频道",CCTV1\n'
      'https://cdn.example/a.m3u8\n'
      '#EXTINF:-1 group-title="央视频道",CCTV1\n'
      'https://cdn.example/b.m3u8\n'
      '#EXTINF:-1 group-title="境外",境外台\n'
      'rtmp://cdn.example/live/stream\n',
    );

    await seed([
      SourceInfo(
        id: 'live-count',
        type: 'live',
        name: '列表',
        url: LocalFileScheme.address(LocalFileScheme.live, listFile.path),
        channelCount: 3,
      ),
    ]);

    final source = (await AppStore.load()).sources.single;

    // 三行 EXTINF，但同组同名折成一条频道：两个频道。
    expect(source.channelCount, 2);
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
