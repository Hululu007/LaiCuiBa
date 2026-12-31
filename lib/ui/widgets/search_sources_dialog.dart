/// 「搜索哪些资源」-- 搜索页右下角圆钮打开的参与搜索资源选择器。
///
/// 对齐原版：标题右侧紫色圆钮可开启 / 关闭资源搜索框；下面是一行可左右滑动
/// 的分组 tab（全部 + 自定义分组 + 类型分组，与资源页同一套分组口径）；
/// 当前 tab 的全选 / 取消全选胶囊；资源列表为每项独立灰底圆角卡片，右侧
/// 对勾表示参与搜索。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/search_state.dart';
import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/store.dart' show SourceGroupInfo;
import 'group_chips.dart' show GroupChipTab, GroupChipsBar, kGroupTabAll;
import 'lcb_dialog_shell.dart'
    show LcbDialogField, LcbDialogItemCard, LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;
import 'remote_focusable.dart' show ClickGestureDetector, RemoteGestureDetector;

const searchSourcesSheetKey = ValueKey('search-sources-sheet');
const searchSourcesSearchButtonKey = ValueKey('search-sources-search-button');
const searchSourcesSearchFieldKey = ValueKey('search-sources-search-field');
const searchSourcesSelectAllKey = ValueKey('search-sources-select-all');

/// 弹框用统一 558 外壳，居中在侧栏右侧的内容列；窄屏由外壳自适应收紧。
/// 关闭弹框时若勾选有变化且已提交过关键词，按新选择自动重搜（原版行为）。
Future<void> showSearchSourcesSheet(BuildContext context) async {
  final search = LcbSearchScope.of(context);
  final store = StoreScope.of(context);
  final previous = search.selection;
  // 直播源没有站点、也不走关键词搜索，放进这个「勾选参与搜索」的列表只会
  // 给用户一个无效选项；store 里已有统一的可搜索源判定，这里只读结果。
  await showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _SearchSourcesDialog(
      search: search,
      sources: store.searchableSources,
      groups: store.searchableSourceGroups,
    ),
  );
  search.resubmitIfSelectionChanged(previous);
}

class _SearchSourcesDialog extends StatefulWidget {
  const _SearchSourcesDialog({
    required this.search,
    required this.sources,
    required this.groups,
  });

  final LcbSearch search;
  final List<SourceInfo> sources;
  final List<SourceGroupInfo> groups;

  @override
  State<_SearchSourcesDialog> createState() => _SearchSourcesDialogState();
}

class _SearchSourcesDialogState extends State<_SearchSourcesDialog> {
  final _query = TextEditingController();
  String _tab = kGroupTabAll;
  bool _searchOpen = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<SourceInfo> get _visible {
    final q = _query.text.trim().toLowerCase();
    return widget.sources.where((source) {
      if (_tab != kGroupTabAll && widget.groups.isNotEmpty) {
        // 与资源页一致：自定义分组优先，否则按类型分组。
        final group = source.groupName.isNotEmpty
            ? source.groupName
            : sourceTypeGroupLabel(source.type);
        if (group != _tab) return false;
      }
      if (q.isEmpty) return true;
      final haystack = [
        source.name,
        source.url,
        source.groupName,
        sourceTypeLabelOf(source.type),
        sourceTypeGroupLabel(source.type),
        sourceTypeSearchAliases[source.type] ?? '',
      ].join(' ').toLowerCase();
      return haystack.contains(q);
    }).toList(growable: false);
  }

  String get _tabLabel => _tab == kGroupTabAll ? '全部' : _tab;

  @override
  Widget build(BuildContext context) {
    final search = widget.search;
    final allIds = widget.sources.map((s) => s.id).toList(growable: false);
    final tabs = [
      GroupChipTab(
        id: kGroupTabAll,
        label: '全部',
        count: widget.sources.length,
      ),
      for (final group in widget.groups)
        GroupChipTab(
          id: group.name,
          label: group.name,
          count: group.count,
        ),
    ];

    return LcbDialogShell(
      title: '搜索哪些资源',
      shellKey: searchSourcesSheetKey,
      titleActions: [
        _CircleAction(
          key: searchSourcesSearchButtonKey,
          icon: CupertinoIcons.search,
          filled: true,
          onTap: () => setState(() {
            _searchOpen = !_searchOpen;
            // 收起搜索框时一并清掉筛选，避免看不见的输入仍影响列表。
            if (!_searchOpen) _query.clear();
          }),
        ),
      ],
      expand: true,
      flexibleChild: true,
      bottomPadding: 20,
      child: ListenableBuilder(
        listenable: search,
        builder: (context, _) {
          final visible = _visible;
          final allVisibleSelected = visible.isNotEmpty &&
              visible.every((s) => search.isSourceSelected(s.id));
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: LcbDialogShell.titleGap),
              if (_searchOpen) ...[
                LcbDialogField(
                  key: searchSourcesSearchFieldKey,
                  controller: _query,
                  hint: '搜索资源名称、地址或类型',
                  icon: CupertinoIcons.search,
                  onChanged: (_) => setState(() {}),
                  suffix: _query.text.isEmpty
                      ? null
                      : ClickGestureDetector(
                          focusDebugLabel: 'search-sources-clear',
                          onTap: () {
                            _query.clear();
                            setState(() {});
                          },
                          child: Icon(
                            CupertinoIcons.xmark_circle_fill,
                            size: 16,
                            color: LcbColors.textTertiary,
                          ),
                        ),
                ),
                const SizedBox(height: 12),
              ],
              GroupChipsBar(
                keyPrefix: 'search-source-tab',
                tabs: tabs,
                selectedId: _tab,
                onSelected: (id) => setState(() => _tab = id),
              ),
              const SizedBox(height: 12),
              if (widget.sources.isEmpty)
                const _NoSearchableSources()
              else ...[
                _SelectAllPill(
                  key: searchSourcesSelectAllKey,
                  allSelected: allVisibleSelected,
                  label: _tabLabel,
                  count: visible.length,
                  onTap: () {
                    final ids = visible.map((s) => s.id).toList();
                    if (allVisibleSelected) {
                      search.deselectSources(ids, allIds);
                    } else {
                      search.selectSources(ids, allIds);
                    }
                  },
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: _searchOpen ? 280 : 320,
                  ),
                  child: visible.isEmpty
                      ? const _NoMatchingSources()
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: visible.length,
                          itemBuilder: (_, i) {
                            final source = visible[i];
                            return LcbDialogItemCard(
                              // 每个兄弟卡片必须有唯一 key；固定常量会让
                              // 切换到 Column/ListView(children:) 时直接断言。
                              key: ValueKey('search-source-card-${source.id}'),
                              height: 68,
                              isFirst: i == 0,
                              child: _SourceRow(
                                key: const ValueKey('search-source-row'),
                                source: source,
                                selected: search.isSourceSelected(source.id),
                                onTap: () =>
                                    search.toggleSource(source.id, allIds),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 14),
                Text(
                  '点资源加入或取消，可同时选多个，也可以整组全选；网络挂载只能单独搜索。',
                  style: TextStyle(
                    fontSize: LcbType.body,
                    height: 1.4,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Only IPTV lists are configured: there is nothing a keyword search could hit,
/// so say so instead of showing an empty pill and a list with no rows.
class _NoSearchableSources extends StatelessWidget {
  const _NoSearchableSources();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 120),
        Icon(CupertinoIcons.tray_2, size: 32, color: LcbColors.settingsQuiet),
        const SizedBox(height: 14),
        Text(
          '还没有可搜索的影视资源',
          style: TextStyle(
            fontSize: LcbType.subtitle,
            fontWeight: FontWeight.w600,
            color: LcbColors.text,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '直播频道不支持按片名搜索，请先添加影视资源。',
          style: TextStyle(fontSize: LcbType.body, color: LcbColors.settingsQuiet),
        ),
      ],
    );
  }
}

class _NoMatchingSources extends StatelessWidget {
  const _NoMatchingSources();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Text(
        '没有匹配的资源',
        style: TextStyle(fontSize: LcbType.body, color: LcbColors.settingsQuiet),
      ),
    ),
  );
}

/// 标题栏右侧的圆形按钮：紫色为可切换的搜索开关，浅灰为关闭钮。
class _CircleAction extends StatelessWidget {
  const _CircleAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ClickGestureDetector(
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: filled ? LcbColors.primaryDim : LcbColors.dialogField,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 14,
            color: filled ? Colors.white : LcbColors.dialogQuiet,
          ),
        ),
      ),
    );
  }
}

/// 互斥胶囊：当前分组已全选时显示「取消选择“分组”」，否则「全选“分组”」。
class _SelectAllPill extends StatelessWidget {
  const _SelectAllPill({
    super.key,
    required this.allSelected,
    required this.label,
    required this.count,
    required this.onTap,
  });

  final bool allSelected;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        onTap: onTap,
        debugLabel: 'search-sources-select-all',
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: LcbColors.dialogGroup,
            borderRadius: LcbRadius.pill(30),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                allSelected
                    ? CupertinoIcons.minus_circle
                    : CupertinoIcons.check_mark_circled,
                size: 15,
                color: LcbColors.primaryDim,
              ),
              const SizedBox(width: 7),
              Text(
                '${allSelected ? '取消选择' : '全选'}“$label” ($count)',
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  fontWeight: FontWeight.w600,
                  height: 1.0,
                  color: LcbColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `TVBox · 59 个站点`, or just the English type label when nothing was parsed.
String _subtitleFor(SourceInfo source) {
  final kind = sourceTypeLabelOf(source.type);
  final sites = source.searchableSites.length;
  return sites == 0 ? kind : '$kind · $sites 个站点';
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.source,
    required this.selected,
    required this.onTap,
  });

  final SourceInfo source;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Container(
                key: const ValueKey('search-source-icon'),
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: LcbColors.dialogField,
                  borderRadius: BorderRadius.circular(LcbRadius.control),
                ),
                child: Icon(
                  switch (source.type) {
                    'tvbox' => CupertinoIcons.film,
                    'cat' => CupertinoIcons.square_grid_2x2,
                    _ => CupertinoIcons.tray_2,
                  },
                  size: 17,
                  color: LcbColors.text,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.subtitle,
                        fontWeight: FontWeight.w600,
                        height: 1.0,
                        color: LcbColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      // Naming the site count tells the user what ticking this
                      // source actually widens the search to.
                      _subtitleFor(source),
                      style: TextStyle(
                        fontSize: LcbType.body,
                        height: 1.0,
                        color: LcbColors.settingsQuiet,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (selected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 18,
                  color: LcbColors.primaryDim,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
