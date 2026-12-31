import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/cat_panel_qr_card.dart';

/// 首页猫源「配置」二维码卡片：二维码与复制地址必须是局域网 host + 代理端口，
/// 这样同 Wi-Fi 设备扫码才能连上（猫源运行时本身只监听 127.0.0.1）。
void main() {
  testWidgets('二维码与复制地址使用代理端口和局域网地址', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    const source = SourceInfo(
      id: 'demo-cat',
      type: 'cat',
      name: '演示猫源',
      url: 'https://example.com/demo/index.js.md5',
    );
    await store.addSource(source);
    store.spider = _StubSpider();

    int? proxiedPort;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatPanelQrCard(
            store: store,
            lanResolver: (uri) async => uri?.replace(host: '192.168.1.9'),
            proxyStarter: (port) async {
              proxiedPort = port;
              return Uri.parse('http://127.0.0.1:3456/website');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(proxiedPort, 2333, reason: '二维码卡片应把猫源端口交给代理');
    expect(find.text('http://192.168.1.9:3456/website'), findsWidgets);
    expect(
      find.text('http://192.168.1.9:3456/website/danmu/setting'),
      findsOneWidget,
    );
    // 本机 loopback 地址不应出现在二维码卡片上。
    expect(find.textContaining('127.0.0.1:3456'), findsNothing);
  });
}

class _StubSpider extends SpiderSession {
  _StubSpider()
    : super(nodePath: '', hostScript: '', bundleRoot: Directory.systemTemp);

  @override
  int? get sourcePort => 2333;

  @override
  String? get loadedId => 'demo-cat';
}
