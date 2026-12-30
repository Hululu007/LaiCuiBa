// 完整 TV 遥控体验：所有点按控件默认进入焦点树；侧栏右键直接进入内容区；
// 设置子页切页自动聚焦首行/返回回到原行；源卡片主体与 ⋯ 同级可达。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

void main() {
  setUp(() {
    RemoteFocusRegistry.dialogDepth = 0;
    RemoteFocusRegistry.focusSidebarCallback = null;
    RemoteFocusRegistry.contentKey = null;
    RemoteFocusRegistry.cancelPendingContentFocus();
    RemoteFocusRegistry.unregisterSidebar();
  });

  testWidgets('ClickGestureDetector 默认进焦点树：方向键移动、确认键激活', (
    tester,
  ) async {
    final a = FocusNode(debugLabel: 'click-a');
    final b = FocusNode(debugLabel: 'click-b');
    final tapped = <String>[];
    addTearDown(() {
      a.dispose();
      b.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ClickGestureDetector(
                focusNode: a,
                onTap: () => tapped.add('a'),
                child: const SizedBox(height: 60, width: 200, child: Text('A')),
              ),
              ClickGestureDetector(
                focusNode: b,
                onTap: () => tapped.add('b'),
                child: const SizedBox(height: 60, width: 200, child: Text('B')),
              ),
            ],
          ),
        ),
      ),
    );

    a.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(b.hasFocus, isTrue, reason: '旧裸点击控件现在应参与方向键遍历');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tapped, ['b'], reason: '确认键应激活聚焦中的点按控件');
  });

  testWidgets('focusable:false 的点按控件（外层已负责焦点）不再套一层 Focus', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ClickGestureDetector(
                key: const ValueKey('auto-focusable'),
                onTap: () {},
                child: const SizedBox(height: 40, width: 120),
              ),
              ClickGestureDetector(
                key: const ValueKey('opt-out'),
                focusable: false,
                onTap: () {},
                child: const SizedBox(height: 40, width: 120),
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('auto-focusable')),
        matching: find.byType(RemoteFocusable),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('opt-out')),
        matching: find.byType(RemoteFocusable),
      ),
      findsNothing,
    );
  });

  testWidgets('卡片内部嵌套的动作按钮：同方向无外部目标时可下沉进入', (
    tester,
  ) async {
    final outer = FocusNode(debugLabel: 'outer-card');
    final inner = FocusNode(debugLabel: 'inner-more');
    final tapped = <String>[];
    addTearDown(() {
      outer.dispose();
      inner.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: RemoteFocusable(
              focusNode: outer,
              onTap: () => tapped.add('outer'),
              child: SizedBox(
                width: 400,
                height: 80,
                child: Stack(
                  children: [
                    const Positioned.fill(child: Text('卡片')),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: ClickGestureDetector(
                        focusNode: inner,
                        onTap: () => tapped.add('inner'),
                        child: const SizedBox(width: 30, height: 30),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    outer.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(inner.hasFocus, isTrue, reason: '内嵌按钮在父矩形内，按右应能下沉进入');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tapped, ['inner']);
  });

  testWidgets('内容区上键到顶栏、顶栏下键回内容区、内容区左键到侧栏', (tester) async {
    final contentKey = GlobalKey();
    final sidebar = FocusNode(debugLabel: 'sidebar');
    final headerNode = FocusNode(debugLabel: 'header');
    final contentNode = FocusNode(debugLabel: 'content');
    addTearDown(() {
      sidebar.dispose();
      headerNode.dispose();
      contentNode.dispose();
      RemoteFocusRegistry.unregisterSidebar();
      RemoteFocusRegistry.focusSidebarCallback = null;
      RemoteFocusRegistry.contentKey = null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 60,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: RemoteFocusable(
                    focusNode: headerNode,
                    onTap: () {},
                    child: const SizedBox(width: 60, height: 40),
                  ),
                ),
              ),
              Expanded(
                key: contentKey,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: RemoteFocusable(
                    focusNode: contentNode,
                    onTap: () {},
                    child: const SizedBox(width: 400, height: 80),
                  ),
                ),
              ),
              Focus(focusNode: sidebar, child: const SizedBox.shrink()),
            ],
          ),
        ),
      ),
    );
    RemoteFocusRegistry.contentKey = contentKey;
    RemoteFocusRegistry.registerSidebar([sidebar]);

    contentNode.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(headerNode.hasFocus, isTrue, reason: '内容区首行按上应进入顶栏');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(contentNode.hasFocus, isTrue, reason: '顶栏按下应直接回到内容区首项');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(sidebar.hasFocus, isTrue, reason: '内容区没有更左的节点时回到侧栏');
  });

  testWidgets('设置：侧栏右键进入设置行，回车进子页聚焦首行，返回回到原行', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      startsWith('LcbNavItem'),
      reason: '点侧栏设置后焦点在侧栏项上',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-row:外观',
      reason: '侧栏右键应直接落到设置根列表第一行，而不是停在顶栏',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-row:外观模式',
      reason: '进入外观子页后应自动聚焦该子页首行',
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-row:外观',
      reason: '从子页返回应回到刚才打开它的那一行',
    );
  });

  testWidgets('资源：卡片主体按右可到 ⋯ 菜单，确认键打开源操作弹窗', (tester) async {
    AppStore.seedSampleSource = true;
    addTearDown(() => AppStore.seedSampleSource = false);
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    final firstId = store.sources.first.id;

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      startsWith('LcbNavItem'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      startsWith('resource-tab:'),
      reason: '侧栏右键应进入内容区第一项（分组标签）',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'source-card:$firstId',
      reason: '分组标签按下应进入第一张卡片主体',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'source-menu:$firstId',
      reason: '卡片主体按右应能到达同级的 ⋯ 菜单按钮',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('设为当前资源'), findsOneWidget, reason: '确认键应打开源操作弹窗');
    expect(RemoteFocusRegistry.dialogDepth, 1);
    expect(
      FocusManager.instance.primaryFocus,
      isNot(isA<FocusScopeNode>()),
      reason: '弹窗打开后焦点应落在弹窗内可操作项上',
    );
  });

  testWidgets('空资源页：侧栏右键落到原生「添加资源」按钮，上键回顶栏', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      startsWith('LcbNavItem'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final contentRect = RemoteFocusRegistry.contentRect()!;
    final buttonFocus = FocusManager.instance.primaryFocus!;
    expect(
      contentRect.contains(buttonFocus.rect.center),
      isTrue,
      reason: 'Material 原生按钮也要能被侧栏右键聚焦，不能只看注册表',
    );
    expect(find.text('添加资源'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final headerFocus = FocusManager.instance.primaryFocus!;
    expect(
      headerFocus.rect.bottom,
      lessThanOrEqualTo(contentRect.top + 1),
      reason: '原生按钮上键也应到顶栏，而不是被全局快捷键弹回侧栏',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      RemoteFocusRegistry.isInContent(FocusManager.instance.primaryFocus!),
      isTrue,
      reason: '顶栏按下应回到内容区',
    );
  });
}
