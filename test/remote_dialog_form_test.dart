// 打开「添加资源」后的表单此前用遥控器根本走不完：Flutter 输入框把上下方向键
// 当作光标移动（单行也消费掉），焦点一旦落在第一个输入框就出不去；按钮又没有
// 可见焦点样式。这里覆盖单行/多行输入框的焦点出口、按钮焦点环，以及从空资源页
// 一路遥控到「直播频道」表单并提交的完整链路。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/add_source_menu.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart';
import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

FocusNode _fieldNode(WidgetTester tester, int index) =>
    tester.widget<TextField>(find.byType(TextField).at(index)).focusNode!;

BoxDecoration? _fieldForeground(WidgetTester tester, int index) {
  final field = find.byType(LcbDialogField).at(index);
  final box = tester.widget<Container>(
    find.descendant(of: field, matching: find.byType(Container)).first,
  );
  return box.foregroundDecoration as BoxDecoration?;
}

Widget _formHost({
  required TextEditingController name,
  required TextEditingController url,
  required VoidCallback onAdd,
  int urlMaxLines = 1,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 558,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LcbDialogField(controller: name, hint: '名称'),
              const SizedBox(height: 12),
              LcbDialogField(
                controller: url,
                hint: '地址',
                maxLines: urlMaxLines,
                height: urlMaxLines > 1 ? 160 : 49,
              ),
              const SizedBox(height: 12),
              LcbDialogButton(label: '添加', onPressed: onAdd),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    RemoteFocusRegistry.dialogDepth = 0;
    RemoteFocusRegistry.focusSidebarCallback = null;
    RemoteFocusRegistry.contentKey = null;
    RemoteFocusRegistry.cancelPendingContentFocus();
    RemoteFocusRegistry.unregisterSidebar();
  });

  testWidgets('单行输入框：上下方向键可在字段与按钮间移动，按钮聚焦有描边', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final name = TextEditingController();
    final url = TextEditingController();
    addTearDown(() {
      name.dispose();
      url.dispose();
    });
    var added = 0;

    await tester.pumpWidget(
      _formHost(name: name, url: url, onAdd: () => added++),
    );

    final first = _fieldNode(tester, 0);
    final second = _fieldNode(tester, 1);
    first.requestFocus();
    await tester.pump();
    expect(_fieldForeground(tester, 0)?.border, isNotNull, reason: '聚焦输入框应有可见描边');
    expect(_fieldForeground(tester, 1)?.border, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(second.hasFocus, isTrue, reason: '单行输入框按下应把焦点交给下一个输入框');
    expect(_fieldForeground(tester, 1)?.border, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    final focusedShape =
        button.style!.shape!.resolve({WidgetState.focused})!
            as RoundedRectangleBorder;
    expect(focusedShape.borderRadius, BorderRadius.circular(12));
    expect(focusedShape.side.color, const Color(0xFF5B4BDB));
    expect(focusedShape.side.width, 3, reason: '按钮聚焦时应有清晰的描边');
    expect(
      button.style!.shape!.resolve({})!.side,
      BorderSide.none,
      reason: '未聚焦按钮不应带描边',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(added, 1, reason: '焦点到按钮后确认键应触发添加');

    // 焦点仍在按钮上，按上回到第二个输入框，再按上回到第一个。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(second.hasFocus, isTrue, reason: '按钮按上应回到相邻输入框');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(first.hasFocus, isTrue, reason: '第二个输入框按上应回到第一个');

    // 第一个输入框再往上没有目标，焦点保持不动而不是飞出表单。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(first.hasFocus, isTrue, reason: '第一行按上无目标时焦点保持原位');
  });

  testWidgets('多行输入框：光标在首末行才让出焦点，行内仍可上下移动光标', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final name = TextEditingController();
    final url = TextEditingController(text: 'a\nb\nc');
    addTearDown(() {
      name.dispose();
      url.dispose();
    });

    await tester.pumpWidget(
      _formHost(
        name: name,
        url: url,
        urlMaxLines: 4,
        onAdd: () {},
      ),
    );

    final first = _fieldNode(tester, 0);
    final second = _fieldNode(tester, 1);
    second.requestFocus();
    url.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump();

    // 光标在第一行按上：焦点让给上方字段。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(first.hasFocus, isTrue, reason: '多行输入框光标在首行时按上应切换焦点');

    // 光标在末行时按上：留在输入框内移动光标；按下方才切到按钮。
    second.requestFocus();
    url.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(second.hasFocus, isTrue, reason: '多行输入框中间/末行按上应移动光标而不是跳焦点');
    url.selection = TextSelection.collapsed(offset: url.text.length);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(second.hasFocus, isFalse, reason: '光标在末行按下应离开输入框到按钮');
  });

  testWidgets('添加资源菜单在 1280x720 带状态栏安全区下不溢出', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAddSourceMenu(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(
      tester.takeException(),
      isNull,
      reason: '720p 电视扣掉状态栏安全区后菜单不应 BOTTOM OVERFLOWED',
    );
    expect(find.text('从 ZIP 本地包导入'), findsOneWidget);
  });

  testWidgets('空资源页 → 添加资源菜单 → 直播频道表单 → 方向键提交，全程遥控可用', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final addButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '添加资源'),
    );
    final addShape =
        addButton.style!.shape!.resolve({WidgetState.focused})!
            as RoundedRectangleBorder;
    expect(
      addShape.side.width,
      3,
      reason: '空资源页「添加资源」按钮聚焦时必须有可见描边',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('add-source-shell')),
      findsOneWidget,
      reason: '空资源页确认键应打开添加资源菜单',
    );

    // 初始焦点在第一项 Emby；按 4 次下到「直播频道」，确认键打开表单。
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'add-source-row:liveUrl',
      reason: '方向键应能沿添加资源菜单逐项下移',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('直播频道'), findsWidgets);

    // 表单初始焦点落在名称输入框；按下进入地址输入框。
    final nameField = find.byType(LcbDialogField).at(0);
    final urlField = find.byType(LcbDialogField).at(1);
    final nameNode = tester.widget<TextField>(
      find.descendant(of: nameField, matching: find.byType(TextField)),
    ).focusNode!;
    final urlNode = tester.widget<TextField>(
      find.descendant(of: urlField, matching: find.byType(TextField)),
    ).focusNode!;
    expect(nameNode.hasFocus, isTrue, reason: '表单打开后焦点应落在第一个输入框');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(urlNode.hasFocus, isTrue, reason: '按下应进入地址输入框');

    await tester.enterText(
      find.descendant(of: urlField, matching: find.byType(TextField)),
      'http://example.com/live.m3u',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(
      store.sources.any(
        (source) =>
            source.type == 'live' &&
            source.url == 'http://example.com/live.m3u',
      ),
      isTrue,
      reason: '方向键进入按钮后确认键应真正保存直播源',
    );
  });
}
