import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'lcb_dialog_shell.dart' show LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;

/// 1.1.9 通用单选弹框的一行。
typedef LcbChoiceOption<T> = ({T value, String label, String? hint});

/// 无说明时严格照截图 48.5；带说明的行给两行副标题留足高度。
double _choiceRowHeight(String? hint) =>
    hint == null || hint.isEmpty ? 48.5 : 64;

/// 1.1.9 白色单选弹框。
///
/// 尺寸取自 1.1.9「设置 → 播放 → 默认播放内核」原版截图（1344×851 窗口）：
/// 外壳 558×191 / 圆角 16；标题左边距 23；右上关闭圆钮 24；
/// 浅灰选项组左右距外壳 16、高 49/行、圆角 16；分隔线左右缩进 66/16；
/// 当前值勾选色 #9186C2。所有单选弹框统一走这里，不再临时拼 AlertDialog。
class LcbChoiceDialog<T> extends StatelessWidget {
  const LcbChoiceDialog({
    super.key,
    required this.title,
    required this.options,
    required this.isCurrent,
    this.footer,
    this.width = 558,
    this.showCheck = true,
    this.radioStyle = false,
    this.onPicked,
    this.dangerValue,
  });

  static const shellKey = Key('lcb_choice_dialog_shell');
  static const optionsKey = Key('lcb_choice_dialog_options');
  static const closeKey = Key('lcb_choice_dialog_close');
  static Key dividerKey(int index) =>
      ValueKey('lcb_choice_dialog_divider_$index');

  final String title;
  final List<LcbChoiceOption<T>> options;
  final bool Function(T value) isCurrent;
  final String? footer;
  final double width;

  /// 原版「导出 / 分享这个源」用同一套外壳，但两行只是动作、没有当前值勾选。
  /// 默认 true，其他单选弹框完全不受影响。
  final bool showCheck;

  /// 可空单选形态（原版「聚合搜索」截图）：行尾画圆形单选钮而不是对勾，
  /// 选中为实心圆点、未选为空心圆环，两项都未选即「关闭」。取消语义由
  /// 调用方处理（再点一次已选项），弹框本身照常 pop 所点的值。
  final bool radioStyle;

  /// 动作型弹框用：点击选项后先 pop，再把这个值交给调用方执行副作用。
  /// 空则沿用原样，只把值作为 Navigator.pop 的返回值。
  final void Function(T value)? onPicked;

  /// 破坏性动作（如「取消收藏」）用 #FF3B30 红字；1.1.9 量取。
  /// 只影响颜色，不改动勾选与点击行为；为 null 时全部保持默认深色。
  final T? dangerValue;

  @override
  Widget build(BuildContext context) => LcbDialogShell(
    shellKey: shellKey,
    closeKey: closeKey,
    title: title,
    width: width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: LcbDialogShell.titleGap),
        Container(
          key: optionsKey,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: LcbColors.dialogGroup,
            borderRadius: BorderRadius.circular(LcbRadius.sheet),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < options.length; i++) ...[
                SizedBox(
                  height: _choiceRowHeight(options[i].hint),
                  child: _ChoiceOptionRow(
                    label: options[i].label,
                    hint: options[i].hint,
                    showCheck: showCheck && isCurrent(options[i].value),
                    radio: radioStyle,
                    danger:
                        dangerValue != null &&
                        dangerValue == options[i].value,
                    onTap: () {
                      Navigator.of(context).pop(options[i].value);
                      onPicked?.call(options[i].value);
                    },
                  ),
                ),
                if (i != options.length - 1)
                  Divider(
                    key: dividerKey(i),
                    height: 1,
                    thickness: 1,
                    indent: 66,
                    endIndent: 16,
                    color: LcbColors.dialogDivider,
                  ),
              ],
            ],
          ),
        ),
        if (footer != null && footer!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              footer!,
              style: TextStyle(
                fontSize: LcbType.caption,
                color: LcbColors.sysGray,
                height: 1.5,
              ),
            ),
          ),
      ],
    ),
  );
}

/// 单选弹框里的一行。
///
/// InkWell 本身可聚焦（回车/空格触发），但主题里没有可见的焦点底色，TV 遥控
/// 器拿不准当前停在哪一项；这里用外框描边补上焦点指示，同时保留 InkWell 的
/// 原生确认键处理。
class _ChoiceOptionRow extends StatefulWidget {
  const _ChoiceOptionRow({
    required this.label,
    required this.hint,
    required this.showCheck,
    required this.danger,
    required this.onTap,
    this.radio = false,
  });

  final String label;
  final String? hint;
  final bool showCheck;
  final bool danger;
  final VoidCallback onTap;

  /// true 时行尾画圆形单选钮（[showCheck] 决定实心/空心），不画对勾。
  final bool radio;

  @override
  State<_ChoiceOptionRow> createState() => _ChoiceOptionRowState();
}

class _ChoiceOptionRowState extends State<_ChoiceOptionRow> {
  late final FocusNode _focusNode = FocusNode(
    debugLabel: 'choice-option:${widget.label}',
  );
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _focused
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF5B4BDB), width: 2),
            )
          : const BoxDecoration(),
      child: InkWell(
        focusNode: _focusNode,
        onFocusChange: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        focusColor: const Color(0x1A5B4BDB),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 18, right: 20),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.title,
                        // 1.1.9 白色选择/操作弹框的选项一律半粗体：
                        // 收藏卡片 ⋯ 的「移动到/取消收藏」、导出源的
                        // 「保存/复制」，以及外观模式等所有带勾选的
                        // 单选弹框。统一在共享组件里加粗，避免漏掉。
                        fontWeight: FontWeight.w600,
                        color: widget.danger
                            ? LcbColors.sysRed
                            : LcbColors.dialogTitle,
                      ),
                    ),
                    if (widget.hint != null && widget.hint!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          widget.hint!,
                          maxLines: 2,
                          style: TextStyle(
                            fontSize: LcbType.caption,
                            height: 1.3,
                            color: LcbColors.sysGray,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.radio)
                Icon(
                  widget.showCheck
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: widget.showCheck
                      ? LcbColors.primaryDim
                      : LcbColors.sysGray,
                )
              else if (widget.showCheck)
                Icon(Icons.check, size: 18, color: LcbColors.primaryDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// 打开与 [LcbChoiceDialog] 同一套样式的单选弹框。
Future<T?> showLcbChoiceDialog<T>({
  required BuildContext context,
  required String title,
  required List<LcbChoiceOption<T>> options,
  required bool Function(T value) isCurrent,
  String? footer,
  double width = 558,
  bool showCheck = true,
  bool radioStyle = false,
  T? dangerValue,
}) {
  return showRemoteDialog<T>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => LcbChoiceDialog<T>(
      title: title,
      options: options,
      isCurrent: isCurrent,
      footer: footer,
      width: width,
      showCheck: showCheck,
      radioStyle: radioStyle,
      dangerValue: dangerValue,
    ),
  );
}
