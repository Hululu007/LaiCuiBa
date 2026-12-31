import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/core/theme.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';

/// 1.1.9 的选集筛选按钮不靠选中底色表达状态：
/// - 「原集名」切到原集名后文字变「整理后」，方便切回去；
/// - 「正序」切成「倒序」，同时分页标签从 1-20 / 21-40 变成 40-21 / 20-1。
void main() {
  setUp(() => LcbColors.applyTheme());
  tearDown(() => LcbColors.applyTheme());

  Future<void> pumpDetail(WidgetTester tester, {double width = 1400}) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: store,
          child: DetailPage(
            item: MediaItem(
              id: 'detail-filter-toggle',
              title: '尚公主',
              posterSeed: 1,
              episodes: List.generate(40, (i) => '第${i + 1}集'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Color chipFill(WidgetTester tester, String label) {
    final container = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      ),
    ).first;
    return (tester.widget<Container>(container).decoration! as BoxDecoration)
        .color!;
  }

  testWidgets('两个筛选按钮只换文字不换底色，倒序翻转分页标签', (tester) async {
    await pumpDetail(tester);

    for (final label in ['原集名', '正序']) {
      final text = find.text(label);
      expect(text, findsOneWidget);
      expect(tester.widget<Text>(text).style?.fontWeight, FontWeight.w600,
          reason: '$label 应加粗');
    }
    expect(find.text('1-20'), findsOneWidget);
    expect(find.text('21-40'), findsOneWidget);
    final nameFill = chipFill(tester, '原集名');
    final sortFill = chipFill(tester, '正序');
    expect(nameFill, LcbColors.searchFill);
    expect(sortFill, LcbColors.searchFill);

    await tester.tap(find.text('原集名'));
    await tester.pump();
    expect(find.text('原集名'), findsNothing);
    expect(find.text('整理后'), findsOneWidget);
    expect(chipFill(tester, '整理后'), nameFill);

    await tester.tap(find.text('正序'));
    await tester.pump();
    expect(find.text('正序'), findsNothing);
    expect(find.text('倒序'), findsOneWidget);
    expect(chipFill(tester, '倒序'), sortFill);

    for (final label in ['整理后', '倒序', '定位', '共 40 集']) {
      final text = find.text(label);
      expect(text, findsOneWidget, reason: '$label 应出现在选集工具栏');
      final style = tester.widget<Text>(text).style!;
      expect(style.fontWeight, FontWeight.w600, reason: '$label 应加粗');
    }
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      final value = text.data ?? '';
      if (value.contains('荐片') || value.contains('线路')) {
        expect(text.style?.fontWeight, FontWeight.w600,
            reason: '$value 应加粗');
      }
    }

    expect(find.text('1-20'), findsNothing);
    expect(find.text('21-40'), findsNothing);
    expect(find.text('40-21'), findsOneWidget);
    expect(find.text('20-1'), findsOneWidget);
    expect(
      tester.getRect(find.text('40-21')).left,
      lessThan(tester.getRect(find.text('20-1')).left),
      reason: '倒序后第一页应显示 40-21，而不是把每页标签倒着写',
    );
  });

  testWidgets('手机端筛选行固定一行：横向滚动不换行', (tester) async {
    await pumpDetail(tester, width: 400);

    // 手机端（<650）筛选项收进一条横向滚动行，全部 chip 同一水平线。
    expect(
      find.descendant(
        of: find.byType(DetailPage),
        matching: find.byWidgetPredicate(
          (w) => w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
      ),
      findsWidgets,
      reason: '手机端筛选行应可左右滑动',
    );
    // 切换/定位三个钮在手机端只留图标（32px 方形胶囊），不再有文字。
    final iconOnlyIcons = [
      CupertinoIcons.sparkles,
      CupertinoIcons.arrow_up_arrow_down,
      CupertinoIcons.scope,
    ];
    final tops = <double>{};
    for (final icon in iconOnlyIcons) {
      final iconFinder = find.byIcon(icon);
      expect(iconFinder, findsOneWidget);
      final container = tester.widget<Container>(find.ancestor(
        of: iconFinder,
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration is BoxDecoration,
        ),
      ).first);
      expect(container.constraints?.maxWidth, 32,
          reason: '手机端筛选钮应为 32px 图标胶囊');
      tops.add(tester.getTopLeft(iconFinder).dy);
    }
    expect(find.text('原集名'), findsNothing);
    expect(find.text('定位'), findsNothing);
    expect(tops.length, 1, reason: '筛选项不应换行，应固定在一行内横滑');

    // 切换钮的状态改由图标着色表达：默认灰色，切到「整理后」变主题紫。
    Color iconColor(IconData data) =>
        tester.widget<Icon>(find.byIcon(data)).color!;
    expect(iconColor(CupertinoIcons.sparkles), LcbColors.primaryDim);
    await tester.tap(find.byIcon(CupertinoIcons.sparkles));
    await tester.pump();
    expect(iconColor(CupertinoIcons.sparkles),
        LcbColors.primary, reason: '整理后激活态图标应变主题紫');

    // 手机端动作按钮（下载/收藏/评论）同样固定一行横滑，不折成多行。
    final actionTops = ['下载', '收藏', '评论']
        .map((l) => tester.getTopLeft(find.text(l)).dy)
        .toSet();
    expect(actionTops.length, 1, reason: '动作按钮不应换行，应固定在一行内横滑');
  });
}
