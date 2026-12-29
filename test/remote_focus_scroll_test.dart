// TV 遥控器在需要翻页的长列表里持续按方向键：到可视边界时先滚一屏，
// 再把焦点接到新露出的项上，而不是停在最后一行「按了没反应」。
import 'package:flutter/material.dart';
// ignore_for_file: deprecated_member_use

import 'package:flutter/services.dart'
    show
        KeyMessage,
        KeyRepeatEvent,
        LogicalKeyboardKey,
        PhysicalKeyboardKey,
        ServicesBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tvbox_host.dart'
    show TvBoxHost, TvBoxPhase, TvBoxStatus;
import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

void main() {
  setUp(() {
    RemoteFocusRegistry.dialogDepth = 0;
    RemoteFocusRegistry.focusSidebarCallback = null;
    RemoteFocusRegistry.contentKey = null;
    RemoteFocusRegistry.cancelPendingContentFocus();
    RemoteFocusRegistry.unregisterSidebar();
    RemoteFocusRegistry.resetScrollThrottle();
  });

  testWidgets('长列表按下键能翻页到达视口外的项，按上键能滚回去', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final contentKey = GlobalKey();
    final nodes = [
      for (var i = 0; i < 30; i++) FocusNode(debugLabel: 'row-$i'),
    ];
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });
    RemoteFocusRegistry.contentKey = contentKey;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                key: contentKey,
                child: ListView.builder(
                  itemCount: nodes.length,
                  itemBuilder: (context, i) => RemoteFocusable(
                    focusNode: nodes[i],
                    debugLabel: 'row-$i',
                    child: SizedBox(
                      height: 80,
                      child: Center(child: Text('第 $i 行')),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    nodes[0].requestFocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, nodes[0]);

    // 视口 600px、每行 80px，第 7 行起就要滚动才能看到；连按 12 次必须
    // 越过首屏，落到 10 号以后的行。
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final reached = FocusManager.instance.primaryFocus?.debugLabel;
    final reachedIndex = int.tryParse(reached?.replaceFirst('row-', '') ?? '');
    expect(
      reachedIndex,
      greaterThanOrEqualTo(10),
      reason: '按到视口下边界应自动翻页并继续移动焦点，实际停在 $reached',
    );
    expect(find.text('第 0 行'), findsNothing, reason: '内容区应已滚动');

    final downTarget = FocusManager.instance.primaryFocus!;
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot(downTarget.debugLabel),
      reason: '向上键应能翻回上面的行',
    );
    expect(find.text('第 0 行'), findsOneWidget, reason: '应滚回列表顶部');
  });

  testWidgets('设置页右键进列表后，连按下键能到达首屏之外的设置行', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-row:外观',
    );

    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final label = FocusManager.instance.primaryFocus?.debugLabel;
    expect(
      label,
      isNot('settings-row:外观'),
      reason: '设置列表应随方向键翻页，实际仍停在 $label',
    );
    expect(
      label,
      startsWith('settings-row:'),
      reason: '翻页后焦点应继续留在设置行上，实际 $label',
    );
  });

  testWidgets('首页切换源与平台按钮遥控器可达并确认打开弹框', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AppStore.seedSampleSource = true;
    addTearDown(() => AppStore.seedSampleSource = false);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    // 示例源答不上来时首页是整页失败态，内容区唯一的可聚焦操作是「重试」：
    // 侧栏右键先落到它上面，再按上键能回到顶栏切换源按钮。
    final retry = find.text('重试');
    expect(retry, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final retryFocus = FocusManager.instance.primaryFocus!;
    expect(
      retryFocus.rect.contains(tester.getRect(retry).center),
      isTrue,
      reason: '首页失败态右键应先落到重试按钮，实际 ${retryFocus.rect}',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final sourceFocus = FocusManager.instance.primaryFocus!;
    expect(
      tester.getRect(find.byKey(const ValueKey('home-source-button'))).contains(
        sourceFocus.rect.center,
      ),
      isTrue,
      reason: '从重试按上键应能到达切换源按钮，实际 ${sourceFocus.rect}',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('切换资源'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // 顶栏右键到切换平台按钮，确认键打开平台弹框。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final platformFocus = FocusManager.instance.primaryFocus!;
    expect(
      tester
          .getRect(find.byKey(const ValueKey('home-platform-button')))
          .contains(platformFocus.rect.center),
      isTrue,
      reason: '顶栏右键应能到达切换平台按钮，实际 ${platformFocus.rect}',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('切换平台'), findsOneWidget);
  });

  testWidgets('懒加载列表长按连发回收聚焦项后不丢焦点也不抛异常', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final contentKey = GlobalKey();
    RemoteFocusRegistry.contentKey = contentKey;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                key: contentKey,
                child: ListView.builder(
                  itemCount: 40,
                  itemBuilder: (context, i) => RemoteFocusable(
                    debugLabel: 'lazy-$i',
                    autofocus: i == 0,
                    child: SizedBox(
                      height: 80,
                      child: Center(child: Text('懒加载 $i')),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'lazy-0');

    final scrollable = RemoteFocusRegistry.contentScrollable()!;
    var now = DateTime(2026);
    RemoteFocusRegistry.debugScrollClock = () => now;
    void sendRepeatDown() {
      ServicesBinding.instance.keyEventManager.keyMessageHandler!(
        const KeyMessage(
          [
            KeyRepeatEvent(
              physicalKey: PhysicalKeyboardKey.arrowDown,
              logicalKey: LogicalKeyboardKey.arrowDown,
              timeStamp: Duration.zero,
            ),
          ],
          null,
        ),
      );
    }

    // 第一次连发整屏跳跃后，列表项 0 会被移出缓存区并销毁；修复前帧回调
    // 仍访问已失效节点抛异常，焦点掉到页面根作用域。
    now = now.add(const Duration(milliseconds: 150));
    sendRepeatDown();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final focused = FocusManager.instance.primaryFocus;
    expect(focused?.debugLabel, startsWith('lazy-'));
    expect(focused?.debugLabel, isNot('lazy-0'));
    expect(RemoteFocusRegistry.isInContent(focused!), isTrue);
    final firstScroll = scrollable.position.pixels;
    expect(firstScroll, greaterThan(0));

    // 冷却期内再次连发不应继续滚动；超过冷却后才翻下一屏。
    sendRepeatDown();
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, firstScroll);
    now = now.add(const Duration(milliseconds: 150));
    sendRepeatDown();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(scrollable.position.pixels, greaterThan(firstScroll));
    expect(FocusManager.instance.primaryFocus?.debugLabel, startsWith('lazy-'));
  });

  testWidgets('右侧长按下键（KeyRepeatEvent）加速翻页，不跳回左侧菜单', (tester) async {
    TvBoxHost.debugProbedStatus = const TvBoxStatus(
      phase: TvBoxPhase.notInstalled,
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-row:外观',
    );

    final scrollable = RemoteFocusRegistry.contentScrollable();

    // 模拟 Android TV 长按连发：每次都是 KeyRepeatEvent，绝不能冒泡到
    // shell 的侧栏方向键快捷键，否则焦点会跳到左边菜单。
    var now = DateTime(2026);
    RemoteFocusRegistry.debugScrollClock = () => now;
    for (var i = 0; i < 8; i++) {
      now = now.add(const Duration(milliseconds: 150));
      ServicesBinding.instance.keyEventManager.keyMessageHandler!(
        const KeyMessage(
          [
            KeyRepeatEvent(
              physicalKey: PhysicalKeyboardKey.arrowDown,
              logicalKey: LogicalKeyboardKey.arrowDown,
              timeStamp: Duration.zero,
            ),
          ],
          null,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        startsWith('settings-row:'),
        reason: '长按下键焦点应始终留在右侧设置列表，第 ${i + 1} 次连发跳到了 ${FocusManager.instance.primaryFocus?.debugLabel}',
      );
    }
    final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
    expect(label, isNot('settings-row:外观'), reason: '长按应向下翻页');
    expect(find.text('外观'), findsNothing, reason: '长按应滚动越过首屏');
    expect(scrollable!.position.pixels, greaterThan(600));
  });
}
