/// 猫源网盘登录引导弹窗（对齐原版电脑/电视端播放网盘视频未登录时的窗口）。
///
/// 猫源在网盘登录失效时会通过 `messageToDart({action:'toast'})` 发出「夸克登录
/// 状态失效，请前往【配置】站源重新扫码」这类提示；`/play` 也可能直接回 401。
/// 原版电脑/电视端据此弹出这个带「打开网盘登录网页 / 已登录，重试播放 / 取消」
/// 三个动作的窗口，手机端却只裸报「猫源返回 401」。这里统一到三端，让手机端
/// 也能从播放失败一步进配置网页扫码、再回来重播。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'lcb_dialog_shell.dart' show LcbDialogButton, LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;

/// 猫源发来的 toast 是否属于「网盘登录失效，需要去配置页重新扫码」。
///
/// bundle 里不同网盘的措辞略有差异（夸克「登录状态失效」、UC「Cookie 可能已
/// 失效」、115/123 盘「登录失败」），共同点是都引导去【配置】站源重新扫码/配置。
bool isCatNetdiskLoginMessage(String text) {
  final message = text.trim();
  if (message.isEmpty) return false;
  final guidesPanel =
      message.contains('【配置】') ||
      message.contains('重新扫码') ||
      message.contains('配置网页');
  final authFailure =
      message.contains('登录状态失效') ||
      message.contains('登录失败') ||
      message.contains('Cookie') ||
      message.contains('cookie') ||
      message.contains('401');
  return guidesPanel && authFailure;
}

class CatNetdiskLoginDialog extends StatelessWidget {
  const CatNetdiskLoginDialog({
    super.key,
    this.message,
    required this.onOpenPanel,
    required this.onRetry,
  });

  static const title = '猫源网盘登录';
  static const defaultMessage = '夸克登录状态失效，请前往【配置】站源重新扫码';
  static const explanation =
      '此猫源在配置网页里登录网盘。打开后选择对应网盘扫码（部分网盘需填写 Cookie），完成后回到这里重试。';
  static const openPanelLabel = '打开网盘登录网页';
  static const retryLabel = '已登录，重试播放';
  static const cancelLabel = '取消';

  /// 猫源给出的具体失效提示；缺省用原版夸克话术。
  final String? message;

  /// 打开该猫源的配置网页。不自动关闭弹窗，方便用户回来点「已登录，重试播放」。
  final Future<void> Function() onOpenPanel;

  /// 关闭弹窗并重新解析当前这一集。
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final buttonText = Theme.of(context).textTheme.labelLarge;
    return LcbDialogShell(
      title: title,
      expand: true,
      bottomPadding: 30,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Text(
            message ?? defaultMessage,
            style: TextStyle(
              fontSize: LcbType.bodyLarge,
              height: 1.5,
              color: LcbColors.dialogTitle,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            explanation,
            style: TextStyle(
              fontSize: LcbType.body,
              height: 1.6,
              color: LcbColors.dialogQuiet,
            ),
          ),
          const SizedBox(height: 24),
          LcbDialogButton(
            label: openPanelLabel,
            onPressed: () => unawaited(onOpenPanel()),
          ),
          const SizedBox(height: 10),
          LcbDialogButton(
            label: retryLabel,
            onPressed: () {
              Navigator.of(context).pop();
              onRetry();
            },
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: LcbColors.dialogField,
                foregroundColor: LcbColors.primaryDim,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: TextStyle(
                  fontFamily: buttonText?.fontFamily,
                  fontFamilyFallback: buttonText?.fontFamilyFallback,
                  fontSize: LcbType.section,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(cancelLabel),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showCatNetdiskLoginDialog({
  required BuildContext context,
  String? message,
  required Future<void> Function() onOpenPanel,
  required VoidCallback onRetry,
}) {
  return showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => CatNetdiskLoginDialog(
      message: message,
      onOpenPanel: onOpenPanel,
      onRetry: onRetry,
    ),
  );
}
