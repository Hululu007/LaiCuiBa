import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/shell.dart';
import 'package:lai_cui_ba/ui/widgets/shell_bottom_nav.dart';
import 'package:lai_cui_ba/ui/widgets/shell_header.dart';

void main() {
  test('compact breakpoint matches the original platform sidebar switch', () {
    expect(shellUsesBottomNav(320), isTrue);
    expect(shellUsesBottomNav(411), isTrue); // the measured overflowing phone
    expect(shellUsesBottomNav(599), isTrue);
    expect(shellUsesBottomNav(600), isFalse);
    expect(shellUsesBottomNav(1280), isFalse);
  });

  test('bottom nav exposes the same four pages as the desktop rail', () {
    expect(
      shellNavItems().map((item) => item.$3).toList(),
      const [
        LcbPage.home,
        LcbPage.resources,
        LcbPage.mine,
        LcbPage.settings,
      ],
    );
    expect(shellNavItems().map((item) => item.$2).toList(), const [
      '首页',
      '资源',
      '我的',
      '设置',
    ]);
  });

  testWidgets('bottom nav shows the current page and reports taps', (tester) async {
    LcbPage? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShellBottomNav(
          current: LcbPage.mine,
          onSelect: (page) => picked = page,
        ),
      ),
    ));

    final nav = find.byKey(const ValueKey('shell-bottom-nav'));
    expect(nav, findsOneWidget);
    expect(tester.widget<NavigationBar>(nav).selectedIndex, 2);

    await tester.tap(find.widgetWithText(NavigationDestination, '资源'));
    await tester.pumpAndSettle();
    expect(picked, LcbPage.resources);
  });

  testWidgets('compact shell layout has no overflow on a phone viewport',
      (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 60),
            const Expanded(child: Center(child: Text('content'))),
            ShellBottomNav(current: LcbPage.home, onSelect: (_) {}),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('content'), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-bottom-nav')), findsOneWidget);
  });

  /// Real end-to-end regression: on a phone-sized viewport the full Shell used
  /// to throw `RIGHT OVERFLOWED BY 56 PIXELS` because the 224px sidebar stayed
  /// resident. Flutter surfaces that layout error through tester.takeException,
  /// so this is a direct反证 of the fix without needing a flaky emulator.
  testWidgets('full Shell on a 411dp phone: bottom nav, no sidebar, no overflow',
      (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    expect(tester.takeException(), isNull);
    expect(find.byType(Shell), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-bottom-nav')), findsOneWidget);
    // The desktop rail's group captions are gone in compact mode.
    expect(find.text('媒体库'), findsNothing);
    // The brand block and frameless-window buttons are gone too.
    expect(find.text('LaiCuiBa'), findsNothing);

    // Walk every destination: each page has its own header controls, and a
    // fixed-width row on any one of them would reintroduce the overflow.
    for (final label in ['资源', '我的', '设置', '首页']) {
      await tester.tap(find.widgetWithText(NavigationDestination, label));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: '$label 页在窄屏下布局溢出',
      );
    }
  });

  /// Real-device regression: screen-recorded on an x86_64 Android emulator in
  /// edge-to-edge mode, the status bar clock/battery sat on top of the app's
  /// "首页" title and search icon. Widget tests use a zero-padding MediaQuery,
  /// so the only way to catch it is to inject a realistic viewPadding.top.
  /// With SafeArea(top) the header must start at or below the status bar;
  /// with immersiveSticky (hideStatusBar) viewPadding.top is 0 and it starts
  /// at 0 again -- both are asserted here.
  testWidgets('edge-to-edge status bar does not overlap the header',
      (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    final headerTop = tester.getTopLeft(find.byType(ShellHeader)).dy;
    expect(
      headerTop,
      greaterThanOrEqualTo(24),
      reason: '状态栏（viewPadding.top=24）压住了标题栏',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact search header keeps the full 60px bar and divider',
      (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    Rect headerSurface() {
      final surface = find.descendant(
        of: find.byType(ShellHeader),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! DecoratedBox) return false;
          final decoration = widget.decoration;
          if (decoration is! BoxDecoration) return false;
          final border = decoration.border;
          return border is Border && border.bottom.width > 0;
        }),
      );
      expect(surface, findsOneWidget);
      return tester.getRect(surface);
    }

    expect(headerSurface(), const Rect.fromLTWH(0, 0, 411, 60));

    await tester.tap(find.byKey(const ValueKey('global-search-entry')));
    await tester.pumpAndSettle();

    final searchSurface = headerSurface();
    expect(searchSurface.top, 0);
    expect(searchSurface.height, 60);
    expect(searchSurface.bottom, 60);
    expect(tester.takeException(), isNull);
  });

  testWidgets('immersive mode without system bars keeps the header at the top',
      (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1;
    // hideStatusBar uses immersiveSticky: the system bar is gone, so top
    // padding is zero and the header must not leave an empty band.
    tester.view.padding = const FakeViewPadding(top: 0);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });

    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    expect(tester.getTopLeft(find.byType(ShellHeader)).dy, 0);
    expect(tester.takeException(), isNull);
  });
}
