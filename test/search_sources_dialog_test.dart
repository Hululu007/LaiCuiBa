import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';

/// 1.1.9 取证的像素基线（1360×859 客户区实测，弹框是固定像素、不随窗口缩放）：
/// 卡片 558×561；pill 与资源行左距 16；标题旁搜索圆钮 32；资源行高 68、图标方块 36。
/// 这些值都不该在后续重构里漂移。
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> openSheet(WidgetTester tester, {AppStore? store}) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(LcbApp(store: store ?? await AppStore.load()));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('搜索...'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-sources-fab')));
    await tester.pumpAndSettle();
  }

  testWidgets('搜索哪些资源弹框是 558×561 的固定卡片', (tester) async {
    await openSheet(tester);
    final sheet = tester.widget<SizedBox>(
      find.byKey(const ValueKey('search-sources-sheet')),
    );
    expect(sheet.width, 558);
    expect(sheet.height, 561);
    expect(find.text('搜索哪些资源'), findsOneWidget);
    expect(find.text('取消全部'), findsOneWidget);
  });

  testWidgets('资源行高 68、图标方块 36，对齐 1.1.9', (tester) async {
    await openSheet(tester);
    final row = tester.getSize(find.byKey(const ValueKey('search-source-row')));
    expect(row.height, 68);
    final icon = tester.getSize(find.byKey(const ValueKey('search-source-icon')));
    expect(icon.width, 36);
    expect(icon.height, 36);
  });

  testWidgets('标题右侧只留关闭钮，不放会引起歧义的搜索图标', (tester) async {
    await openSheet(tester);
    expect(find.byKey(const ValueKey('search-sources-search-button')), findsNothing);
    expect(find.byIcon(CupertinoIcons.xmark), findsOneWidget);
  });

  testWidgets('取消全部保留第一个，pill 互斥切换，最后一个源不许取消', (
    tester,
  ) async {
    final store = await AppStore.load();
    for (var i = 0; i < 2; i++) {
      await store.addSource(
        SourceInfo(
          id: 'extra-src-$i',
          type: 'cat',
          name: '追加源$i',
          url: 'http://example.com/$i',
          sites: const [SiteInfo(key: 'a', name: '甲站', api: 'a.py')],
        ),
      );
    }
    final count = store.sources.length;
    expect(count, greaterThanOrEqualTo(2));
    await openSheet(tester, store: store);

    final tick = find.byIcon(CupertinoIcons.checkmark_alt);
    final clearAll = find.text('取消全部');
    final selectAll = find.text('选择全部');
    final rows = find.byKey(const ValueKey('search-source-row'));

    // 初始全部勾选，pill 是「取消全部」
    expect(tick, findsNWidgets(count));
    expect(clearAll, findsOneWidget);
    expect(selectAll, findsNothing);
    expect(find.byIcon(CupertinoIcons.minus_circle), findsOneWidget);

    // 取消全部 -> 保留第一个，pill 翻成互斥的「选择全部」，图标换成圈中对号
    await tester.tap(clearAll);
    await tester.pumpAndSettle();
    expect(tick, findsOneWidget);
    expect(clearAll, findsNothing);
    expect(selectAll, findsOneWidget);
    expect(find.byIcon(CupertinoIcons.check_mark_circled), findsOneWidget);

    // 唯一勾选的源不许再取消（搜索至少要保留一个源）
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    expect(tick, findsOneWidget);

    // 勾上第二个 -> 2 个勾选，pill 仍是「选择全部」
    await tester.tap(rows.at(1));
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(2));
    expect(selectAll, findsOneWidget);

    // 选择全部 -> 恢复全选，pill 翻回「取消全部」
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(count));
    expect(clearAll, findsOneWidget);

    // 部分取消一个 -> pill 又翻成「选择全部」
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(count - 1));
    expect(selectAll, findsOneWidget);
  });
}
