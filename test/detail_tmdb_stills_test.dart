import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/image_disk_cache.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';
import 'package:lai_cui_ba/ui/widgets/poster_art.dart';

/// 原版同款：TMDB 分集剧照卡片、详情页横版背景、选集「剧照卡片 / 分集」切换。
void main() {
  setUp(() {
    AppStore.seedSampleUserData = false;
    AppStore.seedSampleSource = false;
    ImageDiskCache.testFetcher = (_, _) async => null;
    ImageDiskCache.testDataRoot = null;
    ImageDiskCache.testTempRoot = null;
    ImageDiskCache.resetForTesting();
  });
  tearDown(() {
    ImageDiskCache.testFetcher = null;
    ImageDiskCache.testDataRoot = null;
    ImageDiskCache.testTempRoot = null;
    ImageDiskCache.resetForTesting();
  });

  const series = MediaItem(
    id: 'demo-1',
    title: '示例剧集',
    image: 'https://img.example.com/poster.jpg',
    posterSeed: 7,
    episodes: ['第1集', '第2集', '第3集'],
  );

  Future<void> pumpDetail(
    WidgetTester tester, {
    String? backdrop,
    Map<int, String> stills = const {},
    bool stillCardsDefault = false,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(
      MaterialApp(
        home: StoreScope(
          store: store,
          child: DetailPage(
            item: series,
            tmdbBackdrop: backdrop,
            tmdbStills: stills,
            stillCardsDefault: stillCardsDefault,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('有剧照时默认仍是分集 chip，点「剧照卡片」切成 16:9 剧照卡', (tester) async {
    await pumpDetail(
      tester,
      stills: const {
        1: 'https://img.example.com/still-1.jpg',
        3: 'https://img.example.com/still-3.jpg',
      },
    );

    expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-still-0')), findsNothing);
    expect(find.text('剧照卡片'), findsOneWidget);

    await tester.tap(find.text('剧照卡片'));
    await tester.pump();

    // 有剧照的 1、3 集变成剧照卡片，没有剧照的第 2 集保持文字 chip。
    expect(find.byKey(const ValueKey('episode-still-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-still-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-0')), findsNothing);
    expect(find.text('分集'), findsOneWidget);

    final cardPoster = tester.widget<PosterArt>(
      find.descendant(
        of: find.byKey(const ValueKey('episode-still-0')),
        matching: find.byType(PosterArt),
      ),
    );
    expect(cardPoster.image, 'https://img.example.com/still-1.jpg');
    expect(cardPoster.fit, BoxFit.cover);

    await tester.tap(find.text('分集'));
    await tester.pump();
    expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-still-0')), findsNothing);
  });

  testWidgets('设置开启「选集显示 TMDB 分集剧照卡片」时默认显示剧照卡', (tester) async {
    await pumpDetail(
      tester,
      stills: const {1: 'https://img.example.com/still-1.jpg'},
      stillCardsDefault: true,
    );
    expect(find.byKey(const ValueKey('episode-still-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-1')), findsOneWidget);
    expect(find.text('分集'), findsOneWidget);
  });

  testWidgets('没有剧照时不出现切换键，也不画剧照卡', (tester) async {
    await pumpDetail(tester, stillCardsDefault: true);
    expect(find.text('剧照卡片'), findsNothing);
    expect(find.text('分集'), findsNothing);
    expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
  });

  testWidgets('详情页背景优先用 TMDB 横版剧照', (tester) async {
    await pumpDetail(
      tester,
      backdrop: 'https://img.example.com/backdrop.jpg',
    );
    final posters = tester
        .widgetList<PosterArt>(find.byType(PosterArt))
        .where((p) => p.image == 'https://img.example.com/backdrop.jpg');
    expect(posters, isNotEmpty, reason: '背景应使用 tmdbBackdrop 而非源海报');
  });
}
