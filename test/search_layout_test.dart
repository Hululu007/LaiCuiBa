import 'dart:async';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/platform_info.dart';
import 'package:lai_cui_ba/core/search_state.dart';
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/search_page.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogShell;
import 'package:lai_cui_ba/ui/widgets/select_platform_dialog.dart';

/// 平台列表布局对齐 1.1.9：顶部横排把所有站点胶囊放在严格一行，超出宽度
/// 可左右滑动（含桌面鼠标拖动）；右侧圆钮弹出「选择平台」双列弹框。
void main() {
  Future<AppStore> storeWithLayout(String layout) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await store.updateSettings(
      store.settings.copyWith(platformListLayout: layout),
    );
    return store;
  }

  LcbSearch sitesSearch(int count) {
    final search = LcbSearch(
      sitesProvider: (_) => const [],
      realSearchStream: (keyword, {strict = false, onProgress, selection}) async* {
        for (var i = 0; i < count; i++) {
          yield SpiderSearchSite(
            site: '站点$i',
            items: [MediaItem(id: '$i', title: '片$i')],
          );
        }
      },
      canReachSource: (_) => true,
    );
    search.setQuery('测试');
    search.submit();
    return search;
  }

  Widget host(AppStore store, LcbSearch search) => StoreScope(
    store: store,
    child: LcbSearchScope(
      search: search,
      child: const MaterialApp(home: Scaffold(body: SearchPage())),
    ),
  );

  Finder siteChip(int i) => find.byKey(ValueKey('site-chip-站点$i'));

  testWidgets('顶部横排严格一行列出全部站点，超出宽度可鼠标左右滑动', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1240, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithLayout('preset2');
    await tester.pumpWidget(host(store, sitesSearch(18)));
    await tester.pumpAndSettle();

    expect(find.textContaining('还有 '), findsNothing);
    expect(find.byType(Wrap), findsNothing, reason: '折叠尾标已移除，不再折行');
    final chips = List.generate(18, siteChip);
    for (final chip in chips) {
      expect(chip, findsOneWidget);
    }
    final dy = tester.getTopLeft(chips.first).dy;
    for (final chip in chips) {
      expect(tester.getTopLeft(chip).dy, closeTo(dy, 1));
    }

    final scrollFinder = find.byType(SingleChildScrollView).first;
    final scroll = tester.widget<SingleChildScrollView>(scrollFinder);
    expect(scroll.scrollDirection, Axis.horizontal);
    final config = ScrollConfiguration.of(tester.element(scrollFinder));
    expect(config.dragDevices, contains(PointerDeviceKind.mouse));

    await tester.drag(
      siteChip(0),
      const Offset(-400, 0),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pumpAndSettle();
    final pixels = tester
        .state<ScrollableState>(
          find.descendant(
            of: scrollFinder,
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    expect(pixels, greaterThan(0));
  });

  testWidgets('窄屏同样列出全部站点并横向滑动，不减少站点', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithLayout('preset2');
    await tester.pumpWidget(host(store, sitesSearch(10)));
    await tester.pumpAndSettle();

    expect(find.byType(Wrap), findsNothing);
    expect(find.textContaining('还有 '), findsNothing);
    final firstDy = tester.getTopLeft(siteChip(0)).dy;
    for (var i = 0; i < 10; i++) {
      expect(siteChip(i), findsOneWidget);
      expect(tester.getTopLeft(siteChip(i)).dy, closeTo(firstDy, 1));
    }
  });

  testWidgets('single 竖排列出全部站点，不出现折叠尾标', (tester) async {
    final store = await storeWithLayout('single');
    await tester.pumpWidget(host(store, sitesSearch(10)));
    await tester.pumpAndSettle();

    expect(find.textContaining('还有 '), findsNothing);
    expect(siteChip(9), findsOneWidget);
    expect(find.byKey(const ValueKey('site-expand-toggle')), findsNothing);
  });

  testWidgets('手机端忽略左侧竖排，始终顶部横排严格一行', (tester) async {
    debugMobilePlatformOverride = true;
    addTearDown(() => debugMobilePlatformOverride = null);

    final store = await storeWithLayout('single');
    await tester.pumpWidget(host(store, sitesSearch(10)));
    await tester.pumpAndSettle();

    expect(find.byType(Wrap), findsNothing, reason: '顶部横排不折行');
    expect(find.textContaining('还有 '), findsNothing);
    final firstDy = tester.getTopLeft(siteChip(0)).dy;
    for (var i = 0; i < 10; i++) {
      expect(siteChip(i), findsOneWidget);
      expect(tester.getTopLeft(siteChip(i)).dy, closeTo(firstDy, 1));
    }
  });

  testWidgets('右侧圆钮弹出「选择平台」双列弹框，选中平台后立即筛选', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1240, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithLayout('preset2');
    final search = sitesSearch(18);
    await tester.pumpWidget(host(store, search));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('site-expand-toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(selectPlatformDialogShellKey), findsOneWidget);
    expect(
      tester.getRect(find.byKey(selectPlatformDialogShellKey)).width,
      558,
      reason: '弹框统一走 558 外壳',
    );
    expect(find.byType(LcbDialogShell), findsOneWidget);
    expect(find.text('选择平台'), findsOneWidget);
    expect(find.byKey(selectPlatformAllKey), findsOneWidget);
    for (var i = 0; i < 18; i++) {
      expect(find.byKey(selectPlatformSiteKey('站点$i')), findsOneWidget);
    }
    // 两列等宽卡片，同行两张卡片的 top 相同、left 不同。
    final allRect = tester.getRect(find.byKey(selectPlatformAllKey));
    final firstRect = tester.getRect(
      find.byKey(selectPlatformSiteKey('站点0')),
    );
    expect(allRect.top, firstRect.top);
    expect(firstRect.left, greaterThan(allRect.right));

    await tester.tap(find.byKey(selectPlatformSiteKey('站点9')));
    await tester.pumpAndSettle();

    expect(find.byKey(selectPlatformDialogShellKey), findsNothing);
    expect(search.site, '站点9');
    expect(find.byKey(const ValueKey('site-chip-站点9')), findsOneWidget);
    expect(find.byKey(const ValueKey('site-expand-toggle')), findsOneWidget);

    // 再打开弹框点「全部」，恢复全站筛选。
    await tester.tap(find.byKey(const ValueKey('site-expand-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(selectPlatformAllKey));
    await tester.pumpAndSettle();
    expect(search.site, isNull);
  });

  testWidgets('手机端「选择平台」弹框同样保持两列卡片', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithLayout('preset2');
    await tester.pumpWidget(host(store, sitesSearch(8)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('site-expand-toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(selectPlatformDialogShellKey), findsOneWidget);
    final allRect = tester.getRect(find.byKey(selectPlatformAllKey));
    final firstRect = tester.getRect(
      find.byKey(selectPlatformSiteKey('站点0')),
    );
    expect(allRect.top, firstRect.top, reason: '手机端也是两列并排');
    expect(firstRect.left, greaterThan(allRect.right));
  });

  testWidgets('加载过程中按真实 fan-out 进度显示「还有 N 个站点」', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1240, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = StreamController<SpiderSearchSite>();
    final search = LcbSearch(
      sitesProvider: (_) => const [],
      realSearchStream: (keyword, {strict = false, onProgress, selection}) {
        onProgress?.call(1, 145);
        controller.add(
          const SpiderSearchSite(
            site: '盘慢|集合',
            items: [MediaItem(id: 'p1', title: '片1')],
          ),
        );
        onProgress?.call(2, 145);
        return controller.stream;
      },
      canReachSource: (_) => true,
    );
    search.setQuery('测试');
    search.submit();

    final store = await storeWithLayout('preset2');
    await tester.pumpWidget(host(store, search));
    await tester.pump(const Duration(milliseconds: 50));

    // 两个站点已响应（其中有结果的 1 个生成胶囊），还有 143 个站点在等。
    expect(search.searchTotal, 145);
    expect(search.searchDone, 2);
    expect(search.searchPending, 143);
    expect(find.text('全部 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('site-chip-盘慢|集合')), findsOneWidget);
    expect(find.text('还有 143 个站点'), findsOneWidget);

    // 流结束后剩余提示消失。
    await controller.close();
    await tester.pumpAndSettle();
    expect(find.textContaining('还有 '), findsNothing);
    expect(search.searchPending, 0);
    search.dispose();
  });

  group('站点 chip 过滤空结果', () {
    Widget hostWithGroups(AppStore store, List<SpiderSearchSite> groups) {
      final search = LcbSearch(
        sitesProvider: (_) => const [],
        realSearchStream: (keyword, {strict = false, onProgress, selection}) async* {
          for (final group in groups) {
            yield group;
          }
        },
        canReachSource: (_) => true,
      );
      search.setQuery('测试');
      search.submit();
      return StoreScope(
        store: store,
        child: LcbSearchScope(
          search: search,
          child: const MaterialApp(home: Scaffold(body: SearchPage())),
        ),
      );
    }

    testWidgets('无结果的站点不生成 chip，有结果的站点保留', (tester) async {
      final store = await storeWithLayout('preset2');
      await tester.pumpWidget(
        hostWithGroups(store, const [
          SpiderSearchSite(site: '空站点甲', items: []),
          SpiderSearchSite(
            site: '有结果',
            items: [MediaItem(id: '1', title: '片1')],
          ),
          SpiderSearchSite(site: '空站点乙', items: []),
        ]),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('site-chip-有结果')), findsOneWidget);
      expect(find.byKey(const ValueKey('site-chip-空站点甲')), findsNothing);
      expect(find.byKey(const ValueKey('site-chip-空站点乙')), findsNothing);
    });

    testWidgets('全部空结果时走无结果空态，不显示任何站点 chip', (tester) async {
      final store = await storeWithLayout('preset2');
      await tester.pumpWidget(
        hostWithGroups(store, const [
          SpiderSearchSite(site: '空站点甲', items: []),
          SpiderSearchSite(site: '空站点乙', items: []),
        ]),
      );
      await tester.pumpAndSettle();

      // 全部站点都空 → outcome.isEmpty → 走「没有找到相关影视」空态，
      // 整个 chip 行都不渲染，自然不会出现「站点 0」。
      expect(find.text('没有找到相关影视'), findsOneWidget);
      expect(find.textContaining('空站点'), findsNothing);
      expect(find.byKey(const ValueKey('site-expand-toggle')), findsNothing);
    });
  });
}
