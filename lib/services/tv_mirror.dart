/// 1.1.9「TV友好功能」的画面镜像与局域网控制桥接。
///
/// Shell 用 [TvMirrorController.boundaryKey] 包住整个界面，手机端通过
/// [TvLanBridge] 创建的局域网服务取 JPEG 帧并回传点击/滑动/按键/文字；
/// 所有操作都重新注入 Flutter 的指针与键盘事件管线，因此和直接操作电视
/// 走的是同一套手势、焦点与快捷键逻辑，而不是另写一套模拟点击。
library;

import 'dart:async';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';

import '../core/app_info.dart';
import 'tv_lan_pairing.dart'
    show
        TvLanAction,
        TvLanActionType,
        TvLanInputState,
        TvLanPairingServer,
        TvWebMedia;

abstract final class TvMirrorController {
  /// Shell 内容树的 RepaintBoundary：抓帧和归一化坐标都相对它。
  static final GlobalKey boundaryKey = GlobalKey(
    debugLabel: 'lcb-tv-mirror-boundary',
  );

  static Uint8List? _lastFrame;
  static int _lastFrameAt = 0;
  static Future<Uint8List?>? _capturing;
  static int _pointerId = 0x1000;

  /// 当前电视画面的逻辑尺寸；未挂载时返回 null。
  static Size? screenSize() {
    final box = boundaryKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.size;
  }

  /// 抓取一帧 JPEG。手机轮询镜像时做节流与并发合并，避免重复 toImage。
  static Future<Uint8List?> captureFrame({
    double maxWidth = 800,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastFrame != null && now - _lastFrameAt < 120) return _lastFrame;
    final pending = _capturing;
    if (pending != null) return pending;
    final task = _capture(maxWidth);
    _capturing = task;
    try {
      return await task;
    } finally {
      if (identical(_capturing, task)) _capturing = null;
    }
  }

  static Future<Uint8List?> _capture(double maxWidth) async {
    final box = boundaryKey.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || !box.attached || !box.hasSize) {
      return _lastFrame;
    }
    final width = box.size.width;
    if (width <= 0 || box.size.height <= 0) return _lastFrame;
    final pixelRatio = (maxWidth / width).clamp(0.25, 1.0);
    try {
      final image = await box.toImage(pixelRatio: pixelRatio);
      final data = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      if (data == null) return _lastFrame;
      final frame = data.buffer.asUint8List();
      _lastFrame = frame;
      _lastFrameAt = DateTime.now().millisecondsSinceEpoch;
      return frame;
    } on Object {
      // 无 GPU 的测试环境或窗口正在重建时保留上一帧，不让服务报错。
      return _lastFrame;
    }
  }

  /// 把手机端动作注入电视界面。
  static void dispatchAction(TvLanAction action) {
    switch (action.type) {
      case TvLanActionType.tap:
        if (action.x != null && action.y != null) {
          _tap(action.x!, action.y!);
        }
      case TvLanActionType.swipe:
        if (action.x != null && action.y != null) {
          _swipe(
            action.x!,
            action.y!,
            action.dx ?? 0,
            action.dy ?? 0,
          );
        }
      case TvLanActionType.key:
        if (action.key != null) dispatchKey(action.key!);
      case TvLanActionType.text:
        if (action.text != null) dispatchText(action.text!);
    }
  }

  static Offset _position(double x, double y) {
    final size = screenSize();
    if (size == null) return Offset.zero;
    return Offset(
      x.clamp(0.0, 1.0) * size.width,
      y.clamp(0.0, 1.0) * size.height,
    );
  }

  static int _nextPointer() {
    _pointerId++;
    if (_pointerId > 0x7fff) _pointerId = 0x1000;
    return _pointerId;
  }

  static void _tap(double x, double y) {
    final pos = _position(x, y);
    final pointer = _nextPointer();
    final downAt = _now();
    final binding = WidgetsBinding.instance;
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        position: pos,
        kind: PointerDeviceKind.touch,
        pressure: 1,
        timeStamp: downAt,
      ),
    );
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        position: pos,
        kind: PointerDeviceKind.touch,
        pressure: 0,
        timeStamp: downAt + const Duration(milliseconds: 40),
      ),
    );
  }

  static void _swipe(double x, double y, double dx, double dy) {
    final start = _position(x, y);
    final end = _position(x + dx, y + dy);
    final pointer = _nextPointer();
    final downAt = _now();
    final binding = WidgetsBinding.instance;
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        position: start,
        kind: PointerDeviceKind.touch,
        pressure: 1,
        timeStamp: downAt,
      ),
    );
    const steps = 8;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final pos = Offset.lerp(start, end, t)!;
      binding.handlePointerEvent(
        PointerMoveEvent(
          pointer: pointer,
          position: pos,
          delta: pos - Offset.lerp(start, end, (i - 1) / steps)!,
          kind: PointerDeviceKind.touch,
          pressure: 1,
          timeStamp: downAt + Duration(milliseconds: 16 * i),
        ),
      );
    }
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        position: end,
        kind: PointerDeviceKind.touch,
        pressure: 0,
        timeStamp: downAt + const Duration(milliseconds: 144),
      ),
    );
  }

  static const _keys = <String, (PhysicalKeyboardKey, LogicalKeyboardKey)>{
    'up': (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp),
    'down': (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown),
    'left': (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft),
    'right': (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight),
    'ok': (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter),
    'back': (PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape),
    'home': (PhysicalKeyboardKey.home, LogicalKeyboardKey.home),
    'menu': (PhysicalKeyboardKey.contextMenu, LogicalKeyboardKey.contextMenu),
    'rewind': (PhysicalKeyboardKey.mediaRewind, LogicalKeyboardKey.mediaRewind),
    'forward': (
      PhysicalKeyboardKey.mediaFastForward,
      LogicalKeyboardKey.mediaFastForward,
    ),
    'play_pause': (
      PhysicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.mediaPlayPause,
    ),
  };

  /// 通过 HardwareKeyboard 派发按键，走与真实遥控器/键盘完全一致的管线。
  static bool dispatchKey(String name) {
    final pair = _keys[name];
    if (pair == null) return false;
    final at = _now();
    final down = KeyDownEvent(
      physicalKey: pair.$1,
      logicalKey: pair.$2,
      timeStamp: at,
      synthesized: true,
    );
    final up = KeyUpEvent(
      physicalKey: pair.$1,
      logicalKey: pair.$2,
      timeStamp: at + const Duration(milliseconds: 40),
      synthesized: true,
    );
    // 与引擎收键顺序一致：先更新 HardwareKeyboard 的按下状态，再通过焦点系统
    // 注册的消息入口交给 Shortcuts / Focus.onKeyEvent / RemoteFocusable。
    // ignore: deprecated_member_use
    final dispatcher = ServicesBinding.instance.keyEventManager.keyMessageHandler;
    HardwareKeyboard.instance.handleKeyEvent(down);
    // ignore: deprecated_member_use
    dispatcher?.call(KeyMessage([down], null));
    HardwareKeyboard.instance.handleKeyEvent(up);
    // ignore: deprecated_member_use
    dispatcher?.call(KeyMessage([up], null));
    return dispatcher != null;
  }

  static EditableTextState? _focusedEditableState() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    return context.findAncestorStateOfType<EditableTextState>();
  }

  /// 当前本机是否聚焦在文本输入框上（扫码输入「发送并确认」据此点亮）。
  static bool get hasFocusedInput => _focusedEditableState() != null;

  /// 当前聚焦输入框的状态：网页输入页据此显示提示文字、密文与已有内容。
  static TvLanInputState inputFieldState() {
    final state = _focusedEditableState();
    if (state == null) return const TvLanInputState();
    final decoration = state.context
        .findAncestorWidgetOfExactType<InputDecorator>()
        ?.decoration;
    return TvLanInputState(
      active: true,
      text: state.widget.controller.text,
      placeholder: decoration?.hintText ?? decoration?.labelText ?? '',
      obscure: state.widget.obscureText,
    );
  }

  /// 用 [text] 覆盖当前聚焦输入框的全部内容（扫码输入网页页实时同步用，
  /// 与手机原生端 [dispatchText] 的「光标处插入」不同）。
  /// 没有聚焦输入框或输入框只读时返回 false。
  static bool replaceFocusedText(String text) {
    final state = _focusedEditableState();
    if (state == null || state.widget.readOnly) return false;
    final value = state.widget.controller.value;
    if (value.text == text) return true;
    state.updateEditingValue(
      value.copyWith(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: TextRange.empty,
      ),
    );
    return state.widget.controller.text == text;
  }

  /// 往当前聚焦的输入框插入文字；未聚焦输入框时返回 false。
  ///
  /// 必须走 [EditableTextState.updateEditingValue]（平台输入管线）而不是直接改
  /// controller.value：前者会触发 `onChanged`（全局搜索框的 query 靠它同步）、
  /// 输入格式化与光标滚动，和真实键盘输入完全一致。
  static bool dispatchText(String text) {
    if (text.isEmpty) return false;
    final context = FocusManager.instance.primaryFocus?.context;
    final state = context?.findAncestorStateOfType<EditableTextState>();
    if (state == null) return false;
    final value = state.widget.controller.value;
    final length = value.text.length;
    final selection = value.selection;
    // 电视端用遥控器把焦点移到输入框时，光标可能还没落到文字里（offset 为 -1
    // 或越界）：按在末尾继续输入处理，避免 replaceRange 抛 RangeError 吞掉文字。
    int clampOffset(int offset) =>
        offset < 0 ? 0 : (offset > length ? length : offset);
    final start = selection.isValid ? clampOffset(selection.start) : length;
    final end = selection.isValid ? clampOffset(selection.end) : length;
    final nextText = value.text.replaceRange(start, end, text);
    final caret = start + text.length;
    state.updateEditingValue(
      value.copyWith(
        text: nextText,
        selection: TextSelection.collapsed(offset: caret),
        composing: TextRange.empty,
      ),
    );
    // 只读输入框会被 updateEditingValue 拒绝，此时如实返回 false。
    return state.widget.controller.text == nextText;
  }

  static Duration _now() =>
      Duration(microseconds: DateTime.now().microsecondsSinceEpoch);
}

/// Shell 与「扫码控制 / 网页端」弹框之间的解耦桥：
/// Shell 注册真实能力，弹框创建服务时读取，避免设置页直接依赖 Shell。
abstract final class TvLanBridge {
  static void Function(TvLanAction action)? onAction;
  static Map<String, dynamic> Function()? favoritesProvider;
  static Future<Uint8List?> Function()? frameProvider;
  static Size? Function()? screenSizeProvider;

  /// 网页端：详情、播放地址解析与进度回写，由 Shell 注入真实的片源/历史能力。
  static Future<Map<String, dynamic>?> Function(String key)? webDetailProvider;
  static Future<TvWebMedia?> Function(String key, int line, int index)?
      webPlayProvider;
  static void Function(
    String key,
    int line,
    int index,
    int positionMs,
    int durationMs,
  )?
      webProgressHandler;

  /// 手机发来文字但电视端当前没有聚焦输入框时的提示回调（设置页挂接）。
  static void Function(String text)? onUnfocusedInput;

  static TvLanPairingServer createServer() => TvLanPairingServer(
        deviceName: LcbAppInfo.name,
        onAction: onAction,
        onInput: (text) {
          if (!TvMirrorController.dispatchText(text)) {
            onUnfocusedInput?.call(text);
          }
        },
        onFavorites: favoritesProvider,
        webDetailProvider: webDetailProvider,
        webPlayProvider: webPlayProvider,
        webProgressHandler: webProgressHandler,
        frameProvider: frameProvider,
        screenSizeProvider: screenSizeProvider,
        inputFocusProvider: () => TvMirrorController.hasFocusedInput,
        inputStateProvider: TvMirrorController.inputFieldState,
        webTextHandler: TvMirrorController.replaceFocusedText,
      );

  static void clear() {
    onAction = null;
    favoritesProvider = null;
    webDetailProvider = null;
    webPlayProvider = null;
    webProgressHandler = null;
    frameProvider = null;
    screenSizeProvider = null;
    onUnfocusedInput = null;
  }
}
