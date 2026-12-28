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
    final changed = <String>[];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: TvMirrorController.boundaryKey,
            child: TextField(
              controller: controller,
              autofocus: true,
              onChanged: changed.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(TvMirrorController.dispatchText('手机打的中文'), isTrue);
    expect(controller.text, '手机打的中文');
    // 走平台输入管线：搜索框这类靠 onChanged 同步的状态也必须收到。
    expect(changed, ['手机打的中文']);
    // 光标停在末尾时继续追加，和真实键盘输入一致。
    expect(TvMirrorController.dispatchText('，继续'), isTrue);
    expect(controller.text, '手机打的中文，继续');
    expect(changed.last, '手机打的中文，继续');
  });

  testWidgets('扫码输入网页读写聚焦输入框的占位、密文与整段内容', (tester) async {
    final controller = TextEditingController(text: '旧内容');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: TvMirrorController.boundaryKey,
            child: TextField(
              controller: controller,
              obscureText: true,
              decoration: const InputDecoration(hintText: '搜索影片'),
              autofocus: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final state = TvMirrorController.inputFieldState();
    expect(state.active, isTrue);
    expect(state.text, '旧内容');
    expect(state.placeholder, '搜索影片');
    expect(state.obscure, isTrue);

    // 网页页走整段覆盖：空串也允许，表示清空。
    expect(TvMirrorController.replaceFocusedText('新文字'), isTrue);
    expect(controller.text, '新文字');
    expect(TvMirrorController.replaceFocusedText(''), isTrue);
    expect(controller.text, '');
    expect(TvMirrorController.inputFieldState().text, '');

    final server = TvLanBridge.createServer();
    expect(server.inputStateProvider?.call().active, isTrue);
    expect(server.webTextHandler?.call('桥接写入'), isTrue);
    expect(controller.text, '桥接写入');

    // 离开输入框后状态回到未激活，网页不能写入。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(TvMirrorController.inputFieldState().active, isFalse);
    expect(TvMirrorController.replaceFocusedText('写不进去'), isFalse);
    expect(controller.text, '桥接写入');
  });

  testWidgets('TvLanBridge 收到文字写入聚焦输入框，没有输入框才走提示', (tester) async {
    final controller = TextEditingController();
    final notes = <String>[];
    addTearDown(controller.dispose);
    TvLanBridge.onUnfocusedInput = notes.add;
    addTearDown(TvLanBridge.clear);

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

    final server = TvLanBridge.createServer();
    server.onInput?.call('发送并确认的文字');
    expect(controller.text, '发送并确认的文字');
    expect(notes, isEmpty);

    // 电视端离开输入框（例如切到别的页面）：服务回调不能再因为某个设置页
    // 销毁而静默丢字，有输入框就继续写，没有输入框才走提示。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    server.onInput?.call('没有输入框的文字');
    expect(controller.text, '发送并确认的文字');
    expect(notes, ['没有输入框的文字']);
  });

  testWidgets('TvLanBridge 把抓帧、动作与网页端能力交给配对服务', (tester) async {
    final actions = <TvLanAction>[];
    TvLanBridge.onAction = actions.add;
    TvLanBridge.frameProvider = () async => Uint8List.fromList([1, 2, 3]);
    TvLanBridge.favoritesProvider = () => {'folders': [], 'items': []};
    TvLanBridge.webDetailProvider = (key) async => {'title': key};
    TvLanBridge.webPlayProvider = (key, line, index) async =>
        const TvWebMedia(url: 'http://media.test/a.mp4');
    TvLanBridge.webProgressHandler = (key, line, index, position, duration) {};

    final server = TvLanBridge.createServer();
    expect(server.frameProvider, isNotNull);
    expect(server.onFavorites, isNotNull);
    expect(server.webDetailProvider, isNotNull);
    expect(server.webPlayProvider, isNotNull);
    expect(server.webProgressHandler, isNotNull);
    expect(await server.frameProvider?.call(), [1, 2, 3]);
    expect(await server.webDetailProvider?.call('demo'), {'title': 'demo'});
    expect(
      (await server.webPlayProvider?.call('demo', 0, 0))?.url,
      'http://media.test/a.mp4',
    );
    server.onAction?.call(
      const TvLanAction(type: TvLanActionType.key, key: 'ok'),
    );
    expect(actions.single.key, 'ok');

    // clear 同时断开网页端能力，避免退出登录/销毁 Shell 后仍被旧引用持有。
    TvLanBridge.clear();
    expect(TvLanBridge.webDetailProvider, isNull);
    expect(TvLanBridge.webPlayProvider, isNull);
    expect(TvLanBridge.webProgressHandler, isNull);
  });
}
