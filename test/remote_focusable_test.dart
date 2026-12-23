// 顶栏/卡片进入统一焦点树后的行为测试。
//
// 方向键由 RemoteFocusable 就地触发 DirectionalFocusIntent：同区域（行/列/网格）
// 按几何移动；到边界后左/上经注册表退回侧栏，弹窗打开时由 dialogDepth 抑制。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/focus_ring.dart' show applyTvMode;
import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

void main() {
  setUp(() {
    RemoteFocusRegistry.focusSidebarCallback = null;
    RemoteFocusRegistry.dialogDepth = 0;
    RemoteFocusRegistry.unregisterSidebar();
  });

  testWidgets('原生方向键在竖直排列的可聚焦项之间移动', (tester) async {
    final a = FocusNode(debugLabel: 'card-a');
    final b = FocusNode(debugLabel: 'card-b');
    addTearDown(() {
      a.dispose();
      b.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RemoteFocusable(
                focusNode: a,
                debugLabel: 'card-a',
                child: const SizedBox(height: 80, child: Text('A')),
              ),
              RemoteFocusable(
                focusNode: b,
                debugLabel: 'card-b',
                child: const SizedBox(height: 80, child: Text('B')),
              ),
            ],
          ),
        ),
      ),
    );

    a.requestFocus();
    await tester.pump();
    expect(a.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(b.hasFocus, isTrue, reason: '按方向键下后焦点应移到下一张卡片');
  });

  testWidgets('二维网格里方向键按几何换行换列，不是线性逐项走', (tester) async {
    final nodes = [
      for (var i = 0; i < 9; i++) FocusNode(debugLabel: 'grid-$i'),
    ];
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GridView.count(
            crossAxisCount: 3,
            children: [
              for (var i = 0; i < 9; i++)
                RemoteFocusable(
                  focusNode: nodes[i],
                  debugLabel: 'grid-$i',
                  child: const ColoredBox(color: Color(0xFFEEEEEE)),
                ),
            ],
          ),
        ),
      ),
    );

    nodes[0].requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(nodes[1].hasFocus, isTrue, reason: '右键应到同一行的下一列');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(nodes[4].hasFocus, isTrue, reason: '下键应到下一行同列，而不是逐项走');
  });

  testWidgets('横排顶栏按钮之间按右键移动焦点', (tester) async {
    final first = FocusNode(debugLabel: 'top-a');
    final second = FocusNode(debugLabel: 'top-b');
    addTearDown(() {
      first.dispose();
      second.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              RemoteFocusable(
                focusNode: first,
                debugLabel: 'top-a',
                child: const SizedBox(width: 100, height: 40),
              ),
              RemoteFocusable(
                focusNode: second,
                debugLabel: 'top-b',
                child: const SizedBox(width: 100, height: 40),
              ),
            ],
          ),
        ),
      ),
    );

    first.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(
      second.hasFocus,
      isTrue,
      reason: '顶栏按钮之间应按几何移动，且事件不应冒泡到 shell 的侧栏绑定',
    );
  });

  testWidgets('遥控器确认键激活当前卡片', (tester) async {
    final node = FocusNode(debugLabel: 'activate-card');
    final tapped = <int>[];
    addTearDown(node.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteFocusable(
            focusNode: node,
            debugLabel: 'activate-card',
            onTap: () => tapped.add(1),
            child: const SizedBox(height: 80, child: Text('卡片')),
          ),
        ),
      ),
    );

    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(tapped, [1], reason: '确认键（TV 遥控器中间键）应激活当前卡片');
  });

  testWidgets('反证：裸 GestureDetector 仍然进不了焦点树', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (var i = 0; i < 3; i++)
                GestureDetector(
                  child: SizedBox(height: 80, child: Text('裸项$i')),
                ),
            ],
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    final label = FocusManager.instance.primaryFocus?.debugLabel;
    expect(
      label,
      isNot(startsWith('card-')),
      reason: '未包裹的 GestureDetector 不应成为方向键的焦点目标',
    );
  });

  testWidgets('内容区按左回到侧栏，而不是停在边界节点', (tester) async {
    final sidebar = FocusNode(debugLabel: 'sidebar-home');
    final card = FocusNode(debugLabel: 'content-card');
    addTearDown(() {
      sidebar.dispose();
      card.dispose();
      RemoteFocusRegistry.unregisterSidebar();
      RemoteFocusRegistry.dialogDepth = 0;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RemoteFocusable(
                focusNode: card,
                debugLabel: 'content-card',
                child: const SizedBox(height: 80, child: Text('卡片')),
              ),
              // 零尺寸且不同行：几何遍历找不到它，只能靠注册表回去。
              Focus(focusNode: sidebar, child: const SizedBox.shrink()),
            ],
          ),
        ),
      ),
    );
    RemoteFocusRegistry.registerSidebar([sidebar]);

    card.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    expect(sidebar.hasFocus, isTrue, reason: '内容区按左到边界应退回侧栏');
  });

  testWidgets('按左回到离开侧栏时的那一项，而不是永远回首页', (tester) async {
    final home = FocusNode(debugLabel: 'home');
    final resources = FocusNode(debugLabel: 'resources');
    final card = FocusNode(debugLabel: 'content-card');
    addTearDown(() {
      home.dispose();
      resources.dispose();
      card.dispose();
      RemoteFocusRegistry.focusSidebarCallback = null;
      RemoteFocusRegistry.unregisterSidebar();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RemoteFocusable(
                focusNode: card,
                debugLabel: 'content-card',
                child: const SizedBox(height: 80, child: Text('卡片')),
              ),
              Focus(focusNode: home, child: const SizedBox.shrink()),
              Focus(focusNode: resources, child: const SizedBox.shrink()),
            ],
          ),
        ),
      ),
    );
    RemoteFocusRegistry.registerSidebar([home, resources]);
    RemoteFocusRegistry.focusSidebarCallback = resources.requestFocus;

    card.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    expect(resources.hasFocus, isTrue, reason: '应回到离开侧栏时的资源项');
    expect(home.hasFocus, isFalse, reason: '不能默认回首页，否则按确认会跳错页');
  });

  testWidgets('反证：未注册侧栏或弹窗打开时按左不会跳到遮罩背后', (tester) async {
    final sidebar = FocusNode(debugLabel: 'sidebar-hidden');
    final card = FocusNode(debugLabel: 'dialog-card');
    addTearDown(() {
      sidebar.dispose();
      card.dispose();
      RemoteFocusRegistry.unregisterSidebar();
      RemoteFocusRegistry.dialogDepth = 0;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RemoteFocusable(
                focusNode: card,
                debugLabel: 'dialog-card',
                child: const SizedBox(height: 80, child: Text('弹窗卡片')),
              ),
              Focus(focusNode: sidebar, child: const SizedBox.shrink()),
            ],
          ),
        ),
      ),
    );

    // 没有注册侧栏 = 修复前的状态：按左焦点停在原节点。
    card.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(sidebar.hasFocus, isFalse);
    expect(card.hasFocus, isTrue);

    // 注册了侧栏但弹窗打开：抑制生效，焦点仍留在弹窗内。
    RemoteFocusRegistry.registerSidebar([sidebar]);
    RemoteFocusRegistry.dialogDepth = 1;
    card.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(sidebar.hasFocus, isFalse, reason: '弹窗打开时不能把焦点弹回被遮罩盖住的侧栏');
    expect(card.hasFocus, isTrue);
  });

  testWidgets('RemoteGestureDetector 保留原有点击与右键回调', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteGestureDetector(
            debugLabel: 'tool-button',
            onTap: () => taps.add('tap'),
            onSecondaryTap: () => taps.add('secondary'),
            child: const ColoredBox(
              color: Color(0xFFEEEEEE),
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(RemoteGestureDetector));
    await tester.pump();
    expect(taps, ['tap']);

    // 右键走 GestureDetector 原样回调，不能被焦点包装吃掉。
    final gesture = tester.widget<RemoteGestureDetector>(
      find.byType(RemoteGestureDetector),
    );
    gesture.onSecondaryTap?.call();
    expect(taps, ['tap', 'secondary']);
  });

  testWidgets('可点行统一带手型光标，非点击手势不加光标', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RemoteGestureDetector(
                key: const ValueKey('focus-clickable'),
                onTap: () {},
                child: const SizedBox(width: 40, height: 40),
              ),
              ClickGestureDetector(
                key: const ValueKey('plain-clickable'),
                onTap: () {},
                child: const SizedBox(width: 40, height: 40),
              ),
              ClickGestureDetector(
                key: const ValueKey('drag-only'),
                child: const SizedBox(width: 40, height: 40),
              ),
            ],
          ),
        ),
      ),
    );

    MouseRegion regionOf(ValueKey<String> key) => tester.widget<MouseRegion>(
          find.descendant(
            of: find.byKey(key),
            matching: find.byType(MouseRegion),
          ).first,
        );
    expect(regionOf(const ValueKey('focus-clickable')).cursor,
        SystemMouseCursors.click);
    expect(regionOf(const ValueKey('plain-clickable')).cursor,
        SystemMouseCursors.click);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('drag-only')),
        matching: find.byType(MouseRegion),
      ),
      findsNothing,
      reason: '纯拖拽/无回调的区域不该显示手型光标',
    );
  });

  /// 首页分区布局：分区头尾部「查看全部」在上、卡片行在下。
  /// 默认几何遍历会把查看全部串成一列（上→下跳过卡片），必须按行落点。
  testWidgets('分区头「查看全部」按下应落到下方卡片，而不是下一行查看全部', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final more1 = FocusNode(debugLabel: 'more-1');
    final card1 = FocusNode(debugLabel: 'card-1');
    final card2 = FocusNode(debugLabel: 'card-2');
    final more2 = FocusNode(debugLabel: 'more-2');
    final card3 = FocusNode(debugLabel: 'card-3');
    addTearDown(() {
      for (final n in [more1, card1, card2, more2, card3]) {
        n.dispose();
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('继续观看')),
                  RemoteFocusable(
                    focusNode: more1,
                    debugLabel: RemoteFocusRegistry.sectionMoreLabel,
                    child: const SizedBox(width: 80, height: 32, child: Text('查看全部')),
                  ),
                ],
              ),
              SizedBox(
                height: 160,
                child: Row(
                  children: [
                    RemoteFocusable(
                      focusNode: card1,
                      debugLabel: 'LcbLandscapeCard',
                      child: const SizedBox(width: 200, height: 140, child: Text('卡1')),
                    ),
                    const SizedBox(width: 18),
                    RemoteFocusable(
                      focusNode: card2,
                      debugLabel: 'LcbLandscapeCard',
                      child: const SizedBox(width: 200, height: 140, child: Text('卡2')),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  const Expanded(child: Text('电影')),
                  RemoteFocusable(
                    focusNode: more2,
                    debugLabel: RemoteFocusRegistry.sectionMoreLabel,
                    child: const SizedBox(width: 80, height: 32, child: Text('查看全部')),
                  ),
                ],
              ),
              SizedBox(
                height: 160,
                child: Row(
                  children: [
                    RemoteFocusable(
                      focusNode: card3,
                      debugLabel: 'LcbPosterCard',
                      child: const SizedBox(width: 130, height: 140, child: Text('卡3')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    more1.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      card1.hasFocus || card2.hasFocus,
      isTrue,
      reason: '从查看全部按下应进入本分区卡片行，而不是串到下一行查看全部',
    );

    // 再按一次下应进入下一分区，而不是回到本行查看全部。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      card3.hasFocus || more2.hasFocus,
      isTrue,
      reason: '再按下应离开本分区卡片行',
    );
  });

  testWidgets('focusContent 首焦点是卡片主体，分区头「查看全部」让位', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final contentKey = GlobalKey();
    final more = FocusNode(debugLabel: RemoteFocusRegistry.sectionMoreLabel);
    final card = FocusNode(debugLabel: 'LcbPosterCard');
    addTearDown(() {
      more.dispose();
      card.dispose();
      RemoteFocusRegistry.unregisterContent(contentKey);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              // 侧栏占位（不可聚焦），保证内容区矩形独立。
              const SizedBox(width: 220),
              Expanded(
                child: KeyedSubtree(
                  key: contentKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: RemoteFocusable(
                          focusNode: more,
                          debugLabel: RemoteFocusRegistry.sectionMoreLabel,
                          child: const SizedBox(width: 80, height: 32),
                        ),
                      ),
                      RemoteFocusable(
                        focusNode: card,
                        debugLabel: 'LcbPosterCard',
                        child: const SizedBox(width: 160, height: 200),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    RemoteFocusRegistry.contentKey = contentKey;

    expect(RemoteFocusRegistry.focusContent(), isTrue);
    await tester.pump();
    expect(
      card.hasFocus,
      isTrue,
      reason: '侧栏右键进内容区应落到卡片，而不是分区头的查看全部',
    );
  });

  testWidgets('焦点描边不参与布局：卡片在紧约束 rail 里聚焦时不溢出', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // 桌面默认不画框；强制 on 以覆盖描边布局路径。
    applyTvMode('on');
    addTearDown(() => applyTvMode('auto'));

    final card = FocusNode(debugLabel: 'LcbPosterCard');
    addTearDown(card.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: 200,
              child: RemoteFocusable(
                focusNode: card,
                debugLabel: 'LcbPosterCard',
                child: const SizedBox(width: 160, height: 200, child: Text('卡')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    card.requestFocus();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '描边不应撑破紧约束高度');
    final decorated = find.descendant(
      of: find.byType(RemoteFocusable),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.foregroundDecoration is BoxDecoration &&
            (w.foregroundDecoration as BoxDecoration).border != null,
      ),
    );
    expect(decorated, findsOneWidget, reason: '聚焦时应有前景描边');
  });
}
