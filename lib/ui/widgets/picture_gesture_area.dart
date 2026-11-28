import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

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
    this.onDoubleTap,
  });

  final VoidCallback onTap;
  final ValueChanged<double> onScroll;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;
  final VoidCallback? onDoubleTap;

  @override
  State<PictureGestureArea> createState() => _PictureGestureAreaState();
}

class _PictureGestureAreaState extends State<PictureGestureArea> {
  bool _longPressed = false;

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
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) widget.onScroll(event.scrollDelta.dy);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // 原版小窗是双击画面还原；这里照办，不用再回面板找入口。
        onDoubleTap: widget.onDoubleTap,
        onLongPressStart: (_) => _start(),
        onLongPressEnd: (_) => _end(),
        onLongPressCancel: _end,
      ),
    );
  }
}
