import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'lcb_dialog_shell.dart' show LcbDialogButton;
import 'shell_bottom_nav.dart' show shellUsesBottomNav;
import 'user_agreement_content.dart' show UserAgreementContent;

/// 1.1.9「用户协议」首次启动视图：嵌在 Shell 的首页内容区，侧栏保持可见可切。
///
/// 标题由 ShellHeader 提供（与首页共用同一条 60px 顶栏，左侧仍是品牌区），
/// 这里只负责九节卡片正文与底部两枚固定按钮。只有「同意并继续」才写入已接受
/// 版本；从侧栏切走不会写入，未确认时下次启动首页仍会重新展示。
///
/// 「同意并继续」在滚到协议末尾前不可用，确保完整阅读一遍；内容本身不需要
/// 滚动（大屏一屏装得下）时直接解锁。
class UserAgreementGate extends StatefulWidget {
  const UserAgreementGate({
    super.key,
    required this.onAccept,
    required this.onDecline,
  });

  final VoidCallback onAccept;

  /// 退出动作是异步的（关窗/返回系统）；由门禁吞掉异常，避免未处理错误逃逸。
  final Future<void> Function()? onDecline;

  @override
  State<UserAgreementGate> createState() => _UserAgreementGateState();
}

class _UserAgreementGateState extends State<UserAgreementGate> {
  final _scrollController = ScrollController();
  bool _readToEnd = false;

  @override
  void initState() {
    super.initState();
    // 大屏一屏显示完协议时不会有滚动通知，首帧后主动判定一次。
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAtEnd());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _checkAtEnd({ScrollMetrics? metrics}) {
    if (_readToEnd || !mounted) return;
    final m = metrics ?? (_scrollController.hasClients ? _scrollController.position : null);
    if (m == null) return;
    if (m.maxScrollExtent <= 0 || m.pixels >= m.maxScrollExtent - 4) {
      setState(() => _readToEnd = true);
    }
  }

  void _decline() {
    final decline = widget.onDecline;
    if (decline == null) return;
    unawaited(Future<void>.sync(decline).catchError((Object _) {}));
  }

  KeyEventResult _handleKey(KeyEvent event) {
    // Android TV 长按方向键发 KeyRepeatEvent，忽略它会让长按无法连续滚动。
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 180.0,
      LogicalKeyboardKey.pageDown => 480.0,
      LogicalKeyboardKey.arrowUp => -180.0,
      LogicalKeyboardKey.pageUp => -480.0,
      _ => 0.0,
    };
    if (step == 0 || !_scrollController.hasClients) {
      return KeyEventResult.ignored;
    }
    _scrollController.animateTo(
      (_scrollController.offset + step).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    // 原版协议页内容区是白色 surface；page(#F5F5F7) 是侧栏灰，与卡片
    // dialogGroup(#F6F6F8) 只差 1 个色阶，会让九节卡片融进背景看不见。
    return Container(
      color: LcbColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _checkAtEnd(metrics: notification.metrics);
                return false;
              },
              child: Focus(
                autofocus: true,
                onKeyEvent: (_, event) => _handleKey(event),
                child: SingleChildScrollView(
                  key: const Key('user_agreement_scroll'),
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 8, compact ? 12 : 16, 8),
                  child: const UserAgreementContent(),
                ),
              ),
            ),
          ),
          // 桌面 1.1.9 量取：左右留白 16、按钮高 50、间距 12、上 8 下 12，
          // 「不同意并退出」与「同意并继续」按 1:2 分宽；手机窄屏改 1:1 等宽、
          // 14px 字，避免左侧六字按钮折行。
          Container(
            color: LcbColors.surface,
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 16,
              8,
              compact ? 12 : 16,
              12,
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 1,
                  child: LcbDialogButton(
                    key: const Key('user_agreement_decline'),
                    label: '不同意并退出',
                    fill: LcbColors.dialogField,
                    foreground: LcbColors.dialogTitle,
                    fontSize: compact ? 14 : 16,
                    radius: 25,
                    onPressed: _decline,
                  ),
                ),
                SizedBox(width: compact ? 8 : 12),
                Expanded(
                  flex: compact ? 1 : 2,
                  child: LcbDialogButton(
                    key: const Key('user_agreement_accept'),
                    label: '同意并继续',
                    // 默认 fill = LcbColors.primaryDim，随深浅主题与自定义
                    // 强调色联动，不用固定系统粉。
                    fontSize: compact ? 14 : 16,
                    radius: 25,
                    disabledFill: LcbColors.dialogField,
                    disabledForeground: LcbColors.dialogQuiet,
                    onPressed: _readToEnd ? widget.onAccept : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
