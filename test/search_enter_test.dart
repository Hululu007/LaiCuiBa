import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/core/search_state.dart';
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 搜索框里的回车只提交查询，不能被 shell 顶层的侧栏快捷键当成
/// 「激活第 0 项（首页）」。回归的是 `RemoteNavFocus.bindings` 把
/// enter/space/k 放进 CallbackShortcuts 的那版。
void main() {
  testWidgets('Enter in the search field submits without jumping to 首页', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    // 从资源页打开搜索：如果回车触发侧栏第 0 项，页面会跳回首页并关掉搜索，
    // 从首页开始时这个副作用看不出来。
    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsOneWidget, reason: 'Ctrl+K opens search');

    await tester.enterText(find.byType(TextField).first, '尚公主');
    await tester.pump();

    // 真实桌面路径：Enter 既会作为按键冒泡，也会通过文本输入连接触发
    // onSubmitted。两者都模拟，才能覆盖「按键被侧栏吃掉」和「提交没接上」。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(
      find.text('取消'),
      findsOneWidget,
      reason: 'search must stay open after Enter',
    );
    final search = LcbSearchScope.of(
      tester.element(find.byType(SearchPage)),
    );
    expect(search.query, '尚公主');
    expect(
      search.submitted,
      isTrue,
      reason: 'Enter commits the query instead of activating the sidebar',
    );
    expect(search.isOpen, isTrue);
  });
}
