// TV 遥控器在需要翻页的长列表里持续按方向键：到可视边界时先滚一屏，
// 再把焦点接到新露出的项上，而不是停在最后一行「按了没反应」。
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
}
