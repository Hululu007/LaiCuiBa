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

/// 平台列表布局：顶部横排（默认）按可用宽度自动换行并折叠 8 个之后的站点，
/// 单列则全部列出。
void main() {
  Future<AppStore> storeWithLayout(String layout) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await store.updateSettings(
      store.settings.copyWith(platformListLayout: layout),
    );
    return store;
  }

  LcbSearch tenSites() {
    final search = LcbSearch(
      sitesProvider: (_) => const [],
      realSearchStream: (keyword, {strict = false}) async* {
        for (var i = 0; i < 10; i++) {
          yield SpiderSearchSite(
            site: '站点$i',
            items: [MediaItem(id: '$i', title: '片$i')],
          );
        }
      },
      canReachSource: () => true,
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

  testWidgets('preset2 folds sites past the first eight', (tester) async {
    final store = await storeWithLayout('preset2');
    await tester.pumpWidget(host(store, tenSites()));
    await tester.pumpAndSettle();

    expect(find.text('还有 2 个站点'), findsOneWidget);
    expect(find.text('站点9'), findsNothing);
  });

  testWidgets('preset2 fits as many chips per row as the width allows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithLayout('preset2');
    final search = tenSites();

    Future<void> pumpAt(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(host(store, search));
      await tester.pumpAndSettle();
    }

    await pumpAt(const Size(1500, 1040));
    final chipWrap = find.byType(Wrap);
    final wideFirst = tester.getTopLeft(
      find.descendant(of: chipWrap, matching: find.text('站点0')),
    );
    final wideLast = tester.getTopLeft(
      find.descendant(of: chipWrap, matching: find.text('站点7')),
    );
    expect(wideLast.dy, wideFirst.dy, reason: '宽屏一行放得下八个站点');

    await pumpAt(const Size(360, 800));
    final narrowFirst = tester.getTopLeft(
      find.descendant(of: chipWrap, matching: find.text('站点0')),
    );
    final narrowLast = tester.getTopLeft(
      find.descendant(of: chipWrap, matching: find.text('站点7')),
    );
    expect(
      narrowLast.dy,
      greaterThan(narrowFirst.dy),
      reason: '窄屏按宽度折行，而不是横向滚动',
    );
  });

  testWidgets('single lists every site without folding', (tester) async {
    final store = await storeWithLayout('single');
    await tester.pumpWidget(host(store, tenSites()));
    await tester.pumpAndSettle();

    expect(find.text('还有 2 个站点'), findsNothing);
    expect(find.text('站点9'), findsOneWidget);
  });

  testWidgets('手机端忽略左侧竖排，始终顶部横排按宽度换行', (tester) async {
    debugMobilePlatformOverride = true;
    addTearDown(() => debugMobilePlatformOverride = null);

    // 即便历史设置里存的是左侧竖排，手机上也没有侧栏可放，必须回到
    // 顶部横排 + 折叠前八个，否则 chip 会拉成一整列。
    final store = await storeWithLayout('single');
    await tester.pumpWidget(host(store, tenSites()));
    await tester.pumpAndSettle();

    expect(find.byType(Wrap), findsOneWidget);
    expect(find.text('还有 2 个站点'), findsOneWidget);
    expect(find.text('站点9'), findsNothing);
  });
}
