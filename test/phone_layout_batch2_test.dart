import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/detail_nav.dart';
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/common_pages.dart';
import 'package:lai_cui_ba/ui/widgets/hero_banner.dart';
import 'package:lai_cui_ba/ui/widgets/site_picker_dialog.dart';

MediaItem _item(String id, String title) =>
    MediaItem(id: id, title: title, tag: '正片');

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(411, 880);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<AppStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  return AppStore.load();
}

void main() {
  testWidgets('手机轮播：左滑切到下一张，右滑回上一张', (tester) async {
    _phone(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HeroBanner(items: [
          _item('a', '第一部'),
          _item('b', '第二部'),
          _item('c', '第三部'),
        ]),
      ),
    ));
    await tester.pump();
    expect(find.text('第一部'), findsOneWidget);

    final rect = tester.getRect(find.byType(HeroBanner));
    // Start near the top edge (above the poster/actions) so the drag is not
    // claimed by the play/detail buttons' own gesture detectors.
    final start = Offset(rect.center.dx, rect.top + 8);
    await tester.flingFrom(start, const Offset(-160, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('第二部'), findsOneWidget);

    await tester.flingFrom(start, const Offset(160, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('第一部'), findsOneWidget);

    await tester.pumpWidget(const SizedBox()); // flush the 7s autoplay timer
  });

  testWidgets('手机轮播：正片标签不撑满整行', (tester) async {
    _phone(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: HeroBanner(items: [_item('a', '片')])),
    ));
    await tester.pump();

    // Measure the decorated Container, not the Text inside it. With
    // Row(mainAxisSize.min) the pill hugs its text; the old Wrap-based layout
    // stretched this Container across the whole copy column (~330px).
    final tagContainer = find.ancestor(
      of: find.text('正片'),
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      ),
    );
    expect(tester.getSize(tagContainer).width, lessThan(80));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手机选择站点弹框留 12px 边距，不与屏幕等宽', (tester) async {
    _phone(tester);
    final store = await _store();
    await tester.pumpWidget(StoreScope(
      store: store,
      child: const MaterialApp(home: Scaffold(body: SizedBox())),
    ));
    // showSitePicker awaits the dialog's pop; do NOT await it here or the test
    // hangs waiting for a close that never comes.
    // ignore: unawaited_futures
    showSitePicker(tester.element(find.byType(Scaffold)));
    await tester.pumpAndSettle();

    final dialog = tester.widget<Dialog>(find.byType(Dialog));
    expect(dialog.insetPadding!.left, 12);
    expect(dialog.insetPadding!.right, 12);
    expect(dialog.insetPadding!.top, 24);
    // The Dialog's own box spans the screen; its inner SizedBox is the visible
    // card, which must be 411 - 12*2 wide like the 浏览内容 panel.
    final card = find.ancestor(
      of: find.text('选择站点'),
      matching: find.byWidgetPredicate(
        (w) => w is SizedBox && w.width == double.maxFinite,
      ),
    );
    expect(tester.getSize(card).width, 411 - 24);
  });

  testWidgets('手机历史行宽度占满内容列（与资源页一致）', (tester) async {
    _phone(tester);
    AppStore.seedSampleUserData = true;
    addTearDown(() => AppStore.seedSampleUserData = false);
    final store = await _store();
    expect(store.history, isNotEmpty);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StoreScope(
          store: store,
          child: LcbDetailScope(
            open: (_, {int? episodeIndex}) {},
            child: const HistoryPage(),
          ),
        ),
      ),
    ));
    await tester.pump();

    final title = find.text(store.history.first.title).first;
    final card = find.ancestor(
      of: title,
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      ),
    );
    // 411 - 2*16 page padding. The old hard-coded 347px card left ~48px of
    // empty gutter on each side of a phone.
    expect(tester.getSize(card).width, 411 - 32);
  });
}
