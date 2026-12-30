import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 明确下拉才触发刷新的容器，用来替代 Material [RefreshIndicator] 首页下拉。
///
/// 触发刷新必须同时满足两个条件：
/// 1. 手势从滚动区顶部开始，且是明确的向下拉：先向上滑（滚动内容）会取消本次
///    下拉；拉的过程中反向往上推也会把累计距离扣回去，扣到阈值以下就不触发；
/// 2. 松手时累计下拉距离达到 [triggerDistance]（默认 180 逻辑像素）。
///
/// 没到阈值就松手只会把指示器收回，不发起刷新；刷新进行中忽略新的下拉。
class ExplicitPullRefresh extends StatefulWidget {
  const ExplicitPullRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.triggerDistance = 180,
    this.displacement = 48,
    this.color,
    this.backgroundColor,
    this.strokeWidth = 3,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// 累计下拉多少逻辑像素才算一次明确的下拉。
  final double triggerDistance;

  /// 指示器停靠时距顶部的距离。
  final double displacement;

  final Color? color;
  final Color? backgroundColor;
  final double strokeWidth;
  final ScrollNotificationPredicate notificationPredicate;

  @override
  State<ExplicitPullRefresh> createState() => _ExplicitPullRefreshState();
}

class _ExplicitPullRefreshState extends State<ExplicitPullRefresh>
    with SingleTickerProviderStateMixin {
  /// 起手这几像素的抖动不算下拉：指示器在这之前不出现。
  static const double _deadZone = 14.0;

  /// 指示器自身高度，用来把收起的指示器藏在顶部外。
  static const double _indicatorExtent = 44.0;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );

  /// 手指累计的净下拉距离（未封顶），用来判断是否够阈值。
  double _pull = 0;

  /// 当前实际绘制的下拉距离（0..triggerDistance），松手后由 [_settle] 收回。
  double _display = 0;
  double _settleFrom = 0;
  double _settleTo = 0;

  bool _pulling = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _settle.addListener(_onSettleTick);
  }

  @override
  void dispose() {
    _settle.removeListener(_onSettleTick);
    _settle.dispose();
    super.dispose();
  }

  void _onSettleTick() {
    if (!mounted) return;
    final curved = Curves.easeOutCubic.transform(_settle.value);
    setState(() {
      _display = _settleFrom + (_settleTo - _settleFrom) * curved;
    });
  }

  void _animateDisplayTo(double target) {
    if (_display == target) return;
    _settleFrom = _display;
    _settleTo = target;
    _settle.forward(from: 0);
  }

  double _progressOf(double shown) {
    final span = widget.triggerDistance - _deadZone;
    if (span <= 0) return shown > 0 ? 1 : 0;
    return ((shown - _deadZone) / span).clamp(0.0, 1.0);
  }

  void _addPull(double amount) {
    if (amount <= 0 || _refreshing) return;
    _settle.stop();
    setState(() {
      _pull += amount;
      _display = math.min(_pull, widget.triggerDistance);
    });
  }

  void _retractPull(double amount) {
    if (amount <= 0 || _refreshing) return;
    _settle.stop();
    setState(() {
      _pull = math.max(0.0, _pull - amount);
      _display = math.min(_pull, widget.triggerDistance);
    });
  }

  /// 取消本次下拉（例如手势其实是向上滑动内容）。
  void _cancelPull() {
    if (!_pulling && _pull == 0) return;
    _pulling = false;
    _pull = 0;
    _animateDisplayTo(0);
  }

  bool _onScroll(ScrollNotification notification) {
    if (!widget.notificationPredicate(notification)) return false;
    if (notification is ScrollStartNotification) {
      // 只认「从顶部开始的拖拽」；惯性、滚轮和程序滚动没有 dragDetails。
      if (!_refreshing &&
          notification.dragDetails != null &&
          notification.metrics.extentBefore <= 0.5) {
        _pulling = true;
        _pull = 0;
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (!_pulling || _refreshing || notification.dragDetails == null) {
        return false;
      }
      final delta = notification.scrollDelta ?? 0;
      // iOS 回弹物理下越界表现为负向滚动更新，与 Android 的 overscroll 等价：
      // 下拉累计，反向推回扣减累计距离，行为与 OverscrollNotification 一致。
      if (notification.metrics.pixels < notification.metrics.minScrollExtent) {
        if (delta < 0) {
          _addPull(-delta);
        } else if (delta > 0) {
          _retractPull(delta);
        }
      } else if (delta > 0) {
        // 内容在往下滚（手指向上滑）：这不是下拉，整次手势作废。
        _cancelPull();
      }
      return false;
    }
    if (notification is OverscrollNotification) {
      if (!_pulling || _refreshing || notification.dragDetails == null) {
        return false;
      }
      if (notification.overscroll < 0) {
        // 顶部继续向下拉：累计。
        _addPull(-notification.overscroll);
      } else if (notification.overscroll > 0) {
        // 手指往回推（向上）：扣回累计距离，必须保持明确的下拉才有效。
        _retractPull(notification.overscroll);
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      if (_pulling) {
        _pulling = false;
        if (_pull >= widget.triggerDistance) {
          _startRefresh();
        } else if (_pull > 0) {
          _pull = 0;
          _animateDisplayTo(0);
        }
      }
      return false;
    }
    return false;
  }

  bool _onOverscrollIndicator(OverscrollIndicatorNotification notification) {
    if (notification.depth != 0 || !notification.leading) return false;
    if (_pulling) {
      notification.disallowIndicator();
      return true;
    }
    return false;
  }

  Future<void> _startRefresh() async {
    if (_refreshing) return;
    _settle.stop();
    setState(() {
      _refreshing = true;
      _pull = widget.triggerDistance;
      _display = widget.triggerDistance;
    });
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) {
        _pull = 0;
        _animateDisplayTo(0);
        setState(() => _refreshing = false);
      }
    }
  }

  Widget _buildIndicator(double shown) {
    final progress = _progressOf(shown);
    if (progress <= 0) return const SizedBox.shrink();
    // 从顶部外滑入；到达阈值时停在 displacement 高度并开始转圈。
    final travel = (_indicatorExtent + widget.displacement) * progress;
    return Align(
      alignment: Alignment.topCenter,
      child: Transform.translate(
        offset: Offset(0, -_indicatorExtent + travel),
        child: Opacity(
          opacity: progress,
          child: Transform.scale(
            scale: 0.6 + 0.4 * progress,
            child: RefreshProgressIndicator(
              value: _refreshing ? null : progress,
              color: widget.color,
              backgroundColor: widget.backgroundColor,
              strokeWidth: widget.strokeWidth,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        NotificationListener<OverscrollIndicatorNotification>(
          onNotification: _onOverscrollIndicator,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(child: _buildIndicator(_display)),
        ),
      ],
    );
  }
}
