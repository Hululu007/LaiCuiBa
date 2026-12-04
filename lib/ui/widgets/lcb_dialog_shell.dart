/// 1.1.9 设置弹框的统一外壳。
///
/// 从 1344×851 原版截图逐像素量取：白底圆角 16，标题左边距 23（外壳左 16 +
/// 标题行内左 7），右上 24 圆钮 `#EFEFF2` / 图标 `#6E6E73`。单选、输入、
/// 滑块、按键捕获四类弹框都套这层，避免每加一种弹框就重新拼一遍外壳。
library;

import 'package:flutter/material.dart';

class LcbDialogShell extends StatelessWidget {
  const LcbDialogShell({
    super.key,
    required this.title,
    required this.child,
    this.width = 558,
    this.bottomPadding = 38,
    this.shellKey,
    this.closeKey,
    this.onClose,
  });

  /// 标题与关闭圆钮之间那一行的固定高度。
  static const double titleHeight = 24;

  /// 标题行之后、内容之前的固定间距。
  static const double titleGap = 15;

  final String title;
  final Widget child;
  final double width;
  final double bottomPadding;
  final Key? shellKey;
  final Key? closeKey;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    child: RepaintBoundary(
      child: Container(
        key: shellKey,
        width: width,
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPadding),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 24,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: titleHeight,
              child: Padding(
                padding: const EdgeInsets.only(left: 7, right: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1D1D1F),
                        ),
                      ),
                    ),
                    GestureDetector(
                      key: closeKey,
                      onTap: onClose ?? () => Navigator.of(context).pop(),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: const BoxDecoration(
                          color: Color(0xFFEFEFF2),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 14,
                          color: Color(0xFF6E6E73),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            child,
          ],
        ),
      ),
    ),
  );
}
