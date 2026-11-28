import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/search_state.dart';
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/search_page.dart';

/// 平台列表布局：顶部横排（默认）折叠 8 个之后的站点，单列则全部列出。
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

  testWidgets('single lists every site without folding', (tester) async {
    final store = await storeWithLayout('single');
    await tester.pumpWidget(host(store, tenSites()));
    await tester.pumpAndSettle();

    expect(find.text('还有 2 个站点'), findsNothing);
    expect(find.text('站点9'), findsOneWidget);
  });
}
