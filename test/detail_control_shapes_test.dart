import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';

/// 详情页按原版对齐后的控件形状：
/// - 顶部 6 个动作是圆角矩形 r12 / h42，主次靠填充色而不是形状；
/// - 分页 1-20 / 21-40 是胶囊 r18 / h36，窄屏保持等分半行；
/// - 集号 chip 仍是圆角矩形 r12 / h44，与分页胶囊区分。
void main() {
  MediaItem makeItem() => MediaItem(
        id: 'detail-shapes',
        title: '谷雨',
        posterSeed: 1,
        latest: '第30集',
        year: 2026,
        area: '中国大陆',
        overview: '1994年春江市税务局稽查员与刑警因一起假发票案相识。',
        categories: const ['剧情', '悬疑'],
        actors: const ['演员1', '演员2'],
        episodes: List.generate(30, (i) => '第${i + 1}集'),
      );

  Future<void> pumpDetail(WidgetTester tester, double width) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: await AppStore.load(),
          child: DetailPage(item: makeItem()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  List<Container> boxesOfHeight(WidgetTester tester, double height) =>
      tester
          .widgetList<Container>(
            find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.constraints?.maxHeight == height &&
                  w.decoration is BoxDecoration,
            ),
          )
          .toList();

  BorderRadiusGeometry? radiusOf(Container c) =>
      (c.decoration as BoxDecoration).borderRadius;

  testWidgets('顶部 6 个动作按钮是圆角矩形 r12 / h42，不是胶囊', (tester) async {
    await pumpDetail(tester, 1840);

    final actions = boxesOfHeight(tester, 42);
    expect(actions, hasLength(6));
    for (final c in actions) {
      expect(radiusOf(c), BorderRadius.circular(12),
          reason: '原版顶部动作是圆角矩形，主次不靠形状表达');
    }
  });

  testWidgets('分页 1-20 / 21-40 是胶囊 r18 / h36', (tester) async {
    await pumpDetail(tester, 1840);

    final pages = boxesOfHeight(tester, 36);
    expect(pages, hasLength(2));
    for (final c in pages) {
      expect(radiusOf(c), BorderRadius.circular(18),
          reason: '36 高的胶囊半径应为高度一半');
    }
  });

  testWidgets('窄屏分页胶囊保持等分半行', (tester) async {
    await pumpDetail(tester, 390);

    final pages = boxesOfHeight(tester, 36);
    expect(pages, hasLength(2));
    for (final c in pages) {
      expect(radiusOf(c), BorderRadius.circular(18));
    }
    final sizes = [
      for (final c in pages) tester.getSize(find.byWidget(c)),
    ];
    expect(sizes[0].width, closeTo(sizes[1].width, 0.01),
        reason: '窄屏两个分页胶囊应等分一行');
    expect(sizes[0].width, greaterThan(100));
  });

  testWidgets('集号 chip 保持圆角矩形 r12 / h44', (tester) async {
    await pumpDetail(tester, 1840);

    final chips = boxesOfHeight(tester, 44);
    expect(chips, hasLength(20), reason: '第一页 20 集');
    for (final c in chips) {
      expect(radiusOf(c), BorderRadius.circular(12));
    }
  });
}
