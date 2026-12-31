import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/theme.dart';
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/search_page.dart';
import 'package:lai_cui_ba/ui/widgets/group_chips.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart';
import 'package:lai_cui_ba/ui/widgets/search_sources_dialog.dart';

/// 原版对齐：统一 558 外壳；标题旁紫色搜索开关可展开/收起资源搜索框；
/// 一行可左右滑动的分组 tab；每项资源独立灰底圆角卡片。
void main() {
  setUpAll(() => AppStore.seedSampleSource = true);
  tearDownAll(() => AppStore.seedSampleSource = false);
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

  Future<AppStore> groupedStore() async {
    SharedPreferences.setMockInitialValues({'seeded': true});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'g1',
        type: 'tvbox',
        name: '王二小甲',
        url: 'https://example.invalid/wang-a.json',
        groupName: '王二小',
        sites: [SiteInfo(key: 'a', name: '甲站', api: 'a.py')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'g2',
        type: 'py',
        name: '王二小乙',
        url: 'https://example.invalid/wang-b.py',
        groupName: '王二小',
        sites: [SiteInfo(key: 'b', name: '乙站', api: 'b.py')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'g3',
        type: 'cms',
        name: '小虎斑接口',
        url: 'https://example.invalid/hu.json',
        groupName: '小虎斑',
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'g4',
        type: 'tvbox',
        name: '单飞 TVBox',
        url: 'https://example.invalid/solo.json',
        sites: [SiteInfo(key: 'c', name: '丙站', api: 'c.py')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'g5',
        type: 'py',
        name: '单飞脚本',
        url: 'https://example.invalid/solo.py',
        sites: [SiteInfo(key: 'd', name: '丁站', api: 'd.py')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'live-ignored',
        type: 'live',
        name: '直播清单',
        url: 'https://example.invalid/live.m3u',
        channelCount: 12,
      ),
    );
    return store;
  }

  testWidgets('搜索哪些资源沿用统一 558 外壳与独立列表项卡片', (tester) async {
    await openSheet(tester);
    final shell = tester.getRect(find.byKey(searchSourcesSheetKey));
    expect(shell.width, 558);
    expect(find.text('搜索哪些资源'), findsOneWidget);
    // 与其余 LcbDialogShell 弹框一致：标题行与内容之间固定 15px。
    final titleRow = find.ancestor(
      of: find.text('搜索哪些资源'),
      matching: find.byType(SizedBox),
    );
    final tabTop = tester.getRect(
      find.byKey(const ValueKey('search-source-tab-all')),
    ).top;
    expect(tabTop - tester.getRect(titleRow).bottom, LcbDialogShell.titleGap);
    expect(
      find.text('取消选择“全部” (1)'),
      findsOneWidget,
    );
    final card = find.byType(LcbDialogItemCard);
    expect(card, findsOneWidget);
    expect(tester.getSize(card).height, 68);
    final icon = tester.getSize(find.byKey(const ValueKey('search-source-icon')));
    expect(icon.width, 36);
    expect(icon.height, 36);
  });

  testWidgets('资源卡片 key 按资源唯一，兄弟节点不重复', (tester) async {
    final store = await groupedStore();
    await openSheet(tester, store: store);

    // 每行一张独立卡片，key 跟资源走，同一列表内不重复。
    final cards = tester
        .widgetList<LcbDialogItemCard>(find.byType(LcbDialogItemCard))
        .toList();
    expect(cards, hasLength(5));
    final keys = cards.map((card) => card.key).toList();
    expect(keys.toSet(), hasLength(keys.length));
    expect(find.byKey(const ValueKey('search-source-card-g1')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-card-g5')), findsOneWidget);

    // 既有按行定位的 finder 仍然可用。
    expect(find.byKey(const ValueKey('search-source-row')), findsNWidgets(5));
  });

  testWidgets('搜索页选源悬浮按钮与首页分类按钮共用主题色镂空样式', (tester) async {
    await openSheet(tester);
    final fab = find.byKey(const ValueKey('search-sources-fab'));
    final decoration =
        tester.widget<Container>(fab).decoration! as BoxDecoration;
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.color!.a, lessThanOrEqualTo(0.10));
    expect(decoration.color, isNot(LcbColors.card));
    expect(decoration.border!.top.color, LcbColors.primary);
    expect(decoration.border!.top.width, 1.8);
    final icon = tester.widget<Icon>(
      find.descendant(of: fab, matching: find.byType(Icon)),
    );
    expect(icon.color, LcbColors.primary);
    // 锚在搜索页右下角：距右、距底均为 24。
    final page = tester.getRect(find.byType(SearchPage));
    final rect = tester.getRect(fab);
    expect(rect.width, 48);
    expect(page.right - rect.right, 24.0);
    expect(page.bottom - rect.bottom, 24.0);
  });

  testWidgets('标题紫色搜索钮开启/关闭搜索，按名称、地址或类型筛选', (
    tester,
  ) async {
    final store = await groupedStore();
    await openSheet(tester, store: store);
    final toggle = find.byKey(searchSourcesSearchButtonKey);
    expect(find.byKey(searchSourcesSearchFieldKey), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final field = find.byKey(searchSourcesSearchFieldKey);
    expect(field, findsOneWidget);
    expect(find.text('搜索资源名称、地址或类型'), findsOneWidget);
    final titleRow = find.ancestor(
      of: find.text('搜索哪些资源'),
      matching: find.byType(SizedBox),
    );
    expect(
      tester.getRect(field).top - tester.getRect(titleRow).bottom,
      LcbDialogShell.titleGap,
    );

    await tester.enterText(find.byType(TextField).last, 'solo.py');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-source-row')), findsOneWidget);
    expect(find.text('单飞脚本'), findsOneWidget);
    expect(find.text('王二小甲'), findsNothing);
    // 胶囊计数跟着搜索结果走；这张卡不是当前源，默认没被勾选。
    expect(find.text('全选“全部” (1)'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'TVBox');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-source-row')), findsNWidgets(2));
    expect(find.text('王二小甲'), findsOneWidget);
    expect(find.text('单飞 TVBox'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '不存在的关键字');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的资源'), findsOneWidget);

    // 再点一次紫色圆钮收起搜索，筛选也随之清除。
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(searchSourcesSearchFieldKey), findsNothing);
    expect(find.byKey(const ValueKey('search-source-row')), findsNWidgets(5));
  });

  testWidgets('分组 tab 一行横滑、按分组过滤并整组勾选/取消', (tester) async {
    final store = await groupedStore();
    expect(
      store.searchableSourceGroups.map((g) => '${g.name}:${g.count}'),
      ['王二小:2', '小虎斑:1', 'TVBox:1', 'Py:1'],
    );
    await openSheet(tester, store: store);

    expect(find.byKey(const ValueKey('search-source-tab-all')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('search-source-tab-group-王二小')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search-source-tab-group-TVBox')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search-source-tab-group-直播')),
      findsNothing,
    );

    // 鼠标也能左右拖动分组标签条。
    final bar = find.descendant(
      of: find.byKey(searchSourcesSheetKey),
      matching: find.byType(GroupChipsBar),
    );
    final config = tester.widget<ScrollConfiguration>(
      find.descendant(of: bar, matching: find.byType(ScrollConfiguration)),
    );
    expect(config.behavior.dragDevices, contains(PointerDeviceKind.mouse));

    await tester.tap(find.byKey(const ValueKey('search-source-tab-group-王二小')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-source-row')), findsNWidgets(2));
    // 默认只勾当前源（g1 是第一个加入的源），所以这一组还没被全选。
    expect(find.text('全选“王二小” (2)'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.checkmark_alt), findsOneWidget);

    // 整组全选：本组两项都勾上，pill 翻成「取消选择」。
    await tester.tap(find.byKey(searchSourcesSelectAllKey));
    await tester.pumpAndSettle();
    expect(find.text('取消选择“王二小” (2)'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.checkmark_alt), findsNWidgets(2));

    // 整组取消：只清掉本组，但空集合由当前源兜底，不会把选择清空。
    await tester.tap(find.byKey(searchSourcesSelectAllKey));
    await tester.pumpAndSettle();
    expect(find.text('全选“王二小” (2)'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.checkmark_alt), findsOneWidget);

    // 回到「全部」：只剩兜底保留的当前源，其余分组没被带上。
    await tester.tap(find.byKey(const ValueKey('search-source-tab-all')));
    await tester.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.checkmark_alt), findsOneWidget);
    expect(find.text('全选“全部” (5)'), findsOneWidget);
  });

  testWidgets('直播源不出现在搜索源列表里，影视源仍可勾选', (tester) async {
    SharedPreferences.setMockInitialValues({'seeded': true});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'iptv-test',
        type: 'live',
        name: '自家 IPTV',
        url: 'http://example.com/live.m3u',
        channelCount: 12,
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'vod-test',
        type: 'cat',
        name: '测试影视源',
        url: 'http://example.com/cat.json',
        sites: [SiteInfo(key: 'a', name: '甲站', api: 'a.py')],
      ),
    );

    expect(store.searchableSources.map((s) => s.id), contains('vod-test'));
    expect(store.searchableSources.map((s) => s.id), isNot(contains('iptv-test')));

    await openSheet(tester, store: store);
    expect(find.text('自家 IPTV'), findsNothing);
    expect(find.text('测试影视源'), findsOneWidget);
    // 文案也不能再宣称直播能单独搜索。
    expect(find.textContaining('直播、网络挂载'), findsNothing);
  });

  testWidgets('只有直播源时给诚实空态，不摆空的勾选列表', (tester) async {
    SharedPreferences.setMockInitialValues({'seeded': true});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'iptv-only',
        type: 'live',
        name: '仅有的直播源',
        url: 'http://example.com/live.m3u',
        channelCount: 8,
      ),
    );
    expect(store.searchableSources, isEmpty);

    await openSheet(tester, store: store);
    expect(find.byKey(const ValueKey('search-source-row')), findsNothing);
    expect(find.byKey(searchSourcesSelectAllKey), findsNothing);
    expect(find.text('还没有可搜索的影视资源'), findsOneWidget);
    expect(
      find.text('直播频道不支持按片名搜索，请先添加影视资源。'),
      findsOneWidget,
    );
  });

  testWidgets('默认只勾当前源，取消全部兜底保留当前源，pill 互斥切换', (tester) async {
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
    // 把当前源设成最后加入的那个，证明兜底留的是当前源而不是列表第一个。
    await store.selectSource('extra-src-1');
    final count = store.sources.length;
    expect(count, greaterThanOrEqualTo(3));
    await openSheet(tester, store: store);

    final tick = find.byIcon(CupertinoIcons.checkmark_alt);
    final clearAll = find.text('取消选择“全部” ($count)');
    final selectAll = find.text('全选“全部” ($count)');
    final rows = find.byKey(const ValueKey('search-source-row'));

    // 进入搜索页默认只勾当前源（extra-src-1，不是列表第一个）。
    expect(tick, findsOneWidget);
    expect(selectAll, findsOneWidget);
    expect(clearAll, findsNothing);
    final currentCard = find.ancestor(
      of: tick,
      matching: find.byType(LcbDialogItemCard),
    );
    expect(
      find.descendant(of: currentCard, matching: find.text('追加源1')),
      findsOneWidget,
    );

    // 全选“全部” -> 全部勾上，pill 翻成互斥的「取消选择“全部”」。
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(count));
    expect(clearAll, findsOneWidget);
    expect(find.byIcon(CupertinoIcons.minus_circle), findsOneWidget);

    // 取消全部 -> 兜底保留当前源，pill 翻回「全选“全部”」。
    await tester.tap(clearAll);
    await tester.pumpAndSettle();
    expect(tick, findsOneWidget);
    expect(clearAll, findsNothing);
    expect(selectAll, findsOneWidget);
    expect(find.byIcon(CupertinoIcons.check_mark_circled), findsOneWidget);
    final fallbackCard = find.ancestor(
      of: tick,
      matching: find.byType(LcbDialogItemCard),
    );
    expect(
      find.descendant(of: fallbackCard, matching: find.text('追加源1')),
      findsOneWidget,
    );

    // 唯一勾选的源不许再取消（搜索至少要保留一个源）。
    await tester.tap(find.text('追加源1'));
    await tester.pumpAndSettle();
    expect(tick, findsOneWidget);

    // 勾上第二个 -> 2 个勾选，pill 仍是「全选“全部”」。
    await tester.tap(find.text('追加源0'));
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(2));
    expect(selectAll, findsOneWidget);

    // 全选“全部” -> 恢复全选，pill 翻回「取消选择“全部”」。
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(count));
    expect(clearAll, findsOneWidget);

    // 部分取消一个 -> pill 又翻成「全选“全部”」。
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    expect(tick, findsNWidgets(count - 1));
    expect(selectAll, findsOneWidget);
  });
}
