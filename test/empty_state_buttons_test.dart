import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';

/// 空态的行动按钮与详情页动作按钮对齐原版：胶囊改为圆角矩形 r12，
/// 尺寸（首页 180x50、资源页 212x50）与 TV 焦点框保持不变。
void main() {
  BorderRadius? shapeRadiusOf(WidgetTester tester, String label) {
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(FilledButton),
      ),
    );
    final shape = button.style?.shape?.resolve(<WidgetState>{});
    expect(shape, isA<RoundedRectangleBorder>(), reason: '$label 应是圆角矩形');
    return (shape! as RoundedRectangleBorder).borderRadius as BorderRadius?;
  }

  testWidgets('首页空态/错误态动作按钮是圆角矩形 r12', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeNotice(
            icon: Icons.folder_outlined,
            title: '还没有资源',
            subtitle: '去资源页添加一个站点',
            onPrimaryAction: () {},
            onRetry: () {},
            onPickSite: () {},
          ),
        ),
      ),
    );

    expect(find.text('去添加'), findsOneWidget);
    for (final label in ['去添加', '重试', '选择站点']) {
      expect(shapeRadiusOf(tester, label), BorderRadius.circular(12),
          reason: '$label 应为 r12 圆角矩形');
    }
    expect(tester.getSize(find.byType(FilledButton).first).height, 50);
    expect(tester.getSize(find.byType(FilledButton).first).width, 180);
  });

  testWidgets('空资源页「添加资源」按钮是圆角矩形 r12，尺寸不变', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    for (final source in [...store.sources]) {
      await store.removeSource(source.id);
    }

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();

    expect(find.text('添加资源'), findsOneWidget);
    expect(shapeRadiusOf(tester, '添加资源'), BorderRadius.circular(12));
    final size = tester.getSize(
      find.ancestor(
        of: find.text('添加资源'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(size.width, 212);
    expect(size.height, 50);
  });
}
