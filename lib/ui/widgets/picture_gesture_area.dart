import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'remote_focusable.dart';

/// 竖向拖动：`left` 是按下时落在画面左半边，`dy` 为本次移动的纵向位移。
typedef PictureVerticalDrag = ({bool left, double dy});

/// 播放画面上的整屏手势层：点按切控制条、双击还原小窗、滚轮调音量、
/// 长按临时倍速。
///
/// 单独成组件是为了让这些交互能脱离 media_kit（测试环境没有 libmpv）
/// 用真实的 Flutter 手势竞技场验证。对外只发成对的「长按开始 / 结束」：
/// 短按时框架也会走 onLongPressCancel，这里吞掉它，调用方不必区分。
class PictureGestureArea extends StatefulWidget {
  const PictureGestureArea({
    super.key,
    required this.onTap,
    required this.onScroll,
    required this.onLongPressStart,
    required this.onLongPressEnd,
    this.onVerticalDrag,
    this.onDoubleTap,
    this.desktop = false,
    this.onPanStart,
  });

  final VoidCallback onTap;
  final ValueChanged<double> onScroll;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;
  final ValueChanged<PictureVerticalDrag>? onVerticalDrag;
  final VoidCallback? onDoubleTap;

  /// 桌面端（无边框窗口）画面拖拽是「移动窗口」，不是移动端那套调参手势：
  /// 关掉纵向拖和长按倍速，改走 [onPanStart]。滚轮调音量两端都保留。
  final bool desktop;
  final VoidCallback? onPanStart;

  @override
  State<PictureGestureArea> createState() => _PictureGestureAreaState();
}

class _PictureGestureAreaState extends State<PictureGestureArea> {
  bool _longPressed = false;
  bool? _dragLeft;

  /// 手势跨过中线也不要中途换目标：按下时哪半边就一直管哪半边。
  bool _isLeft(double localX) => localX < (context.size?.width ?? 1) / 2;

  void _startDrag(DragStartDetails details) {
    _dragLeft = _isLeft(details.localPosition.dx);
  }

  void _updateDrag(DragUpdateDetails details) {
    final left = _dragLeft ?? _isLeft(details.localPosition.dx);
    widget.onVerticalDrag?.call((left: left, dy: details.delta.dy));
  }

  void _endDrag() => _dragLeft = null;

  void _start() {
    _longPressed = true;
    widget.onLongPressStart();
  }

  void _end() {
    if (!_longPressed) return;
    _longPressed = false;
    widget.onLongPressEnd();
  }

  @override
  Widget build(BuildContext context) {
    // 桌面端把画面当成窗口的拖动把手：纵向调参和长按倍速必须整个关掉，
    // 否则同一次按压会在手势竞技场里既触发 startDragging 又改音量/倍速。
    // 滚轮（onPointerSignal）不属于拖拽，两端都留给调音量。
    final mobileGestures = !widget.desktop;
    final vertical = mobileGestures && widget.onVerticalDrag != null;
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) widget.onScroll(event.scrollDelta.dy);
      },
      child: ClickGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // 桌面双击画面切全屏；手机端由调用方传小窗还原。
        onDoubleTap: widget.onDoubleTap,
        onLongPressStart: mobileGestures ? (_) => _start() : null,
        onLongPressEnd: mobileGestures ? (_) => _end() : null,
        onLongPressCancel: mobileGestures ? _end : null,
        onVerticalDragStart: vertical ? _startDrag : null,
        onVerticalDragUpdate: vertical ? _updateDrag : null,
        onVerticalDragEnd: vertical ? (_) => _endDrag() : null,
        onVerticalDragCancel: vertical ? _endDrag : null,
        // 桌面画面拖拽 = 移动无边框窗口；手机端不注册，交给纵向调参。
        onPanStart: widget.desktop ? (_) => widget.onPanStart?.call() : null,
      ),
    );
  }
}
