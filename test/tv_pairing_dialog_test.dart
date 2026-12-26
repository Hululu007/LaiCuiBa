// TV友好功能弹框：接收配置 / 发送到其他设备 / 扫码输入。
// 使用注入的假服务/发送器做界面接线断言，真实 HTTP 由 tv_lan_pairing_test.dart 覆盖。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tv_lan_pairing.dart';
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
  await tester.pumpAndSettle();
  return store;
}

void main() {
  testWidgets('接收配置显示二维码，收到手机发来的配置后写入本机', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/?t=token123&m=receive'),
    );
    final store = await _pumpDialogHarness(
      tester,
      onOpen: (context, store) => showTvReceiveDialog(
        context: context,
        store: store,
        mode: TvLanMode.receive,
        server: fake,
      ),
    );

    expect(
      find.text('http://192.168.1.8:4321/?t=token123&m=receive'),
      findsOneWidget,
    );
    expect(find.text('等待其他设备发送…'), findsOneWidget);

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

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(fake.stopped, isTrue);
  });

  testWidgets('扫码输入显示二维码并列出手机发来的文字', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/?t=token123&m=input'),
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

  testWidgets('发送到其他设备：粘贴配对地址并选择类别后发送', (tester) async {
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
      '192.168.1.8:4321/?t=token123&m=receive',
    );
    await tester.tap(find.byKey(const Key('tv_send_category:history')));
    await tester.tap(find.byKey(const Key('tv_send_submit')));
    await tester.pumpAndSettle();

    expect(sentUri?.queryParameters['t'], 'token123');
    expect(sentCategories?.contains('history'), isFalse);
    expect(sentCategories?.contains('favorites'), isTrue);
    expect(sentBundle?['favorites'], hasLength(1));
    expect(find.textContaining('已发送'), findsOneWidget);
  });

  testWidgets('扫码控制显示镜像二维码与地址，关闭即停服', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/?t=token123&m=control'),
    );
    await _pumpDialogHarness(
      tester,
      onOpen: (context, store) => showTvControlDialog(
        context: context,
        store: store,
        server: fake,
      ),
    );

    expect(find.text('扫码控制'), findsWidgets);
    expect(
      find.text('http://192.168.1.8:4321/?t=token123&m=control'),
      findsOneWidget,
    );
    expect(find.text('手机扫码后即可看到电视画面并操作'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(fake.stopped, isTrue);
  });

  testWidgets('网页端显示浏览器二维码与地址，关闭即停服', (tester) async {
    final fake = _FakeTvLanServer(
      Uri.parse('http://192.168.1.8:4321/?t=token123&m=web'),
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
      find.text('http://192.168.1.8:4321/?t=token123&m=web'),
      findsOneWidget,
    );
    expect(find.text('在电脑浏览器打开地址，浏览收藏并播放'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(fake.stopped, isTrue);
  });
}
