import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/cat_message_bridge.dart';
import 'package:lai_cui_ba/services/cat_panel.dart';
import 'package:lai_cui_ba/services/cat_panel_session.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/cat_panel_launcher.dart';
import 'package:lai_cui_ba/ui/widgets/cat_netdisk_login_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('地址生成', () {
    test('catPanelUri 支持局域网 host', () {
      expect(
        catPanelUri(63313, host: '192.168.1.20').toString(),
        'http://192.168.1.20:63313/website',
      );
      expect(catPanelUri(null, host: '192.168.1.20'), isNull);
    });

    test('catPanelLanUri 用首个私有 IPv4，无私有地址时退回 loopback', () async {
      final loopback = Uri.parse('http://127.0.0.1:63313/website');
      expect(
        (await catPanelLanUri(
          loopback,
          addresses: () async => ['192.168.0.8', '10.0.0.2'],
        )).toString(),
        'http://192.168.0.8:63313/website',
      );
      // 公网、链路本地与非法项不能进二维码；172.16/12 的私有段照常认。
      expect(
        (await catPanelLanUri(
          loopback,
          addresses: () async => [
            '1.2.3.4',
            '169.254.10.2',
            '172.20.1.5',
            'not-an-ip',
          ],
        )).toString(),
        'http://172.20.1.5:63313/website',
      );
      // 172.32 已不在 172.16/12 私有段内。
      expect(
        (await catPanelLanUri(
          loopback,
          addresses: () async => ['172.32.0.9'],
        )).toString(),
        loopback.toString(),
      );
      expect(
        (await catPanelLanUri(
          loopback,
          addresses: () async => const [],
        )).toString(),
        loopback.toString(),
      );
      expect(
        await catPanelLanUri(null, addresses: () async => ['1.2.3.4']),
        isNull,
      );
    });
  });

  group('统一入口', () {
    testWidgets('preferInApp 走应用内打开并打同步标记', (tester) async {
      Uri? openedInApp;
      final store = await _demoStore();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  openCatPanel(
                    context,
                    store: store,
                    preferInApp: true,
                    proxyStarter: (_) async =>
                        Uri.parse('http://127.0.0.1:2334/website'),
                    inAppOpener: (_, uri) async {
                      openedInApp = uri;
                    },
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(openedInApp.toString(), 'http://127.0.0.1:2334/website');
      expect(store.catPanelSession.pendingSourceId, 'demo-cat');
    });
  });

  group('猫源网盘登录弹窗', () {
    test('识别猫源 bundle 的登录失效 toast', () {
      expect(isCatNetdiskLoginMessage('夸克登录状态失效，请前往【配置】站源重新扫码'), isTrue);
      expect(isCatNetdiskLoginMessage('UC Cookie 可能已失效，请前往【配置】站源重新扫码'), isTrue);
      expect(isCatNetdiskLoginMessage('115盘登录失败，请前往【配置】站源进行配置'), isTrue);
      expect(isCatNetdiskLoginMessage('站点列表同步完成'), isFalse);
    });

    testWidgets('三按钮与原版一致，重试会关闭弹窗并回调', (tester) async {
      var opened = 0;
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showCatNetdiskLoginDialog(
                    context: context,
                    message: '夸克登录状态失效，请前往【配置】站源重新扫码',
                    onOpenPanel: () async => opened++,
                    onRetry: () => retried++,
                  ),
                ),
                child: const Text('触发'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('触发'));
      await tester.pumpAndSettle();

      expect(find.text('猫源网盘登录'), findsOneWidget);
      expect(find.text('夸克登录状态失效，请前往【配置】站源重新扫码'), findsOneWidget);
      expect(find.textContaining('部分网盘需填写 Cookie'), findsOneWidget);
      expect(find.text('打开网盘登录网页'), findsOneWidget);
      expect(find.text('已登录，重试播放'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('打开网盘登录网页'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('猫源网盘登录'), findsOneWidget);

      await tester.tap(find.text('已登录，重试播放'));
      await tester.pumpAndSettle();
      expect(retried, 1);
      expect(find.text('猫源网盘登录'), findsNothing);
    });
  });

  group('面板消息桥与 /play 状态', () {
    test('openInternalWebview 经统一入口转发，不再绕过代理与同步标记', () async {
      // Flutter test binding stubs HttpClient with HTTP 400; allow loopback.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      final received = <Uri>[];
      final session = CatPanelSession();
      session.onOpenPanelRequest = received.add;
      final bridge = CatMessageBridge(token: 'demo-token', session: session);
      final port = await bridge.start();
      addTearDown(bridge.stop);
      final client = HttpClient();
      addTearDown(client.close);
      final request = await client.postUrl(
        Uri.parse('http://127.0.0.1:$port/msg'),
      );
      request.headers.set('x-token', 'demo-token');
      request.headers.contentType = ContentType.json;
      request.add(
        utf8.encode(
          jsonEncode({
            'action': 'openInternalWebview',
            'opt': {'url': 'http://127.0.0.1:1234/website'},
          }),
        ),
      );
      final response = await request.close();
      await response.drain<void>();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(received, <Uri>[Uri.parse('http://127.0.0.1:1234/website')]);
    });

    test('playTarget 把 HTTP 401 透出给调用方', () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 401;
        req.response.headers.contentType = ContentType.json;
        req.response.add(
          utf8.encode(
            jsonEncode({'statusCode': 401, 'message': 'unauthorized'}),
          ),
        );
        await req.response.close();
      });
      final httpClient = HttpClient();
      addTearDown(httpClient.close);
      final client = SpiderClient(server.port, client: httpClient);
      int? status;
      final target = await client.playTarget(
        'quanpansou',
        '3',
        'demo*credential',
        onStatus: (code, _) => status = code,
      );
      expect(target, isNull);
      expect(status, 401);
    });

    test('playTarget 在 401 空响应体时仍透出状态码', () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 401;
        await req.response.close();
      });
      final httpClient = HttpClient();
      addTearDown(httpClient.close);
      final client = SpiderClient(server.port, client: httpClient);
      int? status;
      Map<String, dynamic>? body;
      final target = await client.playTarget(
        'quanpansou',
        '3',
        'demo*credential',
        onStatus: (code, result) {
          status = code;
          body = result;
        },
      );
      expect(target, isNull);
      expect(status, 401);
      expect(body, isEmpty);
    });
  });
}

Future<AppStore> _demoStore() async {
  final store = await AppStore.load();
  const source = SourceInfo(
    id: 'demo-cat',
    type: 'cat',
    name: '演示猫源',
    url: 'https://example.com/demo/index.js.md5',
  );
  await store.addSource(source);
  store.spider = _StubSpider();
  return store;
}

class _StubSpider extends SpiderSession {
  _StubSpider()
    : super(nodePath: '', hostScript: '', bundleRoot: Directory.systemTemp);

  @override
  int? get sourcePort => 2333;

  @override
  String? get loadedId => 'demo-cat';

  @override
  Future<bool> ensureLoaded({
    required String id,
    required String md5Url,
    bool force = false,
  }) async => true;
}
