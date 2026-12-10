import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogShell;

void main() {
  setUpAll(() => AppStore.seedSampleSource = true);
  tearDownAll(() => AppStore.seedSampleSource = false);

  testWidgets('设置入口先进二级页露出 Node 安装，点猫源配置网页才弹选源框', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    store.spider = null;
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('猫源配置与网盘登录').first);
    await tester.pumpAndSettle();

    // The sub page must be reachable from the main list: on Android it holds
    // Node.js install + local-file install, and the home-page install guide
    // now deep-links straight into this sub page (see
    // node_install_deeplink_test.dart) instead of stopping at the root list.
    // A picker here would hide both (regression of 0d86c67). Node rows are
    // Android-only, so this Windows-run test checks the sub page via its
    // 猫源配置网页 row and the absence of the picker.
    expect(find.text('猫源配置网页'), findsOneWidget);
    expect(
      find.text('选择猫源，在浏览器中登录网盘或调整站点配置。登录由源自行保存。'),
      findsNothing,
    );

    await tester.tap(find.text('猫源配置网页').first);
    await tester.pumpAndSettle();

    expect(
      find.text('选择猫源，在浏览器中登录网盘或调整站点配置。登录由源自行保存。'),
      findsOneWidget,
    );
    expect(find.text('示例源'), findsOneWidget);

    await tester.tap(find.text('示例源'));
    await tester.pumpAndSettle();

    expect(find.descendant(
      of: find.byType(LcbDialogShell),
      matching: find.text('猫源配置网页'),
    ), findsOneWidget);
    expect(find.text('没有可用的猫源运行环境，无法打开配置网页。'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    // No WebView/blank page fallback: the honest reason is the only result.
    expect(find.text('打不开猫源配置网页'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
