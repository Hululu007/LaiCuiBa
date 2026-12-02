import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';

/// The live list's channels are the front page. A source can be detected as
/// "9 个频道" on its card and still leave the home screen saying there is no
/// source, so this walks the whole path: source list -> store -> rails.
void main() {
  setUp(() {
    AppStore.seedSampleUserData = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('选中的直播源在首页画出频道，而不是空态', (tester) async {
    final store = await AppStore.load();
    store.liveTextStub = (url) async => (
      text: '#EXTM3U\n'
          '#EXTINF:-1 group-title="测试分组",测试频道\n'
          'https://cdn.example/live/test.m3u8\n',
      latencyMs: 12,
      error: null,
    );
    final id = await store.addSource(
      const SourceInfo(
        id: 'live-1',
        type: 'live',
        name: '测试直播',
        url: 'https://example.com/live.m3u',
      ),
    );
    await store.selectSource(id);

    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(store: store, child: const HomePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有可用的来源'), findsNothing);
    expect(find.text('测试频道'), findsWidgets);
    expect(find.text('测试分组'), findsWidgets);
  });

  testWidgets('直播源拉不到列表时说明原因，不回落空态', (tester) async {
    final store = await AppStore.load();
    store.liveTextStub = (url) async => (
      text: null,
      latencyMs: 8,
      error: '网络超时',
    );
    final id = await store.addSource(
      const SourceInfo(
        id: 'live-2',
        type: 'live',
        name: '坏掉的直播',
        url: 'https://example.com/bad.m3u',
      ),
    );
    await store.selectSource(id);

    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(store: store, child: const HomePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有可用的来源'), findsNothing);
    expect(find.textContaining('没有答上来'), findsOneWidget);
  });
}
