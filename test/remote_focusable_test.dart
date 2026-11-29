// 顶栏/卡片进入统一焦点树后的行为测试。
//
// 关键前提：WidgetsApp 默认把方向键绑到 DirectionalFocusIntent。焦点扩展依赖
// 这一点——方向键必须在 RemoteFocusable 的 onKeyEvent 里返回 ignored，才能按
// 几何走到顶栏、网格、侧栏，而不是被某一个区域独占。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

void main() {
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
}
