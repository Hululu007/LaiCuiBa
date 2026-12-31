import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart';

/// 详情页影视说明：
/// - 桌面端默认最多展示 3 行（原版行为，此前错成了 2 行）；
/// - 3 行放不下时末尾出现「展开 >>」文字按钮，点击弹出完整说明弹框；
/// - 弹框正文不得带 ellipsis（maxLines 为 null 时 ellipsis 会被当成单行
///   截断，「展开」后只剩一行就是踩了这个坑）；
/// - 3 行放得下时不出现按钮。
void main() {
  // 一段远超 3 行的简介（约 500 字，纯中文无换行）。
  final longOverview = '改编自番茄小说的作品。' * 40;

  MediaItem makeItem({String? overview}) => MediaItem(
        id: 'detail-overview',
        title: '示例影片',
        posterSeed: 1,
        latest: '第24集',
        year: 2026,
        area: '中国大陆',
        overview: overview ?? longOverview,
        categories: const ['国产', '剧集'],
        episodes: List.generate(24, (i) => '第${i + 1}集'),
      );

  Future<void> pumpDetail(
    WidgetTester tester,
    MediaItem item, {
    double width = 1840,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: await AppStore.load(),
          child: DetailPage(item: item),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('简介超 3 行时出现「展开 >>」，点击弹出完整说明', (tester) async {
    await pumpDetail(tester, makeItem());

    expect(find.text('展开 >>'), findsOneWidget);

    await tester.tap(find.text('展开 >>'));
    await tester.pumpAndSettle();

    expect(find.text('简介'), findsOneWidget);
    // 弹框正文是多行完整简介：不允许出现「ellipsis 无 maxLines = 单行」的
    // 截断形态（正文 RichText 要么不限行数、要么不带 ellipsis）。
    // 只看弹框外壳内的正文（详情页自身也包在 SingleChildScrollView 里，
    // 不能拿全页查找）。
    final shell = find.byType(LcbDialogShell);
    final bodyTexts = tester.widgetList<RichText>(
      find.descendant(
        of: find.descendant(
          of: shell,
          matching: find.byType(SingleChildScrollView),
        ),
        matching: find.byType(RichText),
      ),
    );
    expect(bodyTexts, isNotEmpty);
    for (final t in bodyTexts) {
      final span = t.text;
      final plain = span is TextSpan ? span.toPlainText() : '';
      final singleLineClamped = t.maxLines == 1 ||
          (t.maxLines == null && t.overflow == TextOverflow.ellipsis);
      expect(singleLineClamped, isFalse,
          reason: '弹框正文被单行截断，展开等于没展开 — '
              'maxLines=${t.maxLines} overflow=${t.overflow} text=${plain.substring(0, plain.length.clamp(0, 20))}');
    }
  });

  testWidgets('简介 3 行内放得下时不出现「展开 >>」', (tester) async {
    await pumpDetail(
      tester,
      makeItem(overview: '这是一段很短的简介，一行就放得下。'),
    );

    expect(find.text('展开 >>'), findsNothing);
  });
}
