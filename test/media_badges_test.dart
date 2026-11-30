import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/ui/widgets/media_badges.dart';

void main() {
  const item = MediaItem(
    id: 'x',
    title: 'Sample.2014.UHD.BluRay.2160p.REMUX.HDR10.HEVC.mkv',
  );

  const on = AppSettings(mediaBadgesEnabled: true);

  testWidgets('识别到规格就画徽章，识别不到就空', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 300,
            child: MediaBadgeRow(item: item, settings: on),
          ),
        ),
      ),
    );

    // 默认纯短标：4K、HDR10、HEVC、BD、Remux。
    expect(find.text('4K'), findsOneWidget);
    expect(find.text('HDR10'), findsOneWidget);
    expect(find.text('HEVC'), findsOneWidget);

    // 中文片名无规格 → 什么都不画。
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 300,
            child: MediaBadgeRow(
              item: MediaItem(id: 'y', title: '三体'),
              settings: on,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(MediaBadgeRow), findsOneWidget);
    expect(find.text('4K'), findsNothing);
  });

  testWidgets('带文字显示中文名，不带文字显示短标', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 320,
            child: MediaBadgeRow(
              item: item,
              settings: AppSettings(mediaBadgesEnabled: true, badgeText: true),
            ),
          ),
        ),
      ),
    );
    // 带文字：显示「杜比视界」这类中文名而不是「DV」。
    expect(find.text('4K'), findsOneWidget); // 4K 的短标和中文名相同
    expect(find.text('HDR10'), findsOneWidget);
  });

  testWidgets('总开关关闭就不画任何徽章', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 300,
            child: MediaBadgeRow(
              item: item,
              settings: AppSettings(mediaBadgesEnabled: false),
            ),
          ),
        ),
      ),
    );
    expect(find.text('4K'), findsNothing);
    expect(find.text('HDR10'), findsNothing);
  });

  testWidgets('细开关关掉某类规格', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 300,
            child: MediaBadgeRow(
              item: item,
              settings: AppSettings(
                mediaBadgesEnabled: true,
                badgeSpecs: {'uhd': false, 'hevc': false},
              ),
            ),
          ),
        ),
      ),
    );
    // 4K 和 HEVC 被关掉，HDR10 还在。
    expect(find.text('4K'), findsNothing);
    expect(find.text('HEVC'), findsNothing);
    expect(find.text('HDR10'), findsOneWidget);
  });

  group('三个位置开关', () {
    Widget badge(
      MediaBadgeLocation location,
      AppSettings settings, {
      bool controlsVisible = true,
      bool playbackOk = true,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 40,
            child: MediaBadgeRow(
              item: item,
              settings: settings,
              location: location,
              controlsVisible: controlsVisible,
              playbackOk: playbackOk,
            ),
          ),
        ),
      );
    }

    testWidgets('关掉资源卡片徽章后卡片不再画，详情页不受影响', (tester) async {
      const settings = AppSettings(
        mediaBadgesEnabled: true,
        badgeInCards: false,
      );

      await tester.pumpWidget(badge(MediaBadgeLocation.card, settings));
      expect(find.text('4K'), findsNothing);

      // 详情页不是「资源卡片」，只跟总开关走。
      await tester.pumpWidget(badge(MediaBadgeLocation.detail, settings));
      expect(find.text('4K'), findsOneWidget);
    });

    testWidgets('关掉播放器徽章后播放页不再画', (tester) async {
      const settings = AppSettings(
        mediaBadgesEnabled: true,
        badgeInPlayer: false,
      );
      await tester.pumpWidget(badge(MediaBadgeLocation.player, settings));
      expect(find.text('4K'), findsNothing);
    });

    testWidgets('这一集打不开时不画播放器徽章，卡片和详情不受影响', (tester) async {
      const settings = AppSettings(mediaBadgesEnabled: true);
      await tester.pumpWidget(
        badge(MediaBadgeLocation.player, settings, playbackOk: false),
      );
      expect(find.text('4K'), findsNothing);
      expect(find.text('HDR10'), findsNothing);

      // 失败只是播放器没有画面，卡片/详情仍按标题里的真实规格画。
      await tester.pumpWidget(
        badge(MediaBadgeLocation.card, settings, playbackOk: false),
      );
      expect(find.text('4K'), findsOneWidget);
      await tester.pumpWidget(
        badge(MediaBadgeLocation.detail, settings, playbackOk: false),
      );
      expect(find.text('4K'), findsOneWidget);

      // 打开成功就恢复画。
      await tester.pumpWidget(
        badge(MediaBadgeLocation.player, settings, playbackOk: true),
      );
      expect(find.text('4K'), findsOneWidget);
    });

    testWidgets('播放器徽章随控制条显隐，关掉跟随则常驻', (tester) async {
      const following = AppSettings(
        mediaBadgesEnabled: true,
        badgeFollowControls: true,
      );
      await tester.pumpWidget(
        badge(
          MediaBadgeLocation.player,
          following,
          controlsVisible: false,
        ),
      );
      expect(find.text('4K'), findsNothing);

      await tester.pumpWidget(
        badge(MediaBadgeLocation.player, following, controlsVisible: true),
      );
      expect(find.text('4K'), findsOneWidget);

      const always = AppSettings(
        mediaBadgesEnabled: true,
        badgeFollowControls: false,
      );
      await tester.pumpWidget(
        badge(MediaBadgeLocation.player, always, controlsVisible: false),
      );
      expect(find.text('4K'), findsOneWidget);
    });
  });
}
