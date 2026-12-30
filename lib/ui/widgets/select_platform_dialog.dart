/// 搜索页右侧折叠圆钮打开的「选择平台」弹框（对齐 1.1.9 原版）。
///
/// 弹框用统一白色外壳，两列等宽灰底圆角卡片列出「全部」与每个有结果的
/// 站点及真实数量；点卡片立刻切换筛选并关闭弹框。
library;

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/search.dart';
import 'lcb_dialog_shell.dart' show LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;
import 'remote_focusable.dart' show RemoteGestureDetector;

const selectPlatformDialogShellKey = ValueKey('select-platform-shell');
const selectPlatformAllKey = ValueKey('select-platform-all');

ValueKey<String> selectPlatformSiteKey(String site) =>
    ValueKey('select-platform-site-$site');

Future<void> showSelectPlatformDialog(
  BuildContext context, {
  required List<SearchSiteSummary> sites,
  required int total,
  required String? selected,
  required ValueChanged<String?> onSelected,
}) =>
    showRemoteDialog<void>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (_) => _SelectPlatformDialog(
        sites: sites,
        total: total,
        selected: selected,
        onSelected: onSelected,
      ),
    );

class _SelectPlatformDialog extends StatelessWidget {
  const _SelectPlatformDialog({
    required this.sites,
    required this.total,
    required this.selected,
    required this.onSelected,
  });

  static const columnGap = 10.0;

  final List<SearchSiteSummary> sites;
  final int total;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) => LcbDialogShell(
    title: '选择平台',
    // 沿用统一 558 外壳；窄屏由外壳自己收紧到可用宽度，弹框内始终保持两列。
    expand: true,
    bottomPadding: 22,
    shellKey: selectPlatformDialogShellKey,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - columnGap) / 2;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: LcbDialogShell.titleGap),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: columnGap,
                  runSpacing: columnGap,
                  children: [
                    _PlatformCard(
                      key: selectPlatformAllKey,
                      width: cardWidth,
                      label: '全部',
                      count: total,
                      selected: selected == null,
                      onTap: () {
                        onSelected(null);
                        Navigator.of(context).pop();
                      },
                    ),
                    for (final site in sites)
                      _PlatformCard(
                        key: selectPlatformSiteKey(site.site),
                        width: cardWidth,
                        label: site.site,
                        count: site.count,
                        selected: selected == site.site,
                        onTap: () {
                          onSelected(site.site);
                          Navigator.of(context).pop();
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _PlatformCard extends StatelessWidget {
  const _PlatformCard({
    super.key,
    required this.width,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? Colors.white : LcbColors.text;
    return RemoteGestureDetector(
      onTap: onTap,
      debugLabel: 'select-platform:$label',
      child: Container(
        width: width,
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? LcbColors.primaryDim : LcbColors.dialogGroup,
          borderRadius: BorderRadius.circular(LcbRadius.card),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$count',
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
