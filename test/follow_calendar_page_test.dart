import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/follow_client.dart';
import 'package:lai_cui_ba/services/short_drama_follow.dart';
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

  testWidgets('没登录账号也能看短剧追更，检查走真实详情并清红点', (tester) async {
    final store = await AppStore.load();
    await store.addShortDramaFollow(const ShortDramaFollow(
      key: 'short-drama|site-a|vod-1',
      title: '短剧一',
      siteKey: 'site-a',
      vodId: 'vod-1',
      episode: 3,
      hasUpdate: true,
    ));
    store.detailStub = (item) async => MediaItem(
          id: item.id,
          title: item.title,
          siteKey: item.siteKey,
          episodes: const ['第1集', '第2集', '第3集', '第4集', '第5集'],
        );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreScope(
            store: store,
            child: const FollowCalendarPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('短剧追更  1 部'), findsOneWidget);
    expect(find.textContaining('已记录 3 集'), findsOneWidget);
    expect(store.hasUnreadShortDramaUpdate, isTrue);

    await tester.tap(find.text('立即检查短剧更新'));
    await tester.pumpAndSettle();

    expect(store.shortDramaFollows.single.episode, 5);
    expect(store.hasUnreadShortDramaUpdate, isFalse);
    expect(find.textContaining('发现 1 部短剧有更新'), findsOneWidget);
  });
}
