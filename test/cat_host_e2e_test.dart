import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/services/cat_host.dart';
import 'package:lai_cui_ba/services/cat_message_bridge.dart';
import 'package:lai_cui_ba/services/runtime_paths.dart';
import 'package:lai_cui_ba/services/spider_client.dart';

/// 猫源宿主的端到端测试：真的拉起 `node.exe` + `cat_host.js` + 自研夹具源，
/// 覆盖 Dart 侧 [CatHost] / [SpiderClient] 的完整链路。
///
/// 它刻意不依赖任何真实商业源——夹具就在 `test/fixtures/cat_source`，
/// 所以这个测试可以离线、可重复地证明「宿主本身是通的」。
///
/// 缺少 node.exe / cat_host.js 时整组跳过（先跑 `tool/sync_runtime.sh`）。
void main() {
  final runtime = RuntimePaths.resolve();
  final ready = runtime?.available ?? false;

  group('猫源宿主（夹具源，真起 node）', () {
    CatHost? host;
    SpiderClient? client;
    Directory? fixture;

    setUpAll(() async {
      final rt = runtime!;
      // 宿主会把源的库写到 bundle 的 data/ 下；拷到临时目录，别污染仓库。
      fixture = Directory.systemTemp.createTempSync('lcb-fixture-');
      final src = Directory(
        p.join(Directory.current.path, 'test', 'fixtures', 'cat_source'),
      );
      for (final name in ['index.js', 'index.config.js']) {
        File(p.join(src.path, name)).copySync(p.join(fixture!.path, name));
      }

      host = CatHost(nodePath: rt.node, hostScript: rt.hostScript);
      final control = await host!.start();
      expect(control, greaterThan(0));
      final sourcePort = await host!.loadSource('fixture', fixture!.path);
      expect(sourcePort, greaterThan(0));
      client = SpiderClient(sourcePort);
    });

    tearDownAll(() async {
      await host?.stop();
      try {
        fixture?.deleteSync(recursive: true);
      } on Object {
        // 临时目录清理是尽力而为。
      }
    });

    test('home 返回站点分类', () async {
      final classes = await client!.home('fixture', 'fixture');
      expect(classes!.map((c) => c.name).toList(), ['电影', '电视剧']);
    });

    test('search 把 vod 行映射成 MediaItem', () async {
      final list = await client!.search('fixture', 'fixture', '夹具');
      expect(list.items, hasLength(2));

      final first = list.items.firstWhere((i) => i.id == '101');
      expect(first.title, '夹具片甲');
      expect(first.year, 2026);
      expect(first.area, '中国大陆');
      expect(first.categories, ['电影']);
      expect(first.actors, ['演员甲', '演员乙']);
    });

    test('detail 解析出线路与选集', () async {
      final item = await client!.detail('fixture', 'fixture', '102');
      expect(item, isNotNull);
      expect(item!.title, '夹具片乙');
      expect(item.playLines, hasLength(1));
      expect(
        item.playLines.first.episodes.map((e) => e.label).toList(),
        ['第1集', '第2集'],
      );
      expect(
        item.episodes,
        ['第1集', '第2集'],
      );
    });

    test('play 按 nid 取到对应集', () async {
      final ep0 = await client!.play('fixture', 'fixture', '102', nid: 0);
      final ep1 = await client!.play('fixture', 'fixture', '102', nid: 1);
      expect(ep0, endsWith('/b1.m3u8'));
      expect(ep1, endsWith('/b2.m3u8'));
    });

    test('未知站点返回空结果而不是抛异常', () async {
      final list = await client!.search('nope', 'fixture', '夹具');
      expect(list.items, isEmpty);
    });

    test('bundle 在中文路径下也能加载（非 ASCII 请求体不丢）', () async {
      // 本地导入的猫源落在 imported/猫源11.20/ 这种目录。jsonEncode 不转义
      // 中文，request.write 曾抛 invalid characters，被 _post 吞成「无端口回传」。
      final rt = runtime!;
      final cnDir = Directory(
        p.join(Directory.systemTemp.path, 'lcb-猫源-fixture-'),
      );
      if (cnDir.existsSync()) cnDir.deleteSync(recursive: true);
      cnDir.createSync(recursive: true);
      final src = Directory(
        p.join(Directory.current.path, 'test', 'fixtures', 'cat_source'),
      );
      for (final name in ['index.js', 'index.config.js']) {
        File(p.join(src.path, name)).copySync(p.join(cnDir.path, name));
      }
      final solo = CatHost(nodePath: rt.node, hostScript: rt.hostScript);
      try {
        await solo.start();
        final port = await solo.loadSource('cn-fixture', cnDir.path);
        expect(port, greaterThan(0));
        final probe = SpiderClient(port);
        // 站点 key 由夹具源决定（fixture），与 loadSource 的 id 无关。
        final classes = await probe.home('fixture', 'fixture');
        expect(classes, isNotEmpty);
      } finally {
        await solo.stop();
        try {
          cnDir.deleteSync(recursive: true);
        } on Object {
          // 尽力而为。
        }
      }
    });

    test('卸载源后端口不再可用', () async {
      // 用独立的 host 验证卸载语义，避免影响上面共享的那份。
      final rt = runtime!;
      final solo = CatHost(nodePath: rt.node, hostScript: rt.hostScript);
      try {
        await solo.start();
        final port = await solo.loadSource('fixture', fixture!.path);
        final probe = SpiderClient(port);
        final before = await probe.home('fixture', 'fixture');
        expect(before, isNotEmpty);

        await solo.unloadSource('fixture');
        // 端口关掉后客户端拿不到任何分类。null 而不是空列表：宿主没答上来
        // 和「这个站没有分类」是两句不同的话，首页据此说「没有答上来」。
        final after = await probe.home('fixture', 'fixture');
        expect(after, isNull);
      } finally {
        await solo.stop();
      }
    });

    test('面板动态站点与 messageToDart 回调贯通宿主到本地桥', () async {
      final rt = runtime!;
      final toasts = <String>[];
      final opened = <Uri>[];
      final bridge = CatMessageBridge(
        onToast: toasts.add,
        onOpenWebview: opened.add,
      );
      final port = await bridge.start();
      final solo = CatHost(
        nodePath: rt.node,
        hostScript: rt.hostScript,
        messagePort: port,
      );
      try {
        await solo.start();
        bridge.token = solo.token;
        final sourcePort = await solo.loadSource('fixture', fixture!.path);
        final probe = SpiderClient(sourcePort);

        final sites = await probe.siteList();
        expect(sites, isNotNull);
        expect(sites!.map((s) => s.key).toList(), [
          'nodejs_baseset',
          'nodejs_fixture',
          'nodejs_dynamic',
        ]);
        expect(sites.first.name, '配置');
        expect(sites.last.enabled, isFalse);

        final client = HttpClient();
        Future<void> emit(Map<String, dynamic> body) async {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:$sourcePort/website/debug/message'),
          );
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
          final response = await request.close();
          await response.drain<void>();
          expect(response.statusCode, 200);
        }

        await emit({
          'action': 'toast',
          'opt': {'message': '夸克登录状态失效，请前往【配置】站源重新扫码'},
        });
        await emit({
          'action': 'openInternalWebview',
          'opt': {'url': 'http://127.0.0.1:$sourcePort/website'},
        });
        client.close(force: true);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(toasts, ['夸克登录状态失效，请前往【配置】站源重新扫码']);
        expect(opened.map((u) => u.toString()).toList(), [
          'http://127.0.0.1:$sourcePort/website',
        ]);
      } finally {
        await solo.stop();
        await bridge.stop();
      }
    });
  }, skip: ready ? false : '缺少 assets/runtime/node，先跑 tool/sync_runtime.sh');

  // 离线守护：Node 18 默认关闭 Happy Eyeballs，IPv6 优先但不可达时，
  // 猫源配置面板的「源仓库」拉 sources/index.json 会卡满 axios 20s 超时并报 502。
  // 桌面与 Android 共用同一份 workerCode，两端都不能漏掉这个设置。
  test('桌面与 Android 的猫源宿主 worker 都开启双栈自动选择', () {
    final scripts = [
      File(p.join(Directory.current.path, 'assets', 'runtime', 'node', 'cat_host.js')),
      File(p.join(
        Directory.current.path,
        'android',
        'app',
        'src',
        'main',
        'assets',
        'cat_host.js',
      )),
    ];
    final workerCode = scripts.first.readAsStringSync().split('const workerCode = String.raw`')[1];
    expect(workerCode, isNotNull);
    expect(
      workerCode.split('`;')[0],
      contains("net.setDefaultAutoSelectFamily(true)"),
    );
    for (final script in scripts.skip(1)) {
      expect(script.readAsStringSync(), scripts.first.readAsStringSync());
    }
  });
}
