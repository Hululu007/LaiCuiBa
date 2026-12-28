// TV友好功能弹框：接收配置 / 发送到其他设备 / 扫码输入。
// 使用注入的假服务/发送器做界面接线断言，真实 HTTP 由 tv_lan_pairing_test.dart 覆盖。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/platform_info.dart'
    show debugPlatformOverride, LcbPlatform;
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tv_lan_host.dart';
import 'package:lai_cui_ba/services/tv_lan_pairing.dart';
import 'package:lai_cui_ba/ui/widgets/qr_scanner_page.dart'
    show LcbQrScanResult, debugQrScanOverride;
import 'package:lai_cui_ba/ui/widgets/tv_pairing_dialog.dart';

class _FakeTvLanServer extends TvLanPairingServer {
  _FakeTvLanServer(this.fixedUri) : super(deviceName: '测试电视');

  final Uri fixedUri;
  bool stopped = false;

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async =>
      fixedUri;

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

Future<AppStore> _pumpDialogHarness(
  WidgetTester tester, {
  required Future<void> Function(BuildContext context, AppStore store) onOpen,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => onOpen(context, store),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // 等待中状态行的 CupertinoActivityIndicator 持续动画，不能 settle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  return store;
}

void main() {
  testWidgets('接收配置按原版内容：二维码卡、标题、说明与本机地址状态行', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/sync?token=token123'),
    );
    final store = await _pumpDialogHarness(
      tester,
      settle: false,
      onOpen: (context, store) => showTvReceiveDialog(
        context: context,
        store: store,
        mode: TvLanMode.receive,
        server: fake,
      ),
    );

    // 原版：252 白卡包二维码，无地址行/信息分组/底部关闭按钮。
    expect(find.byKey(const Key('tv_receive_qr_card')), findsOneWidget);
    expect(find.byKey(const Key('tv_receive_qr')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('tv_receive_qr_card'))),
      const Size(252, 252),
    );
    expect(find.byKey(const Key('tv_pairing_url')), findsNothing);
    expect(find.text('关闭'), findsNothing);
    expect(find.text('用手机扫码同步'), findsOneWidget);
    expect(
      find.text(
        '在手机上打开本应用，进入 设置 › 同步配置 › 发送到其他设备，扫描这个二维码。'
        '两台设备需要连在同一个局域网。',
      ),
      findsOneWidget,
    );
    final heading = tester.widget<Text>(find.text('用手机扫码同步'));
    expect(heading.style?.fontSize, 22);
    expect(heading.style?.fontWeight, FontWeight.w700);
    expect(heading.textAlign, TextAlign.center);
    expect(find.text('本机地址 192.168.1.8，等待连接…'), findsOneWidget);

    // 点击空白处不关闭弹框，避免接收配置二维码服务被误停。
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    expect(find.byKey(const Key('tv_receive_qr_card')), findsOneWidget);
    expect(fake.stopped, isFalse);

    fake.onConfig?.call(
      {'favorites'},
      {
        'favorites': [
          const FavoriteEntry(
            key: 'src|site|a',
            sourceId: 'src',
            title: '手机收藏',
            poster: '',
            siteKey: 'site',
            vodId: 'a',
          ).toJson(),
        ],
      },
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('已同步 1 项内容：收藏'), findsOneWidget);
    expect(store.favorites.map((e) => e.title), contains('手机收藏'));

    await tester.tap(find.byKey(const Key('tv_receive_close')));
    await tester.pumpAndSettle();
    expect(fake.stopped, isTrue);
  });

  testWidgets('接收配置弹框：点空白不关闭，Esc/返回键可关闭并停服', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/sync?token=token123'),
    );
    await _pumpDialogHarness(
      tester,
      settle: false,
      onOpen: (context, store) => showTvReceiveDialog(
        context: context,
        store: store,
        mode: TvLanMode.receive,
        server: fake,
      ),
    );

    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    expect(find.byKey(const Key('tv_receive_qr_card')), findsOneWidget);
    expect(fake.stopped, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_receive_qr_card')), findsNothing);
    expect(fake.stopped, isTrue);

    // 系统返回键（Android/TV 遥控器返回）同样关闭弹框并停服。
    final second = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/sync?token=token456'),
    );
    await _pumpDialogHarness(
      tester,
      settle: false,
      onOpen: (context, store) => showTvReceiveDialog(
        context: context,
        store: store,
        mode: TvLanMode.receive,
        server: second,
      ),
    );
    expect(find.byKey(const Key('tv_receive_qr_card')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_receive_qr_card')), findsNothing);
    expect(second.stopped, isTrue);
  });

  testWidgets('扫码输入显示二维码并列出手机发来的文字', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/input?token=token123'),
    );
    await _pumpDialogHarness(
      tester,
      onOpen: (context, store) => showTvReceiveDialog(
        context: context,
        store: store,
        mode: TvLanMode.input,
        server: fake,
      ),
    );

    expect(find.text('扫码输入'), findsWidgets);
    fake.onInput?.call('在手机上打的中文');
    await tester.pumpAndSettle();
    expect(find.text('在手机上打的中文'), findsOneWidget);
  });

  testWidgets('发送到其他设备：粘贴地址后进入选择要同步的内容并发送', (tester) async {
    Uri? sentUri;
    Map<String, dynamic>? sentBundle;
    Set<String>? sentCategories;

    final store = await _pumpDialogHarness(
      tester,
      onOpen: (context, store) => showTvSendDialog(
        context: context,
        store: store,
        sender: (uri, bundle, categories) async {
          sentUri = uri;
          sentBundle = bundle;
          sentCategories = categories;
        },
      ),
    );
    await store.toggleFavorite(
      const FavoriteEntry(
        key: 'src|site|a',
        sourceId: 'src',
        title: '本机收藏',
        poster: '',
        siteKey: 'site',
        vodId: 'a',
      ),
    );

    await tester.enterText(
      find.byKey(const Key('tv_send_url')),
      'laicuiba-sync:http://192.168.1.8:4321/sync?token=token123',
    );
    await tester.tap(find.byKey(const Key('tv_send_next')));
    await tester.pumpAndSettle();

    // 原版「选择要同步的内容」：目标地址、7 项说明、默认开关与提示。
    expect(find.text('选择要同步的内容'), findsOneWidget);
    expect(find.text('发送到 192.168.1.8'), findsOneWidget);
    expect(find.text('资源'), findsOneWidget);
    expect(find.text('弹幕源'), findsOneWidget);
    expect(find.text('Trakt 追更'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('观看历史'), findsOneWidget);
    expect(find.text('组件'), findsOneWidget);
    expect(find.text('外观与播放设置'), findsOneWidget);
    expect(find.text('Emby 服务器与 TVBox 影视源 · 0 项'), findsOneWidget);
    expect(find.text('收藏夹与收藏的影视 · 1 项'), findsOneWidget);
    expect(find.text('主题、强调色、弹幕样式等 · 当前设置'), findsOneWidget);
    expect(
      find.text(
        '只会在对方设备上新增它没有的内容，不会删除或覆盖已有的资源。'
        '网盘凭据和 Emby 密码会在局域网内以明文传输，请只在信任的网络里使用。',
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byKey(const Key('tv_send_category:sources'))),
      const Size(526, 65),
    );

    // 收藏默认关闭，点开后再发送；观看历史保持默认关闭。
    await tester.tap(find.byKey(const Key('tv_send_category:favorites')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_send_submit')));
    await tester.pumpAndSettle();

    expect(sentUri?.queryParameters['token'], 'token123');
    expect(sentCategories?.contains('history'), isFalse);
    expect(sentCategories?.contains('settings'), isFalse);
    expect(sentCategories?.contains('favorites'), isTrue);
    expect(sentCategories?.contains('sources'), isTrue);
    expect(sentBundle?['favorites'], hasLength(1));
    expect(find.textContaining('已发送'), findsOneWidget);
  });

  testWidgets('发送到其他设备：手机端先扫码，扫到后直接进入选择要同步的内容', (tester) async {
    debugPlatformOverride = LcbPlatform.android;
    addTearDown(() => debugPlatformOverride = null);
    debugQrScanOverride = (context) async => const LcbQrScanResult.scanned(
      'laicuiba-sync:http://192.168.1.8:4321/sync?token=token123',
    );
    addTearDown(() => debugQrScanOverride = null);

    await _pumpDialogHarness(
      tester,
      onOpen: (context, store) =>
          showTvSendFlow(context: context, store: store),
    );

    expect(find.text('选择要同步的内容'), findsOneWidget);
    expect(find.text('发送到 192.168.1.8'), findsOneWidget);
    expect(find.byKey(const Key('tv_send_url')), findsNothing);
  });

  testWidgets('网页端二维码弹框关闭不停止服务，且没有停止服务按钮', (tester) async {
    addTearDown(TvLanHost.instance.stop);
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/web?token=token123'),
    );
    await _pumpDialogHarness(
      tester,
      onOpen: (context, store) => showTvWebDialog(
        context: context,
        store: store,
        server: fake,
      ),
    );

    expect(find.text('网页端'), findsWidgets);
    expect(
      find.text('laicuiba-sync:http://192.168.1.8:4321/web?token=token123'),
      findsOneWidget,
    );
    expect(find.text('服务已在后台运行，关闭弹框仍可浏览收藏'), findsOneWidget);
    expect(find.text('停止服务'), findsNothing);

    await tester.tap(find.text('关闭（后台继续）'));
    await tester.pumpAndSettle();
    expect(fake.stopped, isFalse);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isTrue);
  });
}
