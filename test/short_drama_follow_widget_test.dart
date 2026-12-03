import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/short_drama_follow.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/detail_action_dialogs.dart';

MediaItem _item() => const MediaItem(
      id: 'vod-7',
      title: '短剧七',
      siteKey: 'site-a',
      episodes: ['第1集', '第2集', '第3集'],
      latest: '更新至第3集',
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('详情页追更可选短剧，加入后写进本机快照', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreScope(
            store: store,
            child: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showFollowDialog(
                  context,
                  '短剧七',
                  store: store,
                  item: _item(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('短剧'), findsOneWidget);
    expect(find.text('平台'), findsOneWidget);

    await tester.tap(find.text('短剧'));
    await tester.pumpAndSettle();
    expect(find.text('已加入短剧追更'), findsOneWidget);
    expect(store.shortDramaFollows, hasLength(1));
    expect(store.shortDramaFollows.single.episode, 3);
  });

  testWidgets('已加入时再选短剧显示取消，取消后从列表移除', (tester) async {
    final store = await AppStore.load();
    await store.addShortDramaFollow(ShortDramaFollow.fromMedia(
      _item(),
      nowMs: 1,
    ));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreScope(
            store: store,
            child: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showFollowDialog(
                  context,
                  '短剧七',
                  store: store,
                  item: _item(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('短剧'));
    await tester.pumpAndSettle();
    expect(find.text('已取消短剧追更'), findsOneWidget);
    expect(store.shortDramaFollows, isEmpty);
  });
}
