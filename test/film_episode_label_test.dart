import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/ai/title_clean_display.dart';
import 'package:lai_cui_ba/ui/widgets/episode_panel.dart';

/// 单集电影的集名是整串网盘文件名（截图：`[1.54GB]（2026）美国
/// Holy.Father.2026.1080p`），按钮/选集格都塞不下。单集统一显示「正片」，
/// 多集必须原样保留，否则会把正常剧集的集号吞掉。
void main() {
  const fileName = '[1.54GB]（2026）美国 Holy.Father.2026.1080p';

  group('单集电影显示「正片」', () {
    test('只有一集返回正片，零集/多集返回空串让调用方走原逻辑', () {
      expect(TitleCleanDisplay.filmOrEmpty(1), '正片');
      expect(TitleCleanDisplay.filmOrEmpty(0), isEmpty);
      expect(TitleCleanDisplay.filmOrEmpty(2), isEmpty);
      expect(TitleCleanDisplay.filmOrEmpty(12), isEmpty);
    });

    testWidgets('播放页选集抽屉：单集显示正片，不再截断文件名', (tester) async {
      tester.view.physicalSize = const Size(1920, 1040);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodePanel(
              episodes: const [fileName],
              currentIndex: 0,
              onPick: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('正片'), findsOneWidget, reason: '单集文件名不该露出来');
      expect(find.textContaining('1.54G'), findsNothing);
    });

    testWidgets('单集的 chip 仍带原始下标 key，显示层不影响播放 index', (tester) async {
      tester.view.physicalSize = const Size(1920, 1040);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodePanel(
              episodes: const [fileName],
              currentIndex: 0,
              onPick: (_) {},
            ),
          ),
        ),
      );

      // 抽屉对「当前正在播」的集不回调，所以这里验证 key 而非点击回调：
      // 显示文案变成「正片」后，下标依然是 0，点选仍走原始 index。
      expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
    });

    testWidgets('多集剧集不受影响，仍逐集显示原名', (tester) async {
      tester.view.physicalSize = const Size(1920, 1040);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodePanel(
              episodes: const ['第1集', '第2集', '第3集'],
              currentIndex: 0,
              onPick: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('正片'), findsNothing, reason: '多集不能被当成电影');
      expect(find.text('第1集'), findsOneWidget);
      expect(find.text('第3集'), findsOneWidget);
    });
  });

  group('详情页选集格：原集名/整理后切换必须真正生效', () {
    const settings = AppSettings();

    String grid(String raw, {required int count, required bool original}) =>
        TitleCleanDisplay.episodeForGrid(
          settings,
          raw,
          index: 0,
          episodeCount: count,
          originalNames: original,
          title: 'Holy Father',
        );

    test('单集电影：整理后显示正片，原集名显示真实文件名（两边不同）', () {
      final cleaned = grid(fileName, count: 1, original: false);
      final original = grid(fileName, count: 1, original: true);

      expect(cleaned, '正片');
      expect(original, fileName,
          reason: '原集名必须露出真实文件名，否则切换按钮失去意义');
      expect(cleaned == original, isFalse, reason: '切换要产生两种不同文案');
    });

    test('多集仍按片名+集号显示原集名，整理后走净化逻辑', () {
      final original = grid('第1集 1080p', count: 12, original: true);
      expect(original, 'Holy Father S01E1');

      final cleaned = grid('第1集 1080p', count: 12, original: false);
      expect(cleaned, isNot('正片'), reason: '多集不能被当成电影');
      expect(cleaned, isNot(fileName));
    });

    test('零集返回原样（不显示正片，交给空态处理）', () {
      expect(grid(fileName, count: 0, original: false), fileName);
    });
  });
}
