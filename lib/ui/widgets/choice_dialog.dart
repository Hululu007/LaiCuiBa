import 'package:flutter/material.dart';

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

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    child: RepaintBoundary(
      child: Container(
        key: shellKey,
      width: width,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 38),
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
            height: 24,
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
                    onTap: () => Navigator.of(context).pop(),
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
          const SizedBox(height: 15),
          Container(
            key: optionsKey,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFFF6F6F8),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < options.length; i++) ...[
                  SizedBox(
                    height: _choiceRowHeight(options[i].hint),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(options[i].value),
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
                                    options[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: Color(0xFF1D1D1F),
                                    ),
                                  ),
                                  if (options[i].hint != null &&
                                      options[i].hint!.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        options[i].hint!,
                                        maxLines: 2,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          height: 1.3,
                                          color: Color(0xFF8E8E93),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (isCurrent(options[i].value))
                              const Icon(
                                Icons.check,
                                size: 18,
                                color: Color(0xFF9186C2),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (i != options.length - 1)
                    Divider(
                      key: dividerKey(i),
                      height: 1,
                      thickness: 1,
                      indent: 66,
                      endIndent: 16,
                      color: const Color(0xFFEDEDF0),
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
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF8E8E93),
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
      ),
    ),
  );
}

/// 打开与 [LcbChoiceDialog] 同一套样式的单选弹框。
Future<T?> showLcbChoiceDialog<T>({
  required BuildContext context,
  required String title,
  required List<LcbChoiceOption<T>> options,
  required bool Function(T value) isCurrent,
  String? footer,
  double width = 558,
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
    ),
  );
}
