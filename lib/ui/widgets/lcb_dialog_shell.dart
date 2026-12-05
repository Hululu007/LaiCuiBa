/// 1.1.9 设置弹框的统一外壳。
///
/// 从 1344×851 原版截图逐像素量取：白底圆角 16，标题左边距 23（外壳左 16 +
/// 标题行内左 7），右上 24 圆钮 `#EFEFF2` / 图标 `#6E6E73`。单选、输入、
/// 滑块、按键捕获四类弹框都套这层，避免每加一种弹框就重新拼一遍外壳。
library;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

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
    this.titleActions = const [],
    this.expand = false,
    this.flexibleChild = false,
  });

  /// 标题与关闭圆钮之间那一行的固定高度。
  static const double titleHeight = 24;

  /// 带标题工具栏时工具圆钮是 34px（1.1.9 量取），标题行要跟着变高。
  /// 关闭圆钮仍是 24px，在这行里垂直居中，位置与其它弹框完全一致。
  static const double actionTitleHeight = 34;

  /// 标题行之后、内容之前的固定间距。
  static const double titleGap = 15;

  final String title;
  final Widget child;
  final double width;
  final double bottomPadding;
  final Key? shellKey;
  final Key? closeKey;
  final VoidCallback? onClose;

  /// Optional circular buttons shown between the title and the close button.
  /// Used by the combined source/platform switcher for its ↔ / locate / layout
  /// / search controls. Empty for ordinary settings sheets.
  final List<Widget> titleActions;

  /// 手机窄屏下让白卡撑满 insetPadding 区域、[width] 作为最大宽度上限。
  /// 默认 false，保持所有已有弹框的固定宽度行为不变。
  final bool expand;

  /// 长内容弹框（版本更新说明等）需要把 child 放进 Flexible，让里面的
  /// SingleChildScrollView 拿到有界高度才能滚动；默认 false 保持所有
  /// 固定高度弹框的像素不变。
  final bool flexibleChild;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    child: RepaintBoundary(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Container(
        key: shellKey,
        width: expand ? double.maxFinite : width,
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
              height: titleActions.isEmpty ? titleHeight : actionTitleHeight,
              child: Padding(
                padding: const EdgeInsets.only(left: 7, right: 2),
                child: Row(
                  children: [
                    Flexible(
                      // flex 必须为 0：否则与 Spacer 同权，各分一半剩余宽度，
                      // 标题那半被浪费，关闭圆钮就被推到标题行中间。
                      flex: 0,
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
                    if (titleActions.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      for (final action in titleActions) ...[
                        action,
                        const SizedBox(width: 6),
                      ],
                    ],
                    const Spacer(),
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
            if (flexibleChild)
              Flexible(child: child)
            else
              child,
          ],
        ),
        ),
      ),
    ),
  );
}

/// 1.1.9 弹框底部整条按钮的统一实现。
///
/// 原版量取：高 50、圆角 12、填充 `#9186C2`、白色 16 粗体。之前各弹框
/// 直接写 `FilledButton`/`ElevatedButton`，有的落到主题默认 `#7B68EE` 和
/// 胶囊圆角，有的高 40，和原版对不上；统一走这里后只保留文案差异。
class LcbDialogButton extends StatelessWidget {
  const LcbDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.height = 50,
    this.fill = LcbColors.primaryDim,
    this.foreground = Colors.white,
    this.radius = 12,
    this.fontSize = 16,
    this.fontWeight = FontWeight.w700,
  });

  final String label;
  final VoidCallback? onPressed;
  final double height;
  final Color fill;
  final Color foreground;
  final double radius;
  final double fontSize;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: fill,
          foregroundColor: foreground,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          textStyle: TextStyle(
            fontFamily: base.fontFamily,
            fontFamilyFallback: base.fontFamilyFallback,
            fontSize: fontSize,
            fontWeight: fontWeight,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}
