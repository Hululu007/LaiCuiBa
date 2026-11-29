import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _openPlayback(WidgetTester tester) async {
  await tester.tap(find.text('设置').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('播放'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('播放 → 字幕 → 字幕网站三级可达，逐级返回不跳级', (tester) async {
    await _pumpApp(tester);
    await _openPlayback(tester);

    // 入口行被 53a6acb 误删后，这两行在播放页完全消失。
    expect(find.text('字幕'), findsOneWidget);
    await tester.ensureVisible(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();

    expect(find.text('默认字幕'), findsOneWidget);
    await tester.ensureVisible(find.text('字幕网站'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕网站'));
    await tester.pumpAndSettle();

    expect(find.text('添加字幕网站'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认字幕'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认倍速'), findsOneWidget);
  });

  testWidgets('数据与存储 → 下载管理说明可达，逐级返回', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据与存储'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('下载管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载管理'));
    await tester.pumpAndSettle();

    expect(find.text('交给下载工具'), findsOneWidget);
    expect(find.textContaining('不内置下载器'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('清除图片缓存'), findsOneWidget);
  });

  testWidgets('播放 → 弹幕 → 弹幕源三级可达，逐级返回不跳级', (tester) async {
    await _pumpApp(tester);
    await _openPlayback(tester);

    expect(find.text('弹幕'), findsOneWidget);
    await tester.ensureVisible(find.text('弹幕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('弹幕'));
    await tester.pumpAndSettle();

    expect(find.text('屏蔽顶部弹幕'), findsOneWidget);
    await tester.ensureVisible(find.text('弹幕源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('弹幕源'));
    await tester.pumpAndSettle();

    expect(find.text('添加弹幕源'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('屏蔽顶部弹幕'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认倍速'), findsOneWidget);
  });
}
