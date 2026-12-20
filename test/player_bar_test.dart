import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/models/player_button_layout.dart';
import 'package:lai_cui_ba/ui/widgets/player_bar.dart';

/// 底栏是原版对齐里最容易悄悄长东西的地方：每加一个功能都想在条上放个按钮。
/// 这几条钉住原版截图里的那一排图标，以及右键进度条的片头片尾入口。
Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    backgroundColor: Colors.black,
    body: Align(alignment: Alignment.bottomCenter, child: child),
  ),
);

Future<void> _wide(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(393, 852);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

PlayerBar _bar({
  VoidCallback? onSubtitle,
  VoidCallback? onScreenshot,
  VoidCallback? onAspect,
  VoidCallback? onPicture,
  VoidCallback? onSkipPanel,
  VoidCallback? onBack10,
  VoidCallback? onForward10,
  VoidCallback? onNext,
  int episodeCount = 3,
  bool hasTracks = false,
  bool iconMode = false,
  bool live = false,
  double bottomInset = 0,
  Duration? position,
  Duration? duration,
  PlayerButtonLayout? layout,
}) => PlayerBar(
  bottomInset: bottomInset,
  playing: true,
  position: position ?? const Duration(minutes: 2, seconds: 25),
  duration: duration ?? const Duration(minutes: 49),
  live: live,
  rate: 1.0,
  visible: true,
  onTogglePlay: () {},
  onSeekStart: () {},
  onSeekEnd: () {},
  onSeekChanged: (_) {},
  onRatePanel: () {},
  rateOpen: false,
  onSubtitle: onSubtitle ?? () {},
  subtitleOpen: false,
  onDanmaku: () {},
  danmakuOn: false,
  danmakuAsking: false,
  onAspect: onAspect ?? () {},
  aspectOpen: false,
  onPicture: onPicture ?? () {},
  pictureOpen: false,
  onInfo: () {},
  infoOpen: false,
  onEpisodes: () {},
  episodesOpen: false,
  episodeCount: episodeCount,
  hasTracks: hasTracks,
  onSkipPanel: onSkipPanel ?? () {},
  onBack10: onBack10,
  onForward10: onForward10,
  onNext: onNext,
  iconMode: iconMode,
  volume: 80,
  onFullScreen: () {},
  onMiniWindow: () {},
  onScreenshot: onScreenshot ?? () {},
  layout: layout ?? PlayerButtonLayout.defaults,
);

void main() {
  testWidgets('底栏文字模式保留原版那一排功能名', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(_wrap(_bar()));

    for (final label in [
      '倍速',
      '字幕',
      '比例',
      '画面',
      '信息',
      '投屏',
      '选集',
      '画中画',
      '全屏',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '缺了「$label」');
    }
    // 截图默认收在「不显示」里，不在默认底栏出现。
    expect(find.text('截图'), findsNothing);
    expect(find.text('轨道'), findsNothing);
    // 弹幕开关已从底栏拿掉，横屏长时长下不再挤掉别的按钮。
    expect(find.text('弹幕'), findsNothing);
    expect(find.byKey(const ValueKey('player-danmaku')), findsNothing);
    // 缓冲转圈已移除：它在部分源上播放全程都转，还挤掉右侧滚动栏的图标。
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('02:25 / 49:00'), findsOneWidget);
  });

  testWidgets('底栏按钮默认顺序不随样式切换改变', (tester) async {
    await _wide(tester);
    const order = [
      'player-rate',
      'player-subtitle',
      'player-aspect',
      'player-picture',
      'player-info',
      'player-cast',
      'player-episodes',
      'player-mini-window',
      'player-volume',
      'player-fullscreen',
    ];
    for (final iconMode in [false, true]) {
      await tester.pumpWidget(_wrap(_bar(iconMode: iconMode)));
      var lastLeft = double.negativeInfinity;
      for (final key in order) {
        final left = tester.getRect(find.byKey(ValueKey(key))).left;
        expect(left, greaterThan(lastLeft), reason: '$key 顺序被改动了');
        lastLeft = left;
      }
    }
  });

  testWidgets('手机上字幕键完整可见，不会被转圈挤出可视区', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(
      _wrap(
        _bar(
          iconMode: true,
          position: const Duration(minutes: 35, seconds: 40),
          duration: const Duration(hours: 1, minutes: 52, seconds: 10),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    final subtitle = tester.getRect(find.byKey(const ValueKey('player-subtitle')));
    final screen = tester.view.physicalSize;
    expect(subtitle.right, lessThanOrEqualTo(screen.width),
        reason: '字幕键不能跑到屏幕外');
    expect(subtitle.left, greaterThanOrEqualTo(0),
        reason: '字幕键不能被裁到屏幕左边');
  });

  testWidgets('时长从 00 加载成 01:31:00 后，按钮栏位置纹丝不动', (tester) async {
    await _wide(tester);
    // 时长未加载（全零）与加载完（带时分秒）两帧，右边第一个按钮的横坐标必须一致。
    await tester.pumpWidget(
      _wrap(_bar(iconMode: true, duration: Duration.zero)),
    );
    final before = tester.getRect(find.byKey(const ValueKey('player-subtitle')));

    await tester.pumpWidget(
      _wrap(
        _bar(
          iconMode: true,
          position: const Duration(minutes: 31),
          duration: const Duration(hours: 1, minutes: 31),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final after = tester.getRect(find.byKey(const ValueKey('player-subtitle')));

    expect(after.left, closeTo(before.left, 0.5));
    // 格式按内容自适应：电影三段、剧集两段，但都坐在同一个固定宽度槽里。
    expect(find.text('31:00 / 1:31:00'), findsOneWidget);
    expect(find.text('02:25 / 00:00'), findsNothing);
  });

  testWidgets('剧集只摆两段 mm:ss，不硬凑三段小时位', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(_wrap(_bar()));
    expect(find.text('02:25 / 49:00'), findsOneWidget);
    expect(find.text('00:02:25 / 00:49:00'), findsNothing);
  });

  testWidgets('原版没有的「片头」不在底栏上', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(_wrap(_bar()));
    expect(find.textContaining('片头'), findsNothing);
  });

  testWidgets('图标模式还带音量滑杆、画中画和全屏', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(_wrap(_bar(iconMode: true)));

    for (final label in [
      '倍速',
      '字幕',
      '比例',
      '画面',
      '信息',
      '投屏',
      '选集',
      '画中画',
      '截图',
      '全屏',
    ]) {
      expect(find.text(label), findsNothing, reason: '图标模式不该再写「$label」');
    }
    // 截图默认收在「不显示」里，不在默认底栏出现。
    expect(find.byIcon(Icons.photo_camera), findsNothing);
    for (final icon in [
      Icons.speed,
      Icons.closed_caption,
      Icons.aspect_ratio,
      Icons.tune,
      Icons.info_outline,
      Icons.cast,
      Icons.format_list_bulleted,
      Icons.picture_in_picture_alt,
      Icons.fullscreen,
      Icons.volume_up,
    ]) {
      expect(find.byIcon(icon), findsOneWidget, reason: '缺了图标 $icon');
    }
    // 弹幕气泡图标已从底栏移除（横屏时长变长会挤掉其它按钮）。
    expect(find.byIcon(Icons.chat_bubble_outline), findsNothing);
    // 进度条 + 原版底栏的音量滑杆。
    expect(find.byType(Slider), findsNWidgets(2));
  });

  testWidgets('字幕 / 比例 / 画面 是三个独立出口', (tester) async {
    await _wide(tester);
    var subtitle = 0;
    var aspect = 0;
    var picture = 0;
    await tester.pumpWidget(
      _wrap(
        _bar(
          onSubtitle: () => subtitle++,
          onAspect: () => aspect++,
          onPicture: () => picture++,
        ),
      ),
    );

    await tester.tap(find.text('字幕'));
    expect(subtitle, 1);
    expect(aspect, 0);
    expect(picture, 0);

    await tester.tap(find.text('比例'));
    expect(aspect, 1);
    expect(picture, 0);

    await tester.tap(find.text('画面'));
    expect(picture, 1);
  });

  testWidgets('截图按钮默认隐藏，拖回底栏后可点', (tester) async {
    await _wide(tester);
    var shot = 0;
    await tester.pumpWidget(_wrap(_bar(onScreenshot: () => shot++)));
    // 默认布局里截图在不显示，底栏不出现。
    expect(find.byKey(const ValueKey('player-screenshot')), findsNothing);
    expect(find.text('截图'), findsNothing);

    final layout = PlayerButtonLayout.defaults.move(
      'shot',
      group: 'bottom',
      targetId: 'mini',
      after: true,
    );
    await tester.pumpWidget(_wrap(_bar(layout: layout, onScreenshot: () => shot++)));
    await tester.tap(find.byKey(const ValueKey('player-screenshot')));
    expect(shot, 1);
  });

  testWidgets('音量控件随布局移动和隐藏', (tester) async {
    await _wide(tester);
    final moved = PlayerButtonLayout.defaults.move(
      'volume',
      group: 'bottom',
      targetId: 'rate',
    );
    await tester.pumpWidget(_wrap(_bar(iconMode: true, layout: moved)));
    final volume = find.byKey(const ValueKey('player-volume'));
    expect(volume, findsOneWidget);
    expect(
      tester.getRect(volume).left,
      lessThan(tester.getRect(find.byKey(const ValueKey('player-rate'))).left),
    );

    final hidden = PlayerButtonLayout.defaults.move('volume', group: 'hidden');
    await tester.pumpWidget(_wrap(_bar(iconMode: true, layout: hidden)));
    expect(find.byKey(const ValueKey('player-volume')), findsNothing);
    expect(find.byIcon(Icons.volume_up), findsNothing);
    // 只剩进度条那一根滑杆。
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('竖屏收起音量控件，选集按钮完整不被裁片', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(
      _wrap(
        _bar(
          iconMode: true,
          onBack10: () {},
          onForward10: () {},
          onNext: () {},
        ),
      ),
    );

    // 音量图标和滑杆都不在竖屏底栏：手机用纵滑手势/物理键调音量。
    expect(find.byIcon(Icons.volume_up), findsNothing);
    expect(find.byIcon(Icons.volume_off), findsNothing);
    // 只剩进度条那一根滑杆。
    expect(find.byType(Slider), findsOneWidget);
    // 选集按钮仍在，且完整落在滚动栏可视区内（修复前会被裁成残片）。
    final episodes = find.byKey(const ValueKey('player-episodes'));
    expect(episodes, findsOneWidget);
    final rect = tester.getRect(episodes);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(screen.width));
  });

  testWidgets('右键进度条打开本剧片头片尾', (tester) async {
    await _wide(tester);
    var opened = 0;
    await tester.pumpWidget(_wrap(_bar(onSkipPanel: () => opened++)));

    await tester.tap(find.byType(Slider).first, buttons: kSecondaryButton);
    expect(opened, 1);
  });

  testWidgets('只有一集时不摆「选集」', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(_wrap(_bar(episodeCount: 1)));
    expect(find.text('选集'), findsNothing);
  });

  testWidgets('只有一集但可切线路时，仍从「选集」进切换线路', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(
      _wrap(_bar(episodeCount: 1, hasTracks: true)),
    );
    expect(find.byKey(const ValueKey('player-episodes')), findsOneWidget);
  });

  testWidgets('直播不摆可拖进度条和 ±10 秒，时间位写「直播中」', (tester) async {
    await _wide(tester);
    await tester.pumpWidget(
      _wrap(
        _bar(
          live: true,
          onBack10: () {},
          onForward10: () {},
        ),
      ),
    );

    // 只剩音量滑杆；进度条（max=1）不能再出现。
    expect(find.byWidgetPredicate((w) => w is Slider && w.max == 1.0), findsNothing);
    expect(find.text('02:25 / 49:00'), findsNothing);
    expect(find.text('直播中'), findsOneWidget);
    expect(find.byIcon(Icons.replay_10), findsNothing);
    expect(find.byIcon(Icons.forward_10), findsNothing);
  });

  testWidgets('竖屏底部安全区：底栏整条让开系统导航栏', (tester) async {
    // 用户反馈：竖屏时进度条和按钮行缩进了系统导航栏底下。底栏只让 12 的
    // 边距，而播放页是没有 SafeArea 的全屏路由，导航栏会浮在画面上。
    await _phone(tester);

    Future<Rect> clockAt(double inset) async {
      await tester.pumpWidget(_wrap(_bar(bottomInset: inset)));
      return tester.getRect(find.text('02:25 / 49:00'));
    }

    final withoutInset = await clockAt(0);
    final withInset = await clockAt(48);
    // 整条（含时间）上移的量必须正好等于导航栏高度，多一点会莫名悬空。
    expect(withoutInset.bottom - withInset.bottom, 48);
    expect(withInset.bottom, lessThan(852 - 48));
  });

  testWidgets('底栏跟随按钮布局：重排顺序并隐藏按钮，音量滑杆仍在', (tester) async {
    await _wide(tester);
    final layout = PlayerButtonLayout.normalized(
      top: const [
        'kernel',
        'decoder',
        'intro',
        'skip',
        'outro',
        'comments',
        'diagnose',
      ],
      bottom: const ['subtitle', 'rate', 'episodes', 'cast'],
      hidden: const ['aspect', 'picture', 'info', 'mini', 'shot', 'fullscreen'],
    );
    await tester.pumpWidget(
      _wrap(_bar(iconMode: false, layout: layout)),
    );

    double leftOf(String key) =>
        tester.getRect(find.byKey(ValueKey(key))).left;
    expect(leftOf('player-subtitle'), lessThan(leftOf('player-rate')));
    expect(leftOf('player-rate'), lessThan(leftOf('player-episodes')));
    expect(leftOf('player-episodes'), lessThan(leftOf('player-cast')));
    for (final key in [
      'player-aspect',
      'player-picture',
      'player-info',
      'player-mini-window',
      'player-screenshot',
      'player-fullscreen',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: '$key 已隐藏');
    }
    expect(find.text('比例'), findsNothing);
    expect(find.text('全屏'), findsNothing);
    // 进度条 + 音量滑杆：全屏隐藏了，音量也不会跟着消失。
    expect(find.byType(Slider), findsNWidgets(2));
  });
}
