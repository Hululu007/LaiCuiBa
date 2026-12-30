/// 1.1.9 设置弹框的统一外壳。
///
/// 从 1344×851 原版截图逐像素量取：白底圆角 16，标题左边距 23（外壳左 16 +
/// 标题行内左 7），右上 24 圆钮 `#EFEFF2` / 图标 `#6E6E73`。单选、输入、
/// 滑块、按键捕获四类弹框都套这层，避免每加一种弹框就重新拼一遍外壳。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey, SystemChannels;

import '../../core/theme.dart';
import 'field_optics.dart';
import 'remote_focusable.dart';
import 'shell_bottom_nav.dart';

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

  /// 标题行的固定高度。1.1.9 实测关闭圆钮是 28×28，标题行跟着做成 28，
  /// 标题会随行高下移 2px，和原版标题/圆钮的水平中线（距卡顶 30.5）对齐。
  static const double titleHeight = 28;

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
  Widget build(BuildContext context) {
    final viewWidth = MediaQuery.sizeOf(context).width;
    // 1.1.9 的弹框居中在侧栏右侧的内容区，不是整窗居中：1344 宽时卡左缘
    // 505（距侧栏 281），整窗居中会偏左 112。桌面宽屏把左侧 inset 补上
    // 侧栏宽度；窗口窄到放不下整张卡时退回对称 24，避免挤压内容。
    final desktopRail =
        !shellUsesBottomNav(viewWidth) &&
        viewWidth - LcbMetrics.sidebarWidth >= width + 48;
    final insetPadding = EdgeInsets.only(
      left: desktopRail ? LcbMetrics.sidebarWidth : 24,
      right: desktopRail ? 0 : 24,
      top: 24,
      bottom: 24,
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: RepaintBoundary(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: Container(
            key: shellKey,
            width: expand ? double.maxFinite : width,
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPadding),
            decoration: BoxDecoration(
              color: LcbColors.dialogSurface,
              borderRadius: BorderRadius.circular(LcbRadius.sheet),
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
                  height: titleActions.isEmpty
                      ? titleHeight
                      : actionTitleHeight,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 7, right: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: LcbType.section,
                                    fontWeight: FontWeight.w600,
                                    color: LcbColors.dialogTitle,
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
                            ],
                          ),
                        ),
                        // 1.1.9 实测：圆钮 28×28、距卡右缘 14、距卡顶 17，图标
                        // 墨迹仍是 8×8（size 14）。行内右边界在 540，向内 4px
                        // 平移即可落到 516..543，且不影响其它子项的布局。
                        Transform.translate(
                          offset: const Offset(4, 1),
                          child: ClickGestureDetector(
                            key: closeKey,
                            focusDebugLabel: 'dialog-close',
                            onTap: onClose ?? () => Navigator.of(context).pop(),
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: LcbColors.dialogField,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.close,
                                size: 14,
                                color: LcbColors.dialogQuiet,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (flexibleChild) Flexible(child: child) else child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 1.1.9 弹框里的「独立列表项卡片」：每一项各自一块灰底圆角卡，卡片之间
/// 留 8px 间隙（管理收藏夹 / 管理分组共用），而不是把所有行包进一整块大卡。
/// 间距放在每张卡上方（首项除外），末项下方就不会多出空白。
class LcbDialogItemCard extends StatelessWidget {
  const LcbDialogItemCard({
    super.key,
    required this.child,
    this.height,
    this.isFirst = false,
  });

  final Widget child;
  final double? height;

  /// 是否为列表第一项；第一项不需要上方间隙。
  final bool isFirst;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: isFirst ? 0 : 8),
    child: SizedBox(
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: LcbColors.dialogGroup,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        child: child,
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
  /// 强调色是运行时值，不能作为 const 默认参数，故构造函数非 const：
  /// [fill] 为 null 时解析成当前色板的 primaryDim，切换强调色后随整棵树
  /// 重建取到新色，保证弹框主按钮同步变色。
  LcbDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.height = 50,
    Color? fill,
    this.foreground = Colors.white,
    this.radius = 12,
    this.fontSize = 16,
    this.fontWeight = FontWeight.w700,
    this.disabledFill,
    this.disabledForeground,
  }) : fill = fill ?? LcbColors.primaryDim;

  final String label;
  final VoidCallback? onPressed;
  final double height;
  final Color fill;
  final Color foreground;
  final double radius;
  final double fontSize;
  final FontWeight fontWeight;

  /// 禁用态配色；省略时沿用 Material 默认灰色。
  final Color? disabledFill;
  final Color? disabledForeground;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final baseStyle = ElevatedButton.styleFrom(
      backgroundColor: fill,
      foregroundColor: foreground,
      disabledBackgroundColor: disabledFill,
      disabledForegroundColor: disabledForeground,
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
    );
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: baseStyle.copyWith(
          // TV 遥控器聚焦时给按钮画一圈与单选行一致的深紫描边，并提亮覆盖色，
          // 否则 Material 默认焦点覆盖在紫色填充上几乎看不出来。
          shape: WidgetStateProperty.resolveWith((states) {
            final focused = states.contains(WidgetState.focused);
            return RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
              side: focused
                  ? const BorderSide(color: Color(0xFF5B4BDB), width: 3)
                  : BorderSide.none,
            );
          }),
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return const Color(0x33FFFFFF);
            }
            if (states.contains(WidgetState.focused)) {
              return const Color(0x29FFFFFF);
            }
            if (states.contains(WidgetState.hovered)) {
              return const Color(0x14FFFFFF);
            }
            return null;
          }),
        ),
        child: Text(label),
      ),
    );
  }
}

/// 1.1.9 弹框里的灰底输入行：49px 高、`#EFEFF2` 底、13px 圆角。
///
/// 底色由外层 Container 兜住：直接给 TextField 设 `filled` + `isDense` 时
/// 真正画出来的底色只有文字那一行，量出来远不到 49px。TextField 透明叠加
/// 在外层容器里，图标与文字还在原来的 12/40 缩进上。
class LcbDialogField extends StatefulWidget {
  const LcbDialogField({
    super.key,
    required this.controller,
    required this.hint,
    this.icon,
    this.obscureText = false,
    this.maxLines = 1,
    this.height = 49,
    this.autofocus = false,
    this.onChanged,
    this.suffix,
  });

  final TextEditingController controller;
  final String hint;
  final IconData? icon;
  final bool obscureText;
  final int maxLines;
  final double height;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  /// Optional trailing widget, e.g. the 1.1.9 clear glyph in a search field.
  final Widget? suffix;

  @override
  State<LcbDialogField> createState() => _LcbDialogFieldState();
}

class _LcbDialogFieldState extends State<LcbDialogField> {
  late final FocusNode _focusNode = FocusNode(
    debugLabel: 'dialog-field:${widget.hint}',
    onKeyEvent: _handleKey,
  );

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// 输入框默认把上下方向键都当成文本光标移动（单行也消费掉），遥控器一旦
  /// 聚焦到第一个输入框就再也出不去，表单后续字段和「添加」按钮永远到不了。
  ///
  /// 这里在文本编辑快捷键之前截获上下键：单行输入框始终用于切换焦点；多行
  /// 输入框只有光标已在首行/末行时才把焦点移出，其它行仍保留光标行间移动。
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final direction = key == LogicalKeyboardKey.arrowUp
          ? TraversalDirection.up
          : TraversalDirection.down;
      if (!_canLeaveVertically(direction)) return KeyEventResult.ignored;
      _moveFocus(direction);
      // 无论有没有找到目标都要消费：否则按键会继续冒泡到文本编辑快捷键，
      // 不会移动焦点、还可能改动选区。
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select) {
      // 遥控器确认键：软键盘被返回键收起后，再按确认键重新唤起。
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _canLeaveVertically(TraversalDirection direction) {
    if (widget.maxLines <= 1 || widget.obscureText) return true;
    final text = widget.controller.text;
    final selection = widget.controller.selection;
    if (!selection.isValid) return true;
    final offset = selection.extentOffset.clamp(0, text.length);
    if (direction == TraversalDirection.up) {
      return !text.substring(0, offset).contains('\n');
    }
    return !text.substring(offset).contains('\n');
  }

  void _moveFocus(TraversalDirection direction) {
    // 不直接走 DirectionalFocusIntent：多行 TextField 内部自带纵向 Scrollable，
    // Flutter 的方向策略会把候选限制在这个内部滚动区里，结果永远找不到框外的
    // 下一个字段/按钮（单行框没有纵向 Scrollable，所以不受影响）。这里按当前
    // 弹窗作用域里的几何位置自己找上/下最近的落点。
    final scope = _focusNode.nearestScope;
    if (scope == null) return;
    final current = _focusNode.rect;
    if (current.isEmpty) return;
    final nodes = scope.traversalDescendants;
    FocusNode? best;
    var bestScore = double.infinity;
    for (final node in nodes) {
      if (node == _focusNode ||
          node == scope ||
          node is FocusScopeNode ||
          node.parent == null ||
          node.context == null ||
          !node.canRequestFocus ||
          node.skipTraversal ||
          node.rect.isEmpty) {
        continue;
      }
      final rect = node.rect;
      final double gap;
      if (direction == TraversalDirection.down) {
        gap = rect.top - current.bottom;
        if (rect.bottom <= current.top + 1) continue;
      } else {
        gap = current.top - rect.bottom;
        if (rect.top >= current.bottom - 1) continue;
      }
      // 同行的其它列不算上下目标；完全在侧面的候选直接排除。
      if (rect.left >= current.right || rect.right <= current.left) continue;
      final dx = (rect.center.dx - current.center.dx).abs();
      final score = (gap < 0 ? 0.0 : gap) + dx * 0.15;
      if (score < bestScore) {
        bestScore = score;
        best = node;
      }
    }
    if (best == null) return;
    best.requestFocus();
    final targetContext = best.context;
    if (targetContext != null) {
      try {
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.5,
          duration: Duration.zero,
        );
      } on Object {
        // 目标不在滚动容器里时没有可滚动的视口，焦点已切换即可。
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _focusNode,
      builder: (context, _) {
        final focused = _focusNode.hasFocus;
        return Container(
          height: widget.height,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.field),
          ),
          // 焦点描边画在前景，不占用内边距：聚焦前后输入框高度与文字位置不变。
          // 注意必须始终传入非空 foregroundDecoration：否则 Container 会在聚焦时
          // 多包一层 DecoratedBox，子树结构变化导致 TextField 状态重建、刚打开的
          // 输入法连接被丢弃，软键盘和遥控器输入的地址都写不进去。
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(LcbRadius.field),
            border: focused
                ? Border.all(color: const Color(0xFF5B4BDB), width: 2)
                : null,
          ),
          // Windows 桌面端带前缀图标的输入行（输入区与图标按基线对齐）
          // 汉字偏上 3px（见 LcbFieldOptics），只对文字区（含提示、光标）做
          // 绘制位移；不带图标的多行框和 Android 都不位移。
          child: LcbFieldOptics.nudgeText(
            TextField(
              controller: widget.controller,
              focusNode: _focusNode,
              obscureText: widget.obscureText,
              maxLines: widget.obscureText ? 1 : widget.maxLines,
              autofocus: widget.autofocus,
              onChanged: widget.onChanged,
              cursorColor: LcbColors.primary,
              style: TextStyle(
                fontSize: LcbType.title,
                height: 1.3,
                color: LcbColors.text,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: widget.hint,
                hintStyle: TextStyle(
                  fontSize: LcbType.title,
                  color: LcbColors.textTertiary,
                ),
                prefixIcon: widget.icon == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: LcbFieldOptics.keepIcon(
                          Icon(
                            widget.icon,
                            size: 16,
                            color: LcbColors.textTertiary,
                          ),
                          shift: 3,
                        ),
                      ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 28,
                  minHeight: 0,
                ),
                suffixIcon: widget.suffix,
                suffixIconConstraints: widget.suffix == null
                    ? null
                    : const BoxConstraints(minWidth: 40, minHeight: 0),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                filled: false,
              ),
            ),
            shift: widget.icon == null ? 0 : 3,
          ),
        );
      },
    );
  }
}

/// 1.1.9 表单按钮下方的两行说明：11.5px、`#6E6E73`、居中。
/// 原版把说明放在按钮下面而不是上面，文字本身也是 settings 行注的颜色。
class LcbDialogNote extends StatelessWidget {
  /// [color] 是可空以避开 const 默认值限制；null 时在 build 里取当前主题的
  /// settingsQuiet，深色模式下自动跟随。
  const LcbDialogNote({super.key, required this.text, this.color});

  final String text;
  final Color? color;

  /// 实际生效色；null 时取当前主题的 settingsQuiet。
  Color get effectiveColor => color ?? LcbColors.settingsQuiet;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontSize: LcbType.label,
      height: 1.5,
      color: effectiveColor,
    ),
  );
}
