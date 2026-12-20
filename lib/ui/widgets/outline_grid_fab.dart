import 'package:flutter/cupertino.dart';

import '../../core/theme.dart';
import 'remote_focusable.dart';

/// 主题色镂空圆形悬浮按钮：中心近乎全透，只靠主题色描边和图标定位，
/// 避免实色圆块压住首页内容；浅色主题下也不会退化成一个孤立的 ⊞ 图标。
///
/// 首页分类入口和搜索页选源入口共用这一外观，active 只用于首页分类栏展开态：
/// 加粗描边并稍加深底色，不换成实心圆。
class LcbOutlineGridFab extends StatelessWidget {
  const LcbOutlineGridFab({
    super.key,
    required this.onTap,
    this.active = false,
    this.buttonKey,
  });

  final VoidCallback onTap;
  final bool active;

  /// 落在内部 Container 上，便于现有测试与语义定位继续按 ValueKey 查找。
  final Key? buttonKey;

  static const double size = 48;

  @override
  Widget build(BuildContext context) {
    final tint = LcbColors.primary;
    final dark = LcbColors.isDark;
    final fillAlpha = active ? (dark ? 0.18 : 0.10) : (dark ? 0.10 : 0.04);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ClickGestureDetector(
        onTap: onTap,
        child: Container(
          key: buttonKey,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: fillAlpha),
            shape: BoxShape.circle,
            border: Border.all(color: tint, width: active ? 2.2 : 1.8),
            boxShadow: [
              BoxShadow(
                color: tint.withValues(alpha: dark ? 0.18 : 0.10),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Icon(
            CupertinoIcons.square_grid_2x2_fill,
            size: 16,
            color: tint,
          ),
        ),
      ),
    );
  }
}
