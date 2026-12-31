// 猫源配置面板与 App 的双向同步：动态站点发现 + messageToDart 回调。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/cat_message_bridge.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SpiderClient.siteList', () {
    test('reads runtime sites from the panel, keeping 「配置」 and dropping webpage',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'code': 0,
          'data': [
            {
              'key': 'nodejs_baseset',
              'name': '设置',
              'type': 3,
              'api': '/spider/baseset/3',
              'enable': true,
            },
            {
              'key': 'nodejs_webpage',
              'name': '网页入口',
              'type': 7,
              'enable': true,
            },
            {
              'key': 'nodejs_123ypzysq',
              'name': '123社区',
              'type': 3,
              'api': '/spider/123ypzysq/3',
              'enable': true,
            },
            {
              'key': 'girigiri',
              'name': '爱动漫',
              'type': 3,
              'enable': false,
            },
          ],
        }));
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final sites = await SpiderClient(server.port).siteList();
      expect(sites, isNotNull);
      expect(sites!.map((s) => s.key).toList(), [
        'nodejs_baseset',
        'nodejs_123ypzysq',
        'nodejs_girigiri',
      ]);
      expect(sites.first.name, '配置');
      expect(sites.first.enabled, isTrue);
      expect(sites[1].name, '123社区');
      expect(sites[1].type, '3');
      expect(sites[1].api, 'nodejs_123ypzysq');
      expect(sites[1].enabled, isTrue);
      expect(sites.last.enabled, isFalse);
    });

    test('returns null when the panel route is missing or auth-protected',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      expect(await SpiderClient(server.port).siteList(), isNull);
    });

    test('keeps the 「配置」 entry even when the panel has no other sites',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'code': 0,
          'data': [
            {'key': 'nodejs_baseset', 'name': '配置', 'type': 3},
            {'key': 'nodejs_webpage', 'name': '网页入口', 'type': 7},
          ],
        }));
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final sites = await SpiderClient(server.port).siteList();
      expect(sites, isNotNull);
      expect(sites!.map((s) => s.key).toList(), ['nodejs_baseset']);
      expect(sites.single.name, '配置');
    });

    test('merges the full-config sites when the panel was never saved',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        final path = request.uri.path;
        if (path == '/website/sites/list') {
          request.response.write(jsonEncode({'code': 0, 'data': []}));
        } else if (path == '/full-config') {
          request.response.write(jsonEncode({
            'video': {
              'sites': [
                {
                  'key': 'nodejs_douban',
                  'name': '「荐」豆瓣',
                  'type': 3,
                  'api': '/spider/douban/3',
                },
                {
                  'key': 'nodejs_baseset',
                  'name': '「设」配置',
                  'type': 3,
                  'api': '/spider/baseset/3',
                },
                {'key': 'nodejs_webpage', 'name': '网页入口', 'type': 7},
              ],
            },
          }));
        } else if (path == '/website/local-js/list') {
          request.response.write(jsonEncode({
            'code': 0,
            'data': {'files': []},
          }));
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final sites = await SpiderClient(server.port).siteList();
      expect(sites, isNotNull);
      expect(
        sites!.map((s) => s.key).toList(),
        ['nodejs_baseset', 'nodejs_douban'],
      );
      expect(sites.every((s) => s.enabled), isTrue);
      expect(sites.first.name, '配置');
      expect(sites.last.name, '「荐」豆瓣');
    });

    test('saved rows override names and enable flags, then declared sites follow',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        final path = request.uri.path;
        if (path == '/website/sites/list') {
          request.response.write(jsonEncode({
            'code': 0,
            'data': [
              {'key': 'nodejs_baseset', 'name': '配置', 'enable': true},
              {'key': 'nodejs_douban', 'name': '我的豆瓣', 'enable': false},
            ],
          }));
        } else if (path == '/full-config') {
          request.response.write(jsonEncode({
            'video': {
              'sites': [
                {'key': 'nodejs_douban', 'name': '「荐」豆瓣', 'type': 3},
                {'key': 'nodejs_baseset', 'name': '「设」配置', 'type': 3},
                {'key': 'nodejs_wanou', 'name': '「盘」玩偶', 'type': 3},
                {'key': 'nodejs_webpage', 'name': '网页入口', 'type': 7},
              ],
            },
          }));
        } else if (path == '/website/local-js/list') {
          request.response.write(jsonEncode({
            'code': 0,
            'data': {
              'files': [
                {
                  'name': 'demo.js',
                  'sourceKey': 'demo',
                  'sourceType': 3,
                  'sourceName': '演示源',
                },
              ],
            },
          }));
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final sites = await SpiderClient(server.port).siteList();
      expect(sites, isNotNull);
      expect(
        sites!.map((s) => s.key).toList(),
        ['nodejs_baseset', 'nodejs_douban', 'nodejs_wanou', 'nodejs_demo'],
      );
      expect(
        sites.map((s) => s.name).toList(),
        ['配置', '我的豆瓣', '「盘」玩偶', '演示源'],
      );
      expect(
        sites.map((s) => s.enabled).toList(),
        [true, false, true, true],
      );
      expect(sites.last.type, '3');
    });

    test('keeps the saved rows when the bundle has no full-config route',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/website/sites/list') {
          request.response.write(jsonEncode({
            'code': 0,
            'data': [
              {
                'key': 'nodejs_123ypzysq',
                'name': '123社区',
                'type': 3,
                'enable': true,
              },
            ],
          }));
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final sites = await SpiderClient(server.port).siteList();
      expect(sites, isNotNull);
      expect(sites!.map((s) => s.key).toList(), ['nodejs_123ypzysq']);
      expect(sites.single.name, '123社区');
      expect(sites.single.enabled, isTrue);
    });
  });

  group('CatMessageBridge', () {
    test('forwards toast and openInternalWebview from the worker bridge',
        () async {
      final toasts = <String>[];
      final urls = <Uri>[];
      final bridge = CatMessageBridge(
        token: 'secret-token',
        onToast: toasts.add,
        onOpenWebview: urls.add,
      );
      final port = await bridge.start();
      addTearDown(bridge.stop);

      Future<int> post(Map<String, dynamic> body, {String? token}) async {
        final client = HttpClient();
        try {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:$port/msg'),
          );
          if (token != null) request.headers.set('x-token', token);
          request.add(utf8.encode(jsonEncode(body)));
          final response = await request.close();
          await response.drain<void>();
          return response.statusCode;
        } finally {
          client.close(force: true);
        }
      }

      expect(
        await post({
          'action': 'toast',
          'opt': {'message': '夸克登录状态失效，请前往【配置】站源重新扫码'},
        }, token: 'secret-token'),
        200,
      );
      expect(
        await post({
          'action': 'openInternalWebview',
          'opt': {'url': 'http://127.0.0.1:2333/website'},
        }, token: 'secret-token'),
        200,
      );
      // 错误口令、非 http 地址、未知动作一律不转发。
      expect(
        await post({
          'action': 'toast',
          'opt': {'message': 'spoofed'},
        }, token: 'wrong'),
        403,
      );
      expect(
        await post({
          'action': 'openInternalWebview',
          'opt': {'url': 'javascript:alert(1)'},
        }, token: 'secret-token'),
        200,
      );
      expect(
        await post({'action': 'unknown', 'opt': {}}, token: 'secret-token'),
        200,
      );

      expect(toasts, ['夸克登录状态失效，请前往【配置】站源重新扫码']);
      expect(urls.map((u) => u.toString()).toList(), [
        'http://127.0.0.1:2333/website',
      ]);
    });

    test('generates a token when none is provided so Android can share it',
        () async {
      final bridge = CatMessageBridge();
      final port = await bridge.start();
      addTearDown(bridge.stop);

      expect(port, greaterThan(0));
      expect(bridge.token, isNotNull);
      expect(bridge.token!.length, 32);
      expect(await bridge.start(), port);
      expect(bridge.token!.length, 32);
    });

    test('treats an empty token as no token and rejects forged requests',
        () async {
      final toasts = <String>[];
      final bridge = CatMessageBridge(token: '', onToast: toasts.add);
      final port = await bridge.start();
      addTearDown(bridge.stop);
      expect(bridge.token, isNotNull);
      expect(bridge.token!.trim(), isNotEmpty);
      expect(bridge.token!.length, 32);

      Future<int> postWithoutToken() async {
        final client = HttpClient();
        try {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:$port/msg'),
          );
          request.add(utf8.encode(jsonEncode({
            'action': 'toast',
            'opt': {'message': 'spoofed'},
          })));
          final response = await request.close();
          await response.drain<void>();
          return response.statusCode;
        } finally {
          client.close(force: true);
        }
      }

      expect(await postWithoutToken(), 403);
      // Even if the token is somehow cleared after start, an empty password
      // must never authenticate a request.
      bridge.token = '';
      expect(await postWithoutToken(), 403);
      expect(toasts, isEmpty);

      final blank = CatMessageBridge(token: '   ');
      await blank.start();
      addTearDown(blank.stop);
      expect(blank.token!.trim(), isNotEmpty);
      expect(blank.token!.length, 32);
    });
  });

  group('AppStore / CatPanelSession', () {
    test('syncCatPanelSites replaces static sites with the panel list',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
        homeSite: 'nodejs_myquark',
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(
        sites: [
          const SiteInfo(key: 'nodejs_123ypzysq', name: '123社区', type: '3'),
          const SiteInfo(key: 'nodejs_girigiri', name: '爱动漫', type: '3'),
        ],
      );

      final count = await store.syncCatPanelSites(source);
      expect(count, 2);
      final updated = store.sources.singleWhere((s) => s.id == 'douer');
      expect(updated.sites.map((s) => s.name).toList(), ['123社区', '爱动漫']);
      expect(updated.homeSite, 'nodejs_123ypzysq');
    });

    test('spiderCatalogue refills wiped sites from the panel before loading',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
      );
      await store.addSource(source);
      await store.selectSource('douer');
      store.spider = _FakeRuntimeSession(
        sites: const [SiteInfo(key: 'nodejs_dmbus', name: '动漫巴士', type: '3')],
      );

      final feed = await store.spiderCatalogue();

      expect(
        store.sources
            .singleWhere((s) => s.id == 'douer')
            .sites
            .map((s) => s.key)
            .toList(),
        ['nodejs_dmbus'],
      );
      expect(feed, isNotNull);
      expect(feed!.siteName, '动漫巴士');
      expect(feed.error, isNull);
    });

    test('syncIfNeeded consumes the pending panel flag once', () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(
        sites: const [SiteInfo(key: 'nodejs_dmbus', name: '动漫巴士', type: '3')],
      );

      expect(await store.catPanelSession.syncIfNeeded(store), 0);
      store.catPanelSession.markOpened('douer');
      expect(await store.catPanelSession.syncIfNeeded(store), 1);
      expect(
        store.sources.singleWhere((s) => s.id == 'douer').sites.single.key,
        'nodejs_dmbus',
      );
      expect(store.catPanelSession.pendingSourceId, isNull);
    });

    test('reloadAfterRestore force-reloads the source then resyncs sites',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
      );
      await store.addSource(source);
      await store.selectSource('douer');
      final fake = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_restored', name: '恢复后的站点', type: '3'),
        ],
      );
      store.spider = fake;
      store.catPanelSession.reportPanelAuthStatus(
        enabled: true,
        authenticated: false,
      );
      store.catPanelSession.reportPanelLoginRequired();

      expect(await store.catPanelSession.reloadAfterRestore(store), isTrue);
      expect(fake.ensureLoadedForces.first, isTrue,
          reason: '恢复备份后必须卸载重载当前猫源，原版要求重启服务才生效');
      expect(store.catPanelSession.pendingSourceId, isNull);
      expect(store.catPanelSession.lastError, isNull);
      expect(store.catPanelSession.panelAuthEnabled, isNull,
          reason: '恢复后的备份可能带另一套密码配置，需要重新探测');
      expect(store.catPanelSession.panelLoginRequired, isFalse);
      expect(
        store.sources
            .singleWhere((s) => s.id == 'douer')
            .sites
            .map((s) => s.key)
            .toList(),
        ['nodejs_restored'],
      );
    });

    test('syncIfNeeded coalesces overlapping runs into one sync', () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
      );
      await store.addSource(source);
      final gate = Completer<void>();
      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_dmbus', name: '动漫巴士', type: '3'),
        ],
        gate: gate.future,
      );
      store.catPanelSession.markOpened('douer');

      final first = store.catPanelSession.syncIfNeeded(store);
      final second = store.catPanelSession.syncIfNeeded(store);
      expect(identical(first, second), isTrue,
          reason: '并发触发应共享同一次同步');
      gate.complete();
      expect(await first, 1);
      expect(await second, 1);
      expect(store.catPanelSession.pendingSourceId, isNull);
    });

    test('syncCatPanelSites keeps local disables but honours panel disables',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_local_off', name: '本地禁用', enabled: false),
          SiteInfo(key: 'nodejs_panel_off', name: '面板禁用'),
        ],
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_local_off', name: '本地禁用', type: '3'),
          SiteInfo(key: 'nodejs_panel_off', name: '面板禁用', type: '3'),
        ],
        disabledKeys: {'nodejs_panel_off'},
      );

      expect(await store.syncCatPanelSites(source), 2);
      final updated = store.sources.singleWhere((s) => s.id == 'douer');
      expect(
        updated.sites.firstWhere((s) => s.key == 'nodejs_local_off').enabled,
        isFalse,
      );
      expect(
        updated.sites.firstWhere((s) => s.key == 'nodejs_panel_off').enabled,
        isFalse,
      );
    });

    test('a panel with no content sites clears sites and homeSite', () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
        homeSite: 'nodejs_myquark',
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(sites: const []);

      final count = await store.syncCatPanelSites(source);
      expect(count, 0, reason: '空清单也是面板给出的有效答案，不能返回 null 回退静态列表');
      final updated = store.sources.singleWhere((s) => s.id == 'douer');
      expect(updated.sites, isEmpty);
      expect(updated.homeSite, isEmpty);
    });

    test('returns null when the runtime exposes no site list', () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(sites: const [], unavailable: true);

      expect(await store.syncCatPanelSites(source), isNull);
      expect(
        store.sources.singleWhere((s) => s.id == 'douer').sites.single.key,
        'nodejs_myquark',
      );
    });

    test('homeSite fallback never picks a site that is disabled in merged list',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_local_off', name: '本地禁用', enabled: false),
        ],
        homeSite: 'nodejs_gone',
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_local_off', name: '本地禁用', type: '3'),
          SiteInfo(key: 'nodejs_ok', name: '可用站点', type: '3'),
        ],
      );

      expect(await store.syncCatPanelSites(source), 2);
      final updated = store.sources.singleWhere((s) => s.id == 'douer');
      expect(updated.homeSite, 'nodejs_ok');

      // All sites disabled -> clear the field instead of pointing at a disabled one.
      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_local_off', name: '本地禁用', type: '3'),
        ],
      );
      await store.syncCatPanelSites(
        store.sources.singleWhere((s) => s.id == 'douer'),
      );
      final allOff = store.sources.singleWhere((s) => s.id == 'douer');
      expect(allOff.homeSite, isEmpty);
    });

    test('syncIfNeeded keeps pending flag on failure or exception and retries',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
      );
      await store.addSource(source);
      store.catPanelSession.markOpened('douer');

      store.spider = _FakeRuntimeSession(sites: const [], unavailable: true);
      expect(await store.catPanelSession.syncIfNeeded(store), 0);
      expect(store.catPanelSession.pendingSourceId, 'douer');

      store.spider = _FakeRuntimeSession(sites: const [], throwOnResolve: true);
      expect(await store.catPanelSession.syncIfNeeded(store), 0);
      expect(store.catPanelSession.pendingSourceId, 'douer');

      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_dmbus', name: '动漫巴士', type: '3'),
        ],
      );
      expect(await store.catPanelSession.syncIfNeeded(store), 1);
      expect(store.catPanelSession.pendingSourceId, isNull);
      expect(
        store.sources.singleWhere((s) => s.id == 'douer').sites.single.key,
        'nodejs_dmbus',
      );
    });

    test('syncCatPanelSites preserves 「配置」 as a selectable platform',
        () async {
      final store = await AppStore.load();
      const source = SourceInfo(
        id: 'douer',
        type: 'cat',
        name: '豆儿猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [
          SiteInfo(key: 'nodejs_myquark', name: '「盘」夸克', type: '3'),
        ],
        homeSite: 'nodejs_myquark',
      );
      await store.addSource(source);
      store.spider = _FakeRuntimeSession(
        sites: const [
          SiteInfo(key: 'nodejs_baseset', name: '配置', type: '3'),
          SiteInfo(key: 'nodejs_123ypzysq', name: '123社区', type: '3'),
        ],
      );

      expect(await store.syncCatPanelSites(source), 2);
      final updated = store.sources.singleWhere((s) => s.id == 'douer');
      expect(updated.sites.map((s) => s.key).toList(), [
        'nodejs_baseset',
        'nodejs_123ypzysq',
      ]);
      // 旧首页站点被同步移除后，兜底选内容站点而不是排在首位的「配置」。
      expect(updated.homeSite, 'nodejs_123ypzysq');
      // 「配置」是可选平台，但不是内容站点：不进入搜索与站点计数。
      expect(updated.platformSites.map((s) => s.key).toList(), [
        'nodejs_baseset',
        'nodejs_123ypzysq',
      ]);
      expect(updated.searchableSites.map((s) => s.key).toList(), [
        'nodejs_123ypzysq',
      ]);
      await store.selectSource('douer');
      expect(store.activeSites.map((s) => s.key).toList(), [
        'nodejs_baseset',
        'nodejs_123ypzysq',
      ]);
      expect(store.homeSite?.key, 'nodejs_123ypzysq');
      expect(store.sitesForSelection({'douer'}).map((s) => s.key).toList(), [
        'nodejs_123ypzysq',
      ]);
      expect(
        store.sitesForSearch({'douer'}, mode: 'tvbox').map((s) => s.key),
        ['nodejs_123ypzysq'],
      );
      // 与原版一致：「配置」可以像其他平台一样被选中作为首页。
      await store.selectHomeSite('nodejs_baseset');
      expect(store.homeSite?.key, 'nodejs_baseset');
    });

    test('a source with only 「配置」 enabled has no implicit home site',
        () async {
      final store = await AppStore.load();
      await store.addSource(const SourceInfo(
        id: 'config-only',
        type: 'cat',
        name: '只有配置',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [SiteInfo(key: 'nodejs_baseset', name: kCatConfigSiteName, type: '3')],
      ));
      await store.selectSource('config-only');

      expect(store.homeSite, isNull);
      expect(store.activeSites.single.key, 'nodejs_baseset');
      expect(store.sitesForSelection(null), isEmpty);

      // 显式选择「配置」作为首页时才生效。
      await store.selectHomeSite('nodejs_baseset');
      expect(store.homeSite?.key, 'nodejs_baseset');
    });

    test('restoreMissingCatConfigSites adds 「配置」 once to legacy cat sources',
        () async {
      final store = await AppStore.load();
      await store.addSource(const SourceInfo(
        id: 'cat-legacy',
        type: 'cat',
        name: '旧导入猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [SiteInfo(key: 'nodejs_dmbus', name: '动漫巴士', type: '3')],
        homeSite: 'nodejs_dmbus',
      ));
      await store.addSource(const SourceInfo(
        id: 'tvbox-plain',
        type: 'tvbox',
        name: '普通源',
        url: 'https://example.invalid/config.json',
        sites: [SiteInfo(key: 'cms_a', name: '甲')],
      ));
      // 非 cat 的 bundle 地址源与还没有站点清单的地址源不归这次迁移管。
      await store.addSource(const SourceInfo(
        id: 'js-bundle',
        type: 'js',
        name: '脚本 bundle 源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
        sites: [SiteInfo(key: 'nodejs_other', name: '别的站', type: '3')],
      ));
      await store.addSource(const SourceInfo(
        id: 'cat-empty',
        type: 'cat',
        name: '待拉取猫源',
        url: 'https://gh-proxy.org/raw.githubusercontent.com/woleigedouer/CatPawOpen/main/dist/index.js.md5',
      ));

      expect(await store.restoreMissingCatConfigSites(), 1);
      final cat = store.sources.singleWhere((s) => s.id == 'cat-legacy');
      expect(cat.sites.first.key, 'nodejs_baseset');
      expect(cat.sites.first.name, kCatConfigSiteName);
      expect(cat.homeSite, 'nodejs_dmbus');
      expect(cat.searchableSites.map((s) => s.key).toList(), ['nodejs_dmbus']);
      expect(cat.platformSites.map((s) => s.key).toList(), [
        'nodejs_baseset',
        'nodejs_dmbus',
      ]);
      expect(
        store.sources.singleWhere((s) => s.id == 'tvbox-plain').sites.length,
        1,
      );
      expect(
        store.sources
            .singleWhere((s) => s.id == 'js-bundle')
            .sites
            .map((s) => s.key),
        ['nodejs_other'],
      );
      expect(
        store.sources.singleWhere((s) => s.id == 'cat-empty').sites,
        isEmpty,
      );
      // One-time marker: a second launch must not duplicate the entry.
      expect(await store.restoreMissingCatConfigSites(), 0);
      final reloaded = await AppStore.load();
      expect(
        reloaded.sources.singleWhere((s) => s.id == 'cat-legacy').sites.first.key,
        'nodejs_baseset',
      );
    });
  });
}

class _FakeRuntimeSession extends SpiderSession {
  _FakeRuntimeSession({
    required this.sites,
    this.disabledKeys = const {},
    this.unavailable = false,
    this.throwOnResolve = false,
    this.gate,
  }) : super(nodePath: '', hostScript: '', bundleRoot: Directory.systemTemp);

  final List<SiteInfo> sites;
  final Set<String> disabledKeys;
  final bool unavailable;
  final bool throwOnResolve;
  final Future<void>? gate;
  final List<bool> ensureLoadedForces = <bool>[];

  @override
  Future<bool> ensureLoaded({
    required String id,
    required String md5Url,
    bool force = false,
  }) async {
    ensureLoadedForces.add(force);
    return true;
  }

  @override
  Future<List<SiteInfo>?> resolveRuntimeSites() async {
    final wait = gate;
    if (wait != null) await wait;
    if (throwOnResolve) throw StateError('panel sites failed');
    if (unavailable) return null;
    return sites
        .map((s) => disabledKeys.contains(s.key)
            ? s.copyWith(enabled: false)
            : s)
        .toList(growable: false);
  }

  @override
  Future<List<SpiderClass>?> home({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
  }) async => const [];

  @override
  Future<SpiderList> category({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
    required String tid,
    String page = '1',
    Map<String, String> filters = const {},
  }) async => const SpiderList(items: [], page: 1, pageCount: 1, total: 0);
}
