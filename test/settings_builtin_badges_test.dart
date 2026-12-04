import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/badge_rule.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/media_badges.dart';

Future<AppStore> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
  return store;
}

Future<void> _openBuiltinBadges(WidgetTester tester) async {
  await tester.tap(find.text('设置').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('媒体徽章'));
  await tester.pumpAndSettle();
  // 逐枚开关仍在「内置徽章」原有入口里，点标题进入子页。
  await tester.ensureVisible(find.text('内置徽章'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('内置徽章'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('媒体徽章 → 内置徽章二级可达，逐级返回', (tester) async {
    await _pumpApp(tester);
    await _openBuiltinBadges(tester);

    // 20 枚内置徽章按分组列出；分组标题与规格名都是真实规则表里的文本。
    expect(find.text('分辨率'), findsOneWidget);
    // 「HDR」既是分组标题，也是一枚徽章名（标题与短标同名）。
    expect(find.text('HDR'), findsNWidgets(3));
    expect(find.text('杜比视界'), findsOneWidget);
    expect(find.text('杜比全景声'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('启用媒体徽章'), findsOneWidget);
  });

  testWidgets('逐枚关开内置徽章写回 badgeSpecs 并改变识别结果', (tester) async {
    final store = await _pumpApp(tester);
    await _openBuiltinBadges(tester);

    const item = MediaItem(
      id: 'x',
      title: 'Movie 2024 Dolby Vision HDR10',
    );
    expect(
      MediaBadgeRow.badgesFor(item, store.settings).map((b) => b.slug),
      contains('dolbyVision'),
    );

    await tester.ensureVisible(find.text('杜比视界'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('杜比视界'));
    await tester.pumpAndSettle();

    expect(store.settings.badgeSpecs['dolbyVision'], isFalse);
    final after = MediaBadgeRow.badgesFor(item, store.settings);
    expect(after.map((b) => b.slug), isNot(contains('dolbyVision')));
    expect(after.map((b) => b.slug), contains('hdr10'));

    await tester.tap(find.text('杜比视界'));
    await tester.pumpAndSettle();
    expect(store.settings.badgeSpecs.containsKey('dolbyVision'), isFalse);
    expect(
      MediaBadgeRow.badgesFor(item, store.settings).map((b) => b.slug),
      contains('dolbyVision'),
    );
  });

  testWidgets('媒体徽章入口显示真实启用数，关闭一枚即递减', (tester) async {
    final store = await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('媒体徽章'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('内置徽章'));
    await tester.pumpAndSettle();

    final total = BadgeRule.all.length;
    expect(find.text('$total/$total'), findsOneWidget);

    await tester.tap(find.text('内置徽章'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('杜比视界'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('杜比视界'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(store.settings.badgeSpecs['dolbyVision'], isFalse);
    expect(find.text('${total - 1}/$total'), findsOneWidget);
  });
}
