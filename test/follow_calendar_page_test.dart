import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/follow_client.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/follow_calendar_page.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<AppStore> loggedInStore() async {
    final store = await AppStore.load();
    await store.saveFollowAccount(const FollowAccount(
      platform: FollowPlatform.trakt,
      accessToken: 'TOKEN',
      username: 'lcb',
    ));
    return store;
  }

  testWidgets('已登录时拉取并展示真实日历更新', (tester) async {
    final store = await loggedInStore();
    var fetched = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreScope(
            store: store,
            child: FollowCalendarPage(
              clientFactory: (account) => FollowClient(
                platform: account.platform,
                token: account.accessToken,
                requestBody: (uri, method, headers, body) async {
                  fetched++;
                  return '[{"air_date":"2026-12-04","show":{"title":"某剧","ids":{"trakt":42}},'
                      '"episode":{"season":2,"number":5,"title":"第五集"}}]';
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fetched, 1);
    expect(find.text('某剧'), findsOneWidget);
    expect(find.textContaining('S2E5'), findsOneWidget);
    expect(find.textContaining('追更中'), findsOneWidget);
  });

  testWidgets('已登录但没有更新时如实空态', (tester) async {
    final store = await loggedInStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreScope(
            store: store,
            child: FollowCalendarPage(
              clientFactory: (account) => FollowClient(
                platform: account.platform,
                token: account.accessToken,
                requestBody: (uri, method, headers, body) async => '[]',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('没有追更的剧集更新'), findsOneWidget);
  });
}
