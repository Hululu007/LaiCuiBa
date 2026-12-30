/// 分组筛选标签条：资源页顶部与「切换资源」弹框共用。
///
/// 外观沿用 1.1.9 的胶囊标签：选中是主题紫底白字，未选中是浅灰底深字，
/// 文案为「分组名 + 数量」。资源页额外多一个 Node.js 伪分组，所以标签由
/// 调用方算好传入。
library;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'remote_focusable.dart';

/// 「全部」标签的 id。分组名不会包含 NUL，故不会与真实分组撞名。
const String kGroupTabAll = '\u0000all';

/// 资源页 Node.js 项目伪分组的 id。
const String kGroupTabNode = '\u0000node';

class GroupChipTab {
  const GroupChipTab({
    required this.id,
    required this.label,
    required this.count,
  });

  final String id;
  final String label;
  final int count;
}

class GroupChipsBar extends StatelessWidget {
  const GroupChipsBar({
    super.key,
    required this.tabs,
    required this.selectedId,
    required this.onSelected,
    this.keyPrefix = 'group-chip',
    this.padding = EdgeInsets.zero,
    this.keyForId,
  });

  final List<GroupChipTab> tabs;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  /// 控件 key 前缀：`<prefix>-all` / `<prefix>-node` / `<prefix>-group-<名字>`。
  final String keyPrefix;
  final EdgeInsetsGeometry padding;

  /// 自定义单个 id 对应的 key 段；默认加 `group-` 前缀以免与伪分组撞名。
  /// 搜索页平台 id 本身就是站点名，需要沿用 `site-chip-<站点名>` 的老 key。
  final String Function(String id)? keyForId;

  String _segment(String id) {
    if (keyForId != null) return keyForId!(id);
    if (id == kGroupTabAll) return 'all';
    if (id == kGroupTabNode) return 'node';
    return 'group-$id';
  }

  @override
  Widget build(BuildContext context) {
    if (tabs.isEmpty) return const SizedBox.shrink();
    final config = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: config.copyWith(
        // 标签条超出一行时左右滑动查看；桌面端默认不认鼠标拖动，显式放开。
        dragDevices: {...config.dragDevices, PointerDeviceKind.mouse},
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: [
            for (var i = 0; i < tabs.length; i++)
              Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: _GroupChip(
                  key: ValueKey('$keyPrefix-${_segment(tabs[i].id)}'),
                  debugLabel: '$keyPrefix:${_segment(tabs[i].id)}',
                  label: tabs[i].label,
                  count: tabs[i].count,
                  selected: tabs[i].id == selectedId,
                  onTap: () => onSelected(tabs[i].id),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({
    super.key,
    required this.debugLabel,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String debugLabel;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RemoteGestureDetector(
      onTap: onTap,
      debugLabel: debugLabel,
      child: Container(
        // 1.1.9 chip: 36px tall, 14px leading / 16px trailing inset.
        padding: const EdgeInsets.fromLTRB(14, 7, 16, 7),
        decoration: BoxDecoration(
          color: selected ? LcbColors.primaryDim : LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.sheet),
        ),
        child: Text(
          '$label $count',
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: LcbType.subtitle,
            fontWeight: FontWeight.w500,
            color: selected ? Colors.white : LcbColors.text,
          ),
        ),
      ),
    );
  }
}
