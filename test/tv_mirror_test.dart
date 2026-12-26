// 画面镜像与局域网控制桥接：验证手机动作真正注入 Flutter 手势/键盘管线。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/tv_lan_pairing.dart';
import 'package:lai_cui_ba/services/tv_mirror.dart';

void main() {
  tearDown(TvLanBridge.clear);

  testWidgets('归一化点击注入指针事件，命中电视界面上的控件', (tester) async {
    // 测试绑定默认丢弃「设备来源」的指针事件；这里显式放行以验证真实注入路径。
    final binding = tester.binding;
    final before = binding.shouldPropagateDevicePointerEvents;
    binding.shouldPropagateDevicePointerEvents = true;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: TvMirrorController.boundaryKey,
          child: SizedBox.expand(
            child: Stack(
              children: [
                Positioned(
                  left: 200,
                  top: 240,
                  width: 80,
                  height: 60,
                  child: GestureDetector(
                    onTap: () => taps++,
                    child: const ColoredBox(color: Colors.blue),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(TvMirrorController.screenSize(), const Size(800, 600));
    TvMirrorController.dispatchAction(
      const TvLanAction(type: TvLanActionType.tap, x: 0.3, y: 0.45),
    );
    await tester.pump();
    expect(taps, 1);

    // 画面外坐标不应命中任何控件。
    TvMirrorController.dispatchAction(
      const TvLanAction(type: TvLanActionType.tap, x: 0.9, y: 0.9),
    );
    await tester.pump();
    expect(taps, 1);
    binding.shouldPropagateDevicePointerEvents = before;
  });

  testWidgets('方向键通过 HardwareKeyboard 到达焦点节点', (tester) async {
    final keys = <LogicalKeyboardKey>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: TvMirrorController.boundaryKey,
          child: Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) keys.add(event.logicalKey);
              return KeyEventResult.handled;
            },
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(TvMirrorController.dispatchKey('down'), isTrue);
    expect(TvMirrorController.dispatchKey('back'), isTrue);
    expect(TvMirrorController.dispatchKey('unknown'), isFalse);
    expect(keys, [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.escape]);
  });

  testWidgets('文字动作写入当前聚焦输入框', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: TvMirrorController.boundaryKey,
            child: TextField(controller: controller, autofocus: true),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(TvMirrorController.dispatchText('手机打的中文'), isTrue);
    expect(controller.text, '手机打的中文');
  });

  testWidgets('TvLanBridge 把抓帧、动作与播放能力交给配对服务', (tester) async {
    final actions = <TvLanAction>[];
    TvLanBridge.onAction = actions.add;
    TvLanBridge.frameProvider = () async => Uint8List.fromList([1, 2, 3]);
    TvLanBridge.favoritesProvider = () => {'favorites': []};
    TvLanBridge.onPlay = (key, index) {};

    final server = TvLanBridge.createServer();
    expect(server.frameProvider, isNotNull);
    expect(server.onFavorites, isNotNull);
    expect(await server.frameProvider?.call(), [1, 2, 3]);
    server.onAction?.call(
      const TvLanAction(type: TvLanActionType.key, key: 'ok'),
    );
    expect(actions.single.key, 'ok');
  });
}
