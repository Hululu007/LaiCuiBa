import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/pages/player_page.dart';
import 'package:lai_cui_ba/ui/widgets/player_bar.dart';

/// window_manager 在 Android 没有 MethodChannel 实现，播放页任何一次调用
/// 都会抛 MissingPluginException。这组测试钉住「Android 分支不碰窗口接口」：
/// 全屏改走 SystemChrome、画中画这类桌面按钮直接不摆，而不是点了没反应。

Future<void> _wide(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    backgroundColor: Colors.black,
    body: Align(alignment: Alignment.bottomCenter, child: child),
  ),
);

PlayerBar _bar({VoidCallback? onMiniWindow}) => PlayerBar(
  playing: true,
  position: const Duration(minutes: 2, seconds: 25),
  duration: const Duration(minutes: 49),
  rate: 1.0,
  visible: true,
  onTogglePlay: () {},
  onSeekStart: () {},
  onSeekEnd: () {},
  onSeekChanged: (_) {},
  onSubtitle: () {},
  subtitleOpen: false,
  onDanmaku: () {},
  danmakuOn: false,
  danmakuAsking: false,
  onAspect: () {},
  aspectOpen: false,
  onPicture: () {},
  pictureOpen: false,
  onInfo: () {},
  infoOpen: false,
  onEpisodes: () {},
  episodesOpen: false,
  episodeCount: 3,
  onSkipPanel: () {},
  iconMode: true,
  volume: 80,
  onFullScreen: () {},
  onMiniWindow: onMiniWindow,
);

void main() {
  test('全屏分派：桌面只调窗口接口，Android 只调系统栏接口', () async {
    var desktopCalls = 0;
    var androidCalls = 0;
    bool? desktopNext;
    bool? androidNext;

    await dispatchFullScreen(
      desktop: true,
      next: true,
      onDesktop: (v) async {
        desktopCalls++;
        desktopNext = v;
      },
      onAndroid: (v) async {
        androidCalls++;
        androidNext = v;
      },
    );
    expect(desktopCalls, 1);
    expect(androidCalls, 0);
    expect(desktopNext, isTrue);

    await dispatchFullScreen(
      desktop: false,
      next: false,
      onDesktop: (v) async => desktopCalls++,
      onAndroid: (v) async {
        androidCalls++;
        androidNext = v;
      },
    );
    // Android 分支绝不碰 windowManager，也不累计桌面调用。
    expect(desktopCalls, 1);
    expect(androidCalls, 1);
    expect(androidNext, isFalse);
  });

  test('全屏旋转：Android 进全屏锁横屏、退全屏按基线恢复，桌面一次都不调', () async {
    final applied = <List<DeviceOrientation>>[];

    await applyPlayerOrientation(
      desktop: false,
      fullScreen: true,
      restOrientations: const [DeviceOrientation.portraitUp],
      apply: (value) async => applied.add(value),
    );
    await applyPlayerOrientation(
      desktop: false,
      fullScreen: false,
      restOrientations: const [DeviceOrientation.portraitUp],
      apply: (value) async => applied.add(value),
    );
    await applyPlayerOrientation(
      desktop: false,
      fullScreen: false,
      restOrientations: const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
      apply: (value) async => applied.add(value),
    );
    await applyPlayerOrientation(
      desktop: true,
      fullScreen: true,
      restOrientations: const [DeviceOrientation.portraitUp],
      apply: (value) async => applied.add(value),
    );

    expect(applied, [
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      [DeviceOrientation.portraitUp],
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ], reason: '桌面不能跟着播放页转屏；退全屏应用进入前基线，不是写死竖屏');
  });

  test('还原方向基线：竖屏进→竖屏，横屏进/电视模式→横屏', () {
    expect(
      playerRestOrientations(portraitWhenEntered: true, tvMode: 'auto'),
      [DeviceOrientation.portraitUp],
      reason: '手机竖屏进播放页，退出恢复竖屏',
    );
    expect(
      playerRestOrientations(portraitWhenEntered: false, tvMode: 'auto'),
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      reason: '横屏进入（电视盒子/横放平板）退出不能被掰成竖屏',
    );
    expect(
      playerRestOrientations(portraitWhenEntered: true, tvMode: 'on'),
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      reason: '电视模式开启：即使拉起时竖屏也按横屏恢复',
    );
    expect(
      playerRestOrientations(portraitWhenEntered: false, tvMode: 'on'),
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    );
    expect(
      playerRestOrientations(portraitWhenEntered: true, tvMode: 'off'),
      [DeviceOrientation.portraitUp],
      reason: '电视模式关闭退回方向基线',
    );
  });

  test('Esc 先收面板再关播放页', () {
    expect(
      playerEscapeTarget(panelOpen: true),
      PlayerEscapeTarget.panel,
      reason: '面板开着时 Esc 只收面板',
    );
    expect(
      playerEscapeTarget(panelOpen: false),
      PlayerEscapeTarget.player,
      reason: '没有面板时 Esc 关闭播放页',
    );
  });

  testWidgets('底栏画中画按钮：桌面回调在时显示，Android 传 null 则不摆',
      (tester) async {
    await _wide(tester);

    await tester.pumpWidget(_wrap(_bar(onMiniWindow: () {})));
    expect(find.byKey(const ValueKey('player-mini-window')), findsOneWidget);

    await tester.pumpWidget(_wrap(_bar(onMiniWindow: null)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-mini-window')), findsNothing);
  });
}
