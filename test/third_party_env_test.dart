import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';

void main() {
  Future<AppStore> pumpPage(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TVBox 兼容环境'));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('TVBox 子页开关保存真实偏好、未接入操作只给诚实说明', (tester) async {
    tester.view.physicalSize = const Size(1344, 850);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await pumpPage(tester);

    // 原版默认开；本版只保存用户选择，不伪造已经启动。
    final autoRow = find.ancestor(
      of: find.text('自动启动 TVBox 兼容环境'),
      matching: find.bySubtype<GestureDetector>(),
    );
    await tester.tap(autoRow.first);
    await tester.pumpAndSettle();
    expect(store.settings.extra['tvboxEnvAutostart'], isFalse);

    await tester.tap(find.text('从文件安装环境插件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不加载第三方环境插件'), findsOneWidget);
    expect(find.text('已安装'), findsNothing);
  });
}
