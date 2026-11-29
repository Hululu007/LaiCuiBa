import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/remote_nav_focus.dart';

/// 还原 shell 侧栏的真实结构：CallbackShortcuts 在最外，内部 5 个导航项。
/// `wrapped=true` 时用 RemoteNavFocus.wrap 把 GestureDetector 包成可聚焦项；
/// `wrapped=false` 还原修复前的裸 GestureDetector —— 用来反证。
class _RailHarness extends StatefulWidget {
  const _RailHarness({required this.wrapped, required this.onSelect});

  final bool wrapped;
  final ValueChanged<int> onSelect;

  @override
  State<_RailHarness> createState() => _RailHarnessState();
}

class _RailHarnessState extends State<_RailHarness> {
  late final RemoteNavFocus _focus;

  @override
  void initState() {
    super.initState();
    _focus = RemoteNavFocus(length: 5, onActivate: widget.onSelect);
    if (widget.wrapped) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focus.focusFirst());
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: CallbackShortcuts(
          bindings: widget.wrapped ? _focus.bindings : const {},
          child: Focus(
            autofocus: true,
            child: Column(
              children: [
                for (var i = 0; i < 5; i++)
                  if (widget.wrapped)
                    _focus.wrap(
                      i,
                      GestureDetector(
                        onTap: () => widget.onSelect(i),
                        child: SizedBox(height: 40, child: Text('项$i')),
                      ),
                    )
                  else
                    GestureDetector(
                      onTap: () => widget.onSelect(i),
                      child: SizedBox(height: 40, child: Text('项$i')),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('反证：裸 GestureDetector 时方向键不移动焦点也不激活', (tester) async {
    final selected = <int>[];
    await tester.pumpWidget(_RailHarness(wrapped: false, onSelect: selected.add));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(selected, isEmpty,
        reason: '修复前没有可聚焦节点，方向键/确认键应全部落空');
  });

  testWidgets('接入后方向键把焦点移到下一项，确认键激活该项', (tester) async {
    final selected = <int>[];
    await tester.pumpWidget(_RailHarness(wrapped: true, onSelect: selected.add));
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem0');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem1');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem2');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selected, [2], reason: '确认键应激活当前焦点项（第 2 项）');
  });

  testWidgets('向上/向左回退，两端停住不回绕', (tester) async {
    await tester.pumpWidget(_RailHarness(wrapped: true, onSelect: (_) {}));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem0',
        reason: '首项向上应停住');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'LcbNavItem0');
  });

  testWidgets('焦点框可见：当前项带 2px 边框', (tester) async {
    await tester.pumpWidget(_RailHarness(wrapped: true, onSelect: (_) {}));
    await tester.pumpAndSettle();

    final decorated = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is Focus && w.debugLabel == 'LcbNavItem0',
      ),
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      ),
    );
    expect(decorated, findsWidgets, reason: '焦点项应画出可见焦点框');
  });
}
