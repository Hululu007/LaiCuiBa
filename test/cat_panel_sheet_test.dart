import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/cat_panel_qr_card.dart';

void main() {
  testWidgets('复制地址拿局域网地址，在应用里打开拿 loopback', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    final loopback = Uri.parse('http://127.0.0.1:2333/website');
    final lan = Uri.parse('http://192.168.1.9:2333/website');
    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    Uri? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                showCatPanelOpenSheet(
                  context,
                  store: store,
                  loopbackUri: loopback,
                  lanResolver: (_) async => lan,
                  inAppOpener: (_, uri) async {
                    opened = uri;
                  },
                ),
              ),
              child: const Text('配置'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('配置'));
    await tester.pumpAndSettle();

    expect(find.text('在应用里打开'), findsOneWidget);
    expect(find.text('用浏览器打开'), findsOneWidget);
    expect(find.text('复制地址'), findsOneWidget);
    expect(find.text(lan.toString()), findsWidgets);
    final buttonWidths = [
      for (final label in ['在应用里打开', '用浏览器打开', '复制地址'])
        tester
            .getSize(
              find.ancestor(
                of: find.text(label),
                matching: find.byType(ElevatedButton),
              ),
            )
            .width,
    ];
    expect(buttonWidths.toSet(), hasLength(1));
    expect(buttonWidths.first, greaterThan(300));

    await tester.tap(find.text('复制地址'));
    await tester.pumpAndSettle();
    expect(clipboard, lan.toString());

    await tester.tap(find.text('配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在应用里打开'));
    await tester.pumpAndSettle();
    expect(opened, loopback);
  });

  testWidgets('面板启用访问密码时给出说明', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    store.catPanelSession.reportPanelAuthStatus(
      enabled: true,
      authenticated: false,
    );
    await tester.pumpWidget(_sheetHost(store));
    await tester.tap(find.text('配置'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已开启访问密码'), findsOneWidget);
  });

  testWidgets('面板提示需要登录时给出说明', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    store.catPanelSession.reportPanelLoginRequired();
    await tester.pumpWidget(_sheetHost(store));
    await tester.tap(find.text('配置'));
    await tester.pumpAndSettle();
    expect(find.textContaining('配置面板需要登录'), findsOneWidget);
  });
}

Widget _sheetHost(AppStore store) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => unawaited(
          showCatPanelOpenSheet(
            context,
            store: store,
            loopbackUri: Uri.parse('http://127.0.0.1:3456/website'),
            lanResolver: (_) async =>
                Uri.parse('http://192.168.1.9:3456/website'),
          ),
        ),
        child: const Text('配置'),
      ),
    ),
  ),
);
