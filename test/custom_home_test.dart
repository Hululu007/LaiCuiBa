import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/widgets/widget_center.dart';
import 'package:lai_cui_ba/services/widgets/widget_models.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('自定义页面设为首页后 shell 展示真实页面', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await WidgetCenter.savePage(
      store,
      const CustomPage(id: 'p1', name: '我的页面'),
    );
    await WidgetCenter.setHomePage(store, 'p1');
    expect(WidgetCenter.homePage(store)?.name, '我的页面');

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    // Shell is now showing the custom page, not the source's own rails.
    expect(find.text('这个页面还没有组件'), findsOneWidget);

    await WidgetCenter.setHomePage(store, null);
    await tester.pumpAndSettle();
    expect(WidgetCenter.homePage(store), isNull);
  });

  testWidgets('新建页面走真正的编辑器，保存后设置里能看到', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('组件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建页面'));
    await tester.pumpAndSettle();

    // 1.1.9 的新页面是设置子页，标题在页头，副标题显示组件数。
    expect(find.text('新页面'), findsWidgets);
    expect(find.text('0 个组件'), findsOneWidget);
    expect(find.text('页面外观'), findsOneWidget);
    await tester.tap(find.text('名称'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '周末首页');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.checkmark_circle));
    await tester.pumpAndSettle();

    expect(WidgetCenter.pages(store).single.name, '周末首页');
  });

  testWidgets('页面编辑器的轮播开关与数据源会真写进页面配置', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('组件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建页面'));
    await tester.pumpAndSettle();

    // 默认关闭，和原版「关闭后首页直接展示内容分区」一致。
    expect(find.text('启用轮播图'), findsOneWidget);
    expect(find.text('数据源'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('未选择'), findsOneWidget);

    await tester.tap(find.text('名称'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '轮播首页');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.checkmark_circle));
    await tester.pumpAndSettle();

    final saved = WidgetCenter.pages(store).single;
    expect(saved.name, '轮播首页');
    expect(saved.carousel.enabled, isTrue);
    expect(saved.carousel.section, isNull, reason: '没选数据源时不能造一个空 Banner');
  });

  testWidgets('删除页面后首页回到资源自己的片单', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await WidgetCenter.savePage(
      store,
      const CustomPage(id: 'p1', name: '我的页面'),
    );
    await WidgetCenter.setHomePage(store, 'p1');
    await WidgetCenter.deletePage(store, 'p1');
    expect(WidgetCenter.homePage(store), isNull);
    expect(WidgetCenter.pages(store), isEmpty);
  });
}
