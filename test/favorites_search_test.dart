import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/follow_calendar_page.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('收藏搜索开关只在打开时保留查询词', () async {
    final store = await AppStore.load();
    expect(store.favoritesSearchOpen, isFalse);
    store.toggleFavoritesSearch();
    store.setFavoritesQuery('尚公主');
    expect(store.favoritesSearchOpen, isTrue);
    expect(store.favoritesQuery, '尚公主');
    store.toggleFavoritesSearch();
    expect(store.favoritesSearchOpen, isFalse);
    expect(store.favoritesQuery, '');
  });

  testWidgets('追剧页未登录时如实空态并指向账号管理', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: store,
          child: const Scaffold(body: FollowCalendarPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有登录 Trakt 或 Bangumi'), findsOneWidget);
    expect(find.textContaining('设置 → 账号管理'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
  });
}
