import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/detail_nav.dart';
import '../../core/nav.dart' show lcbMineTabFollow, lcbMineTabHistory;
import '../../core/resources_state.dart';
import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../models/node_project.dart';
import '../../services/jar_cache_status.dart';
import '../../services/node_project_manager.dart';
import '../../services/script_runtime.dart' show isCspApi;
import '../../services/store.dart';
import 'follow_calendar_page.dart';
import '../widgets/add_source_menu.dart' show showAddSourceMenu;
import '../widgets/choice_dialog.dart'
    show LcbChoiceOption, showLcbChoiceDialog;
import '../widgets/group_chips.dart';
import '../widgets/l10n_text.dart';
import '../widgets/media_card.dart';
import '../widgets/node_project_dialogs.dart';
import '../widgets/poster_art.dart';
import '../widgets/remote_focusable.dart';
import '../widgets/search_field.dart';
import '../widgets/source_dialogs.dart';

/// 资源页：源订阅与网络挂载的列表。
///
/// The original shows each source as a white card with a light-grey icon that
/// varies with the source type (TVBox / CatVod / Emby / Mount), a bold name, a
/// blue "当前使用 · N 部" status line, a red latency value on the right and a
/// "···" overflow button. The list is read from the store's persisted source
/// list and tapping a card switches the active source.
///
/// The header's three tool icons drive the view from here through [state]:
/// 三条滑块横线 toggles grouping, 放大镜 opens the filter row, 对勾圆圈 turns the
/// cards into checkboxes. None of them touch the stored sources — leaving the
/// mode puts the list straight back.
class ResourcesPage extends StatelessWidget {
  const ResourcesPage({super.key, required this.state});

  final LcbResources state;

  /// 资源页上 Node 项目的分组名，同时也是文件夹名与搜索别名。
  static const String nodeGroupLabel = 'Node.js';

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    return ListenableBuilder(
      // Node 项目有自己的进程/日志状态，和资源页的筛选/多选状态一起监听。
      listenable: Listenable.merge([state, store.nodeProjects]),
      builder: (context, _) {
        final all = store.sources;
        final nodeManager = store.nodeProjects;
        final nodes = nodeManager?.projects ?? const <NodeProject>[];
        if (all.isEmpty && nodes.isEmpty) {
          return Center(
            child: _EmptyHint(
              // Same glyph as the 资源 bottom-nav entry (lcbNavEntrySource).
              icon: CupertinoIcons.tray_2,
              title: '还没有资源',
              subtitle: nodeManager == null
                  ? '添加 Emby 服务器或 TVBox 影视源后，就能在“首页”里看到海报墙。'
                  : '添加 Emby 服务器、TVBox 影视源，或登记本机 Node.js 项目后，就能在“首页”里看到海报墙。',
              actionLabel: '添加资源',
              onAction: () => showAddSourceMenu(context),
            ),
          );
        }

        final current = store.currentSourceId;
        // One directory read for the whole page: every card asks the same
        // question ("is this source's jar in the cache?"), and the answer is
        // the same for all of them.
        final jarIndex = JarCacheIndex.read();
        final query = state.query.trim().toLowerCase();
        final searching = query.isNotEmpty;
        final visible = <SourceInfo>[
          for (final source in all)
            if (!searching || _matches(source, query)) source,
        ];
        final visibleNodes = <NodeProject>[
          for (final project in nodes)
            if (!searching || _projectMatches(project, query)) project,
        ];

        final width = MediaQuery.sizeOf(context).width;
        final horizontal = LcbMetrics.settingsPaddingFor(width);
        final horizontalRight = LcbMetrics.settingsPaddingRightFor(width);
        final padding = EdgeInsets.fromLTRB(horizontal, 6, horizontalRight, 40);

        final settings = store.settings;
        final layout = settings.sourceLayout;
        final groups = store.sourceGroups;
        final tabs = <GroupChipTab>[
          if (settings.showAllSourceGroup)
            GroupChipTab(
              id: kGroupTabAll,
              label: '全部',
              count: all.length + nodes.length,
            ),
          for (final group in groups)
            GroupChipTab(
              id: group.name,
              label: group.name,
              count: group.count,
            ),
          if (nodes.isNotEmpty)
            GroupChipTab(
              id: kGroupTabNode,
              label: nodeGroupLabel,
              count: nodes.length,
            ),
        ];
        var activeTab = state.activeGroup;
        if (activeTab == null || !tabs.any((tab) => tab.id == activeTab)) {
          activeTab = tabs.isEmpty ? null : tabs.first.id;
        }

        final folderView = layout == 'folder' && !searching;
        final selecting = state.selecting;

        var shownSources = const <SourceInfo>[];
        var shownNodes = const <NodeProject>[];
        if (searching) {
          // 搜索不参与分组筛选：搜的是全部资源。
          shownSources = visible;
          shownNodes = visibleNodes;
        } else if (!folderView) {
          if (activeTab == kGroupTabAll) {
            shownSources = all;
            shownNodes = nodes;
          } else if (activeTab == kGroupTabNode) {
            shownNodes = nodes;
          } else if (activeTab != null) {
            shownSources = [
              for (final source in all)
                if (store.sourceGroupOf(source) == activeTab) source,
            ];
          }
        }

        // 多选底栏的「全选」覆盖当前看得到的条目。
        List<String> visibleIds;
        if (folderView) {
          final open = state.folderOpen;
          if (open == null) {
            visibleIds = [
              for (final source in all) source.id,
              for (final project in nodes) project.id,
            ];
          } else {
            visibleIds = [
              for (final source in all)
                if (store.sourceGroupOf(source) == open) source.id,
              if (open == nodeGroupLabel)
                for (final project in nodes) project.id,
            ];
          }
        } else {
          visibleIds = [
            for (final source in shownSources) source.id,
            for (final project in shownNodes) project.id,
          ];
        }

        final searchBar = state.filtering
            ? _ResourceSearchBar(
                state: state,
                total: all.length + nodes.length,
              )
            : null;
        final footer = selecting
            ? _SelectFooter(state: state, visibleIds: visibleIds)
            : null;

        final showTabs = !folderView && !searching && tabs.isNotEmpty;
        final header = <Widget>[
          if (searchBar != null)
            Padding(
              padding: EdgeInsets.only(bottom: showTabs ? 12 : 6),
              child: searchBar,
            ),
          if (showTabs)
            Padding(
              // 与收藏页的胶囊条一致：12px 顶距，底部 6px + 列表 6px 顶距
              // 凑成 12px 的胶囊到内容间距。
              padding: const EdgeInsets.only(bottom: 6),
              child: GroupChipsBar(
                tabs: tabs,
                selectedId: activeTab,
                onSelected: state.selectGroup,
                keyPrefix: 'resource-tab',
              ),
            ),
        ];

        late final Widget body;
        if (folderView) {
          body = _folderBody(
            context,
            all: all,
            nodes: nodes,
            manager: nodeManager,
            current: current,
            jarIndex: jarIndex,
            padding: padding,
          );
        } else if (shownSources.isEmpty && shownNodes.isEmpty) {
          body = ListView(
            padding: padding,
            children: [
              if (searching)
                _NoMatchHint(query: state.query)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Text(
                    '这个分组还没有资源',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: LcbType.bodyLarge,
                      color: LcbColors.textSecondary,
                    ),
                  ),
                ),
            ],
          );
        } else if (selecting) {
          body = _rowsBody(
            context,
            sources: shownSources,
            nodes: shownNodes,
            manager: nodeManager,
            current: current,
            jarIndex: jarIndex,
            padding: padding,
            selecting: true,
            reorderable: false,
          );
        } else if (layout == 'list' || (searching && layout == 'folder')) {
          // 列表项卡片：支持长按拖动改顺序（与旧版平铺视图一致）。
          body = _rowsBody(
            context,
            sources: shownSources,
            nodes: shownNodes,
            manager: nodeManager,
            current: current,
            jarIndex: jarIndex,
            padding: padding,
            selecting: false,
            reorderable: layout == 'list',
          );
        } else {
          body = _cardsBody(
            context,
            sources: shownSources,
            nodes: shownNodes,
            manager: nodeManager,
            current: current,
            jarIndex: jarIndex,
            padding: padding,
            selecting: false,
          );
        }

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header.isNotEmpty)
              Padding(
                // 参考收藏页：顶部统一 12px，分组标签不贴着页面顶缘。
                padding: EdgeInsets.fromLTRB(horizontal, 12, horizontalRight, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: header,
                ),
              ),
            Expanded(child: body),
            if (footer != null) footer,
          ],
        );
        return content;
      },
    );
  }

  Widget _cardsBody(
    BuildContext context, {
    required List<SourceInfo> sources,
    required List<NodeProject> nodes,
    required NodeProjectManager? manager,
    required String? current,
    required JarCacheIndex jarIndex,
    required EdgeInsets padding,
    required bool selecting,
  }) {
    final store = StoreScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = (constraints.maxWidth - padding.left - padding.right)
            .clamp(0.0, double.infinity);
        const gap = 12.0;
        final cols = ((available + gap) / (190 + gap)).floor().clamp(1, 6);
        final itemWidth = cols == 1
            ? available
            : (available - gap * (cols - 1)) / cols;
        return ListView(
          padding: padding,
          children: [
            if (sources.isNotEmpty)
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final source in sources)
                    SizedBox(
                      width: itemWidth,
                      child: _SourceTileCard(
                        key: ValueKey('resource-card-${source.id}'),
                        source: source,
                        selected: source.id == current,
                        jarIndex: jarIndex,
                        selecting: selecting,
                        checked: state.selected.contains(source.id),
                        onTap: selecting
                            ? () => state.toggleSelected(source.id)
                            : () => store.selectSource(source.id),
                        onMenu: selecting
                            ? null
                            : () => showSourceMenu(context, source),
                      ),
                    ),
                ],
              ),
            if (manager != null && nodes.isNotEmpty) ...[
              if (sources.isNotEmpty) const SizedBox(height: 12),
              for (final project in nodes) _nodeCard(context, project, manager),
            ],
          ],
        );
      },
    );
  }

  Widget _rowsBody(
    BuildContext context, {
    required List<SourceInfo> sources,
    required List<NodeProject> nodes,
    required NodeProjectManager? manager,
    required String? current,
    required JarCacheIndex jarIndex,
    required EdgeInsets padding,
    required bool selecting,
    required bool reorderable,
  }) {
    final store = StoreScope.of(context);
    Widget rowFor(SourceInfo source) => _SourceRow(
      key: ValueKey('resource-card-${source.id}'),
      source: source,
      selected: source.id == current,
      jarIndex: jarIndex,
      selecting: selecting,
      checked: state.selected.contains(source.id),
      onTap: selecting
          ? () => state.toggleSelected(source.id)
          : () => store.selectSource(source.id),
      onMenu: selecting ? null : () => showSourceMenu(context, source),
    );
    if (reorderable && !selecting && sources.isNotEmpty) {
      return ReorderableListView.builder(
        padding: padding,
        // Long-press the whole row to drag, matching the old flat list; the
        // desktop default drag handle would add a glyph the original lacks.
        buildDefaultDragHandles: false,
        itemCount: sources.length,
        onReorderItem: (oldIndex, newIndex) =>
            _reorder(context, store.sources, sources, oldIndex, newIndex),
        footer: manager == null || nodes.isEmpty
            ? null
            : Column(
                children: [
                  for (final project in nodes)
                    _nodeCard(context, project, manager),
                ],
              ),
        itemBuilder: (context, index) => ReorderableDelayedDragStartListener(
          key: ValueKey('resource-drag-${sources[index].id}'),
          index: index,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: rowFor(sources[index]),
          ),
        ),
      );
    }
    return ListView(
      padding: padding,
      children: [
        for (final source in sources)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: rowFor(source),
          ),
        if (manager != null)
          for (final project in nodes) _nodeCard(context, project, manager),
      ],
    );
  }

  Widget _folderBody(
    BuildContext context, {
    required List<SourceInfo> all,
    required List<NodeProject> nodes,
    required NodeProjectManager? manager,
    required String? current,
    required JarCacheIndex jarIndex,
    required EdgeInsets padding,
  }) {
    final store = StoreScope.of(context);
    final open = state.folderOpen;
    if (state.selecting && open == null) {
      // 多选在文件夹网格里没有可点的勾选框：退回列表行，勾选逻辑与列表一致。
      return _rowsBody(
        context,
        sources: all,
        nodes: nodes,
        manager: manager,
        current: current,
        jarIndex: jarIndex,
        padding: padding,
        selecting: true,
        reorderable: false,
      );
    }
    if (open != null) {
      if (open == nodeGroupLabel) {
        if (manager != null && nodes.isNotEmpty) {
          return ListView(
            padding: padding,
            children: [
              _folderCrumb(nodeGroupLabel, nodes.length),
              const SizedBox(height: 8),
              for (final project in nodes) _nodeCard(context, project, manager),
            ],
          );
        }
      } else {
        final members = [
          for (final source in all)
            if (store.sourceGroupOf(source) == open) source,
        ];
        if (members.isNotEmpty) {
          return ListView(
            padding: padding,
            children: [
              _folderCrumb(open, members.length),
              const SizedBox(height: 8),
              for (final source in members)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SourceRow(
                    key: ValueKey('resource-card-${source.id}'),
                    source: source,
                    selected: source.id == current,
                    jarIndex: jarIndex,
                    selecting: state.selecting,
                    checked: state.selected.contains(source.id),
                    onTap: state.selecting
                        ? () => state.toggleSelected(source.id)
                        : () => store.selectSource(source.id),
                    onMenu: state.selecting
                        ? null
                        : () => showSourceMenu(context, source),
                  ),
                ),
            ],
          );
        }
      }
    }

    final entries = <_FolderEntry>[
      for (final group in store.sourceGroups)
        _FolderEntry(
          name: group.name,
          sources: [
            for (final source in all)
              if (store.sourceGroupOf(source) == group.name) source,
          ],
          nodeCount: 0,
        ),
      if (nodes.isNotEmpty)
        _FolderEntry(
          name: nodeGroupLabel,
          sources: const [],
          nodeCount: nodes.length,
        ),
    ];
    if (entries.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = (constraints.maxWidth - padding.left - padding.right)
            .clamp(0.0, double.infinity);
        const gap = 12.0;
        final cols = ((available + gap) / (150 + gap)).floor().clamp(1, 6);
        final itemWidth = cols == 1
            ? available
            : (available - gap * (cols - 1)) / cols;
        return ListView(
          padding: padding,
          children: [
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final entry in entries)
                  SizedBox(
                    width: itemWidth,
                    child: _SourceFolderCard(
                      key: ValueKey('resource-folder-${entry.name}'),
                      name: entry.name,
                      count: entry.sources.length + entry.nodeCount,
                      availableCount: entry.sources
                          .where((source) => source.latencyMs > 0)
                          .length,
                      sources: entry.sources,
                      onTap: () => state.openFolder(entry.name),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _folderCrumb(String name, int count) {
    return Align(
      alignment: Alignment.centerLeft,
      child: RemoteGestureDetector(
        key: const ValueKey('resource-folder-back'),
        onTap: state.closeFolder,
        debugLabel: 'resource-folder-back',
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.chevron_left,
                size: 18,
                color: LcbColors.textTertiary,
              ),
              const SizedBox(width: 4),
              Text(
                '$name · $count',
                style: TextStyle(
                  fontSize: LcbType.subtitle,
                  fontWeight: FontWeight.w700,
                  color: LcbColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One card, wired to whichever mode the page is in: switching the active
  /// source normally, ticking a checkbox while 多选 is on.
  Widget _nodeCard(
    BuildContext context,
    NodeProject project,
    NodeProjectManager manager,
  ) => _NodeProjectCard(
    key: ValueKey('node-card-${project.id}'),
    project: project,
    manager: manager,
    selecting: state.selecting,
    checked: state.selected.contains(project.id),
    onTap: state.selecting
        ? () => state.toggleSelected(project.id)
        : () => showNodeProjectPanel(context, project.id),
    onMenu: state.selecting
        ? null
        : () => showNodeProjectMenu(context, project),
  );

  /// Node 项目没有站点，按名称、目录、入口和地址搜索；类型名也参与匹配。
  static bool _projectMatches(NodeProject project, String query) {
    if (project.name.toLowerCase().contains(query)) return true;
    if (project.address.toLowerCase().contains(query)) return true;
    if (project.directory.toLowerCase().contains(query)) return true;
    if (project.entry.toLowerCase().contains(query)) return true;
    return nodeGroupLabel.toLowerCase().contains(query);
  }

  /// Moves the dragged row to the dropped row's slot and writes the new order
  /// back. Works off `all`, not the filter: dragging while a query or a group
  /// tab is active still leaves the hidden sources where they were.
  void _reorder(
    BuildContext context,
    List<SourceInfo> all,
    List<SourceInfo> visible,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex == newIndex) return;
    final ids = [for (final source in all) source.id];
    final moved = visible[oldIndex].id;
    final target = visible[newIndex].id;
    final from = ids.indexOf(moved);
    final to = ids.indexOf(target);
    if (from < 0 || to < 0) return;
    ids.removeAt(from);
    ids.insert(to, moved);
    StoreScope.of(context).reorderSources(ids);
  }

  /// Name, address, type label and the sites it declared — the four things a
  /// person would search by when looking for "that one source".
  static bool _matches(SourceInfo source, String query) {
    if (source.name.toLowerCase().contains(query)) return true;
    if (source.url.toLowerCase().contains(query)) return true;
    if (source.type.sourceTypeLabel.toLowerCase().contains(query)) return true;
    final alias = sourceTypeSearchAliases[source.type];
    if (alias != null && alias.contains(query)) return true;
    for (final site in source.sites) {
      if (site.name.toLowerCase().contains(query)) return true;
    }
    return false;
  }
}

class _FolderEntry {
  const _FolderEntry({
    required this.name,
    required this.sources,
    required this.nodeCount,
  });

  final String name;
  final List<SourceInfo> sources;
  final int nodeCount;
}

/// The inline filter row that 放大镜 opens above the list.
class _ResourceSearchBar extends StatelessWidget {
  const _ResourceSearchBar({required this.state, required this.total});

  final LcbResources state;
  final int total;

  @override
  Widget build(BuildContext context) {
    return LcbSearchField(
      fieldKey: const ValueKey('resource-search-field'),
      clearKey: const ValueKey('resource-search-clear'),
      query: state.query,
      onChanged: state.setQuery,
      hintText: '在 $total 个资源里查找',
      autofocus: true,
    );
  }
}

/// The bar under the list while 多选 is on: 全选 / 已选 N / 删除.
class _SelectFooter extends StatelessWidget {
  const _SelectFooter({required this.state, required this.visibleIds});

  final LcbResources state;
  final List<String> visibleIds;

  @override
  Widget build(BuildContext context) {
    final count = state.selectedCount;
    final allPicked = visibleIds.isNotEmpty && count >= visibleIds.length;
    // 1.1.9 的多选底栏是一条浅灰圆角条，左右留 20、底部留 8，钉在窗口底边。
    // 由外层 Column 保证它不随列表内容多少上下移动。
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Container(
        key: const ValueKey('resource-select-footer'),
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.field),
        ),
        child: Row(
          children: [
            TextButton(
              onPressed: () => allPicked
                  ? state.clearSelected()
                  : state.selectAll(visibleIds),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                allPicked ? '取消全选' : '全选',
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  color: LcbColors.primary,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              '已选 $count 个',
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                color: LcbColors.textSecondary,
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: count == 0 ? null : () => _confirmDelete(context),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '删除',
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  color: count == 0 ? LcbColors.textTertiary : LcbColors.sysRed,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final store = StoreScope.of(context);
    final ids = state.selected.toList();
    final manager = store.nodeProjects;
    // Node 项目不在 store.sources 里：按 id 分开两路删，混选时用一个确认。
    final nodeIds = manager == null
        ? const <String>[]
        : [
            for (final id in ids)
              if (manager.byId(id) != null) id,
          ];
    final sourceIds = [
      for (final id in ids)
        if (!nodeIds.contains(id)) id,
    ];
    final bool? ok;
    if (nodeIds.isNotEmpty) {
      ok = await showDeleteNodeProjectsConfirm(
        context,
        nodeIds.length,
        sourceCount: sourceIds.length,
      );
    } else {
      ok = await showDeleteSourcesConfirm(context, ids);
    }
    if (ok != true) return;
    if (sourceIds.isNotEmpty) await store.removeSources(sourceIds);
    if (manager != null) {
      for (final id in nodeIds) {
        await manager.remove(id);
      }
    }
    state.clearSelected();
    state.toggleSelecting();
  }
}

/// 搜索没有命中时说的话，而不是留一片空白。
class _NoMatchHint extends StatelessWidget {
  const _NoMatchHint({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          Icon(
            CupertinoIcons.search,
            size: 28,
            color: LcbColors.textTertiary,
          ),
          const SizedBox(height: 10),
          Text(
            '没有名字、地址或站点含「$query」的资源',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: LcbType.bodyLarge,
              color: LcbColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Icon + tint for each source type. The original's `flutter.sources` carries a
/// `type` discriminator (`tvbox` / `cat` / `emby` / `webdav` / `alist` /
/// `mount` / `hiker` / `kazumi` / `php`); each gets a distinct glyph so the
/// list is scannable without opening a card.
extension SourceTypeStyle on String {
  IconData get sourceIcon {
    switch (this) {
      case 'cat':
        return CupertinoIcons.square_grid_2x2;
      case 'cms':
        return CupertinoIcons.globe;
      case 'emby':
        return CupertinoIcons.tv;
      case 'webdav':
      case 'alist':
      case 'mount':
        return CupertinoIcons.folder;
      case 'hiker':
      case 'kazumi':
        return CupertinoIcons.cloud;
      case 'php':
        return CupertinoIcons.gear;
      case 'py':
      case 'js':
        return CupertinoIcons.doc_text;
      case 'live':
        return CupertinoIcons.waveform_path_ecg;
      case 'jellyfin':
        return CupertinoIcons.tv;
      case 'tvbox':
      default:
        return CupertinoIcons.film;
    }
  }

  /// English label for the type, shared with the search dialog and the
  /// resource groups. Chinese names remain valid search terms.
  String get sourceTypeLabel => sourceTypeLabelOf(this);
}

String _latencyLabel(SourceInfo source) {
  final ms = source.latencyMs;
  if (ms <= 0) return '未检测';
  if (ms < 1000) return '${ms}ms';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

Color _latencyColor(SourceInfo source) {
  final ms = source.latencyMs;
  if (ms <= 0) return LcbColors.textTertiary;
  return ms < 1000 ? LcbColors.sysGreen : LcbColors.sysOrange;
}

String? _ageLabel(SourceInfo source) {
  if (source.checkedAt <= 0) return null;
  final days = DateTime.now()
      .difference(DateTime.fromMillisecondsSinceEpoch(source.checkedAt))
      .inDays;
  if (days <= 0) return '今天';
  return '$days 天前';
}

int? _inventoryCount(SourceInfo source) {
  switch (source.type) {
    case 'live':
      return source.channelCount > 0 ? source.channelCount : null;
    case 'php':
      return null;
    case 'emby':
    case 'jellyfin':
    case 'webdav':
    case 'alist':
    case 'mount':
      if (source.movieCount > 0) return source.movieCount;
      if (source.showCount > 0) return source.showCount;
      return null;
    default:
      final sites = source.searchableSites.length;
      return sites > 0 ? sites : null;
  }
}

String _inventoryText(SourceInfo source) {
  final count = _inventoryCount(source);
  if (count == null) return '';
  switch (source.type) {
    case 'live':
      return '$count 个频道';
    case 'emby':
    case 'jellyfin':
    case 'webdav':
    case 'alist':
    case 'mount':
      return source.movieCount > 0 ? '$count 部' : '$count 个目录';
    default:
      return '$count 个站点';
  }
}

/// 卡片副标题里要额外说明的状态：地址待拉取、待检测、未登录等。普通源返回 null。
String? _pendingHint(SourceInfo source) {
  switch (source.type) {
    case 'live':
      if (source.channelCount == 0 && source.url.isNotEmpty) return '待检测';
      return null;
    case 'php':
      return '无 PHP 运行时';
    case 'webdav':
    case 'alist':
    case 'mount':
      if (source.url.isEmpty) return '未设置地址';
      if (source.movieCount == 0 && source.showCount == 0) return '待检测';
      return null;
    case 'emby':
    case 'jellyfin':
      if (source.token.isEmpty) {
        return source.username.isEmpty ? '未连接 · 待登录' : '未连接 · ${source.username}';
      }
      if (source.movieCount == 0) return '待检测';
      return null;
    case 'js':
      final remote = source.url.trimLeft().toLowerCase().startsWith('http');
      if (!remote) return '本地 spider 文件 · 待宿主执行';
      if (source.searchableSites.isEmpty) return '地址待拉取';
      return null;
    default:
      if (source.url.isEmpty) return null;
      if (source.searchableSites.isEmpty) return '地址待拉取';
      return null;
  }
}

String _sourceSubtitle(
  SourceInfo source, {
  required bool selected,
  required bool detailed,
}) {
  final pending = _pendingHint(source);
  if (selected) {
    if (pending != null) return '当前使用 · $pending';
    final inventory = _inventoryText(source);
    if (detailed && inventory.isNotEmpty) return '当前使用 · $inventory';
    return '当前使用';
  }
  final parts = <String>[sourceTypeGroupLabel(source.type)];
  if (source.groupName.isNotEmpty) parts.add(source.groupName);
  if (pending != null) {
    parts.add(pending);
  } else if (detailed) {
    final inventory = _inventoryText(source);
    if (inventory.isNotEmpty) parts.add(inventory);
  }
  return parts.join(' · ');
}

(String, Color)? _jarLineOf(SourceInfo source, JarCacheIndex? jarIndex) {
  if (source.type != 'tvbox') return null;
  final usesJar = source.sites.any((site) => isCspApi(site.api));
  if (!usesJar) return null;
  final info = jarIndex == null
      ? jarRuntimeInfoOf(source.spider)
      : jarRuntimeInfoWith(source.spider, jarIndex);
  switch (info.state) {
    case JarRuntimeState.local:
      return ('本地 jar · 随包携带', LcbColors.quietLabel);
    case JarRuntimeState.cached:
      return ('jar 已缓存 · 离线可用', LcbColors.sysGreen);
    case JarRuntimeState.remote:
      return ('jar 未下载 · 需兼容环境', LcbColors.sysOrange);
    case JarRuntimeState.none:
      return null;
  }
}

/// 源图标：自定义图标优先，其次图标包，最后按类型取字形。
class _SourceGlyphBox extends StatelessWidget {
  const _SourceGlyphBox({required this.source, this.size = 36});

  final SourceInfo source;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      source.type.sourceIcon,
      size: size * 0.5,
      color: LcbColors.dialogTitle,
    );
    final Widget glyph;
    if (source.iconPath.isNotEmpty) {
      glyph = Image.file(
        File(source.iconPath),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback,
      );
    } else if (source.iconId.isEmpty) {
      glyph = fallback;
    } else {
      glyph = Image.asset(
        'assets/app_icons/${source.iconId}.webp',
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: LcbColors.dialogField,
        borderRadius: BorderRadius.circular(size <= 24 ? 7 : LcbRadius.control),
      ),
      child: glyph,
    );
  }
}

class _SelectDot extends StatelessWidget {
  const _SelectDot({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) => Container(
    width: 20,
    height: 20,
    decoration: BoxDecoration(
      color: checked ? LcbColors.primary : Colors.transparent,
      shape: BoxShape.circle,
      border: Border.all(
        color: checked ? LcbColors.primary : LcbColors.controlBorder,
        width: 1.5,
      ),
    ),
    child: checked
        ? const Icon(CupertinoIcons.checkmark_alt, size: 12, color: Colors.white)
        : null,
  );
}

/// 矩形卡片：资源排列里的「矩形卡片」形式。名称、类型/分组、延迟与两个计数。
class _SourceTileCard extends StatelessWidget {
  const _SourceTileCard({
    super.key,
    required this.source,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    this.jarIndex,
    this.selecting = false,
    this.checked = false,
  });

  final SourceInfo source;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMenu;
  final JarCacheIndex? jarIndex;
  final bool selecting;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final jarLine = _jarLineOf(source, jarIndex);
    final subtitle = _sourceSubtitle(source, selected: selected, detailed: false);
    final inventory = _inventoryCount(source);
    final age = _ageLabel(source);
    final second = source.movieCount > 0 ? '${source.movieCount}' : '-';
    final body = RemoteGestureDetector(
      key: ValueKey('resource-card-body-${source.id}'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      borderRadius: LcbRadius.panel,
      debugLabel: 'source-card:${source.id}',
      child: Container(
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
          border: Border.all(
            color: selected ? const Color(0xFF6FB2FC) : Colors.transparent,
            width: 1,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (selecting) ...[
                  _SelectDot(checked: checked),
                  const SizedBox(width: 8),
                ],
                _SourceGlyphBox(source: source, size: 32),
                const Spacer(),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.title,
                fontWeight: FontWeight.w700,
                color: LcbColors.text,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.label,
                color: selected ? LcbColors.primary : LcbColors.textTertiary,
              ),
            ),
            if (jarLine != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  jarLine.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: LcbType.micro, color: jarLine.$2),
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  _latencyLabel(source),
                  style: TextStyle(
                    fontSize: LcbType.label,
                    fontWeight: FontWeight.w600,
                    color: _latencyColor(source),
                  ),
                ),
                if (age != null)
                  Text(
                    ' · $age',
                    style: TextStyle(
                      fontSize: LcbType.labelSmall,
                      color: LcbColors.textTertiary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  CupertinoIcons.square_stack_3d_up,
                  size: 13,
                  color: LcbColors.textTertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  inventory == null ? '-' : '$inventory',
                  style: TextStyle(
                    fontSize: LcbType.labelSmall,
                    color: LcbColors.textTertiary,
                  ),
                ),
                const Spacer(),
                Icon(
                  CupertinoIcons.search,
                  size: 13,
                  color: LcbColors.textTertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  second,
                  style: TextStyle(
                    fontSize: LcbType.labelSmall,
                    color: LcbColors.textTertiary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (onMenu == null) return body;
    return Stack(
      children: [
        body,
        Positioned(
          top: 4,
          right: 4,
          child: RemoteGestureDetector(
            onTap: onMenu!,
            behavior: HitTestBehavior.opaque,
            debugLabel: 'source-menu:${source.id}',
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                CupertinoIcons.ellipsis,
                size: 16,
                color: LcbColors.textTertiary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 列表项卡片：一行一个资源，名称 + 类型/分组/数量副标题，右侧延迟与 ⋯。
class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.source,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    this.jarIndex,
    this.selecting = false,
    this.checked = false,
  });

  final SourceInfo source;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMenu;
  final JarCacheIndex? jarIndex;
  final bool selecting;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final jarLine = _jarLineOf(source, jarIndex);
    final subtitle = _sourceSubtitle(source, selected: selected, detailed: true);
    return Container(
      decoration: BoxDecoration(
        color: LcbColors.card,
        borderRadius: BorderRadius.circular(LcbRadius.panel),
        border: Border.all(
          color: selected ? const Color(0xFF6FB2FC) : Colors.transparent,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: RemoteGestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              borderRadius: LcbRadius.panel,
              debugLabel: 'source-card:${source.id}',
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                child: Row(
                  children: [
                    if (selecting) ...[
                      _SelectDot(checked: checked),
                      const SizedBox(width: 10),
                    ],
                    _SourceGlyphBox(source: source, size: 34),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: LcbType.title,
                              fontWeight: FontWeight.w600,
                              color: LcbColors.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: LcbType.caption,
                              color: selected
                                  ? LcbColors.primary
                                  : LcbColors.textTertiary,
                            ),
                          ),
                          if (jarLine != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                jarLine.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: LcbType.micro,
                                  color: jarLine.$2,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _latencyLabel(source),
                      style: TextStyle(
                        fontSize: LcbType.caption,
                        fontWeight: FontWeight.w600,
                        color: _latencyColor(source),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (onMenu != null)
            RemoteGestureDetector(
              onTap: onMenu!,
              behavior: HitTestBehavior.opaque,
              borderRadius: LcbRadius.panel,
              debugLabel: 'source-menu:${source.id}',
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 14, 14),
                child: Icon(
                  CupertinoIcons.ellipsis,
                  size: 18,
                  color: LcbColors.textTertiary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 文件夹视图的一张分组卡片：文件夹轮廓 + 组名/数量 + 可用数量徽标 + 前两个源图标。
class _SourceFolderCard extends StatelessWidget {
  const _SourceFolderCard({
    super.key,
    required this.name,
    required this.count,
    required this.availableCount,
    required this.sources,
    required this.onTap,
  });

  final String name;
  final int count;
  final int availableCount;
  final List<SourceInfo> sources;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final previews = sources.take(2).toList();
    return RemoteGestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      debugLabel: 'source-folder:$name',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 62,
            height: 14,
            decoration: BoxDecoration(
              color: LcbColors.card,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(10),
              ),
            ),
          ),
          Container(
            height: 118,
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
            decoration: BoxDecoration(
              color: LcbColors.card,
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(14),
                bottomLeft: Radius.circular(14),
                bottomRight: Radius.circular(14),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: LcbType.subtitle,
                          fontWeight: FontWeight.w700,
                          color: LcbColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: LcbType.caption,
                        fontWeight: FontWeight.w600,
                        color: LcbColors.textTertiary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (availableCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x2434C759),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.checkmark_circle_fill,
                          size: 12,
                          color: LcbColors.sysGreen,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '$availableCount',
                          style: TextStyle(
                            fontSize: LcbType.labelSmall,
                            fontWeight: FontWeight.w600,
                            color: LcbColors.sysGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (final source in previews)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: _SourceGlyphBox(source: source, size: 24),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 资源页里一条 Node.js 项目卡片：和源卡片同一外壳（白卡、16 圆角、浅蓝
/// 描边基准），状态行显示进程阶段而不是「当前使用」，右侧没有延迟数值。
class _NodeProjectCard extends StatelessWidget {
  const _NodeProjectCard({
    super.key,
    required this.project,
    required this.manager,
    required this.selecting,
    required this.checked,
    required this.onTap,
    required this.onMenu,
  });

  final NodeProject project;
  final NodeProjectManager manager;
  final bool selecting;
  final bool checked;
  final VoidCallback onTap;
  final VoidCallback? onMenu;

  (String, Color) get _status {
    switch (manager.phaseOf(project.id)) {
      case NodeProjectPhase.starting:
        return ('启动中…', LcbColors.sysGreen);
      case NodeProjectPhase.running:
        final pid = manager.pidOf(project.id);
        return (pid == null ? '运行中' : '运行中 · PID $pid', LcbColors.sysGreen);
      case NodeProjectPhase.exited:
        return ('已结束 · 退出码 0', LcbColors.textTertiary);
      case NodeProjectPhase.failed:
        return (manager.errorOf(project.id) ?? '启动失败', LcbColors.sysRed);
      case NodeProjectPhase.stopped:
        return ('已停止', LcbColors.textTertiary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (status, color) = _status;
    final resolvedUrl = manager.outputUrlOf(project);
    final outputSpec = project.outputSpec;
    final active = manager.isActive(project.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
          border: Border.all(color: const Color(0xFFE2EDF7), width: 1),
        ),
        child: Row(
          children: [
            Expanded(
              child: RemoteGestureDetector(
                onTap: onTap,
                behavior: HitTestBehavior.opaque,
                borderRadius: LcbRadius.panel,
                debugLabel: 'node-card:${project.id}',
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 0, 14),
                  child: Row(
                    children: [
                      if (selecting) ...[
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: checked
                                ? LcbColors.primary
                                : Colors.transparent,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: checked
                                  ? LcbColors.primary
                                  : LcbColors.controlBorder,
                              width: 1.5,
                            ),
                          ),
                          child: checked
                              ? const Icon(
                                  CupertinoIcons.checkmark_alt,
                                  size: 12,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: LcbColors.dialogField,
                          borderRadius: BorderRadius.circular(
                            LcbRadius.control,
                          ),
                        ),
                        child: Icon(
                          CupertinoIcons.chevron_left_slash_chevron_right,
                          size: 20,
                          color: LcbColors.dialogTitle,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              project.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: LcbType.section,
                                fontWeight: FontWeight.w700,
                                color: LcbColors.text,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: LcbType.body,
                                color: color,
                              ),
                            ),
                            if (resolvedUrl.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                resolvedUrl,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: LcbType.labelSmall,
                                  color: LcbColors.textTertiary,
                                ),
                              ),
                            ] else if (outputSpec.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                active
                                    ? '端口检测中… · $outputSpec'
                                    : '$outputSpec · 启动后自动检测端口并生成源',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: LcbType.labelSmall,
                                  color: LcbColors.textTertiary,
                                ),
                              ),
                            ] else ...[
                              const SizedBox(height: 2),
                              Text(
                                project.address.trim().isEmpty
                                    ? '未填输出路径 · 启动后不生成可切换的源'
                                    : '输出路径无效 · 不会生成可切换的源',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: LcbType.labelSmall,
                                  color: active
                                      ? LcbColors.sysOrange
                                      : LcbColors.textTertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        ResourcesPage.nodeGroupLabel,
                        style: TextStyle(
                          fontSize: LcbType.labelSmall,
                          fontWeight: FontWeight.w500,
                          color: LcbColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                  ),
                ),
              ),
            ),
            if (onMenu != null)
              RemoteGestureDetector(
                onTap: onMenu!,
                behavior: HitTestBehavior.opaque,
                borderRadius: LcbRadius.panel,
                debugLabel: 'node-menu:${project.id}',
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 16, 14),
                  child: Icon(
                    CupertinoIcons.ellipsis,
                    size: 18,
                    color: LcbColors.textTertiary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 1.1.9 把 收藏 / 历史 合并成侧栏「我的」，页头三标签共用同一张壳。
/// 三个正文都读真实数据：历史来自 `flutter.history`，收藏来自
/// `flutter.favorites`，追剧走真实 Trakt / Bangumi 账号与短剧追更。
class MinePage extends StatelessWidget {
  const MinePage({super.key});

  @override
  Widget build(BuildContext context) {
    final tab = StoreScope.of(context).mineTab;
    if (tab == lcbMineTabHistory) return const HistoryPage();
    if (tab == lcbMineTabFollow) return const FollowCalendarPage();
    return const FavoritesPage();
  }
}

/// 收藏正文：folder filter row（「全部 N」 + 每个文件夹一枚胶囊）+ 海报网格。
class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);

    final folders = store.favoriteFolders;
    final allFavorites = store.favorites;
    final query = store.favoritesQuery.trim();
    final visible = query.isEmpty
        ? store.visibleFavorites
        : store.visibleFavorites.where((e) => e.title.contains(query)).toList();

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: true),
      // Only a genuinely empty collection replaces the whole page. An empty
      // folder/search result must keep the chips so the user can get back.
      child: allFavorites.isEmpty
          ? Center(
              child: Transform.translate(
                offset: const Offset(0, -13),
                child: const _EmptyHint(
                  icon: CupertinoIcons.heart,
                  title: '还没有收藏影片',
                  subtitle: '在影片详情页点收藏后会放到这里',
                ),
              ),
            )
          : _FavoritesBody(
              folders: folders,
              favorites: visible,
              allFavorites: allFavorites,
              total: allFavorites.length,
              selectedFolderId: store.favoriteFolderId,
              onFolderSelected: store.setFavoriteFolder,
              searchOpen: store.favoritesSearchOpen,
              query: store.favoritesQuery,
              onQuery: store.setFavoritesQuery,
            ),
    );
  }
}

/// The favourites body: a folder filter row on top, then the poster grid.
class _FavoritesBody extends StatelessWidget {
  const _FavoritesBody({
    required this.folders,
    required this.favorites,
    required this.allFavorites,
    required this.total,
    required this.selectedFolderId,
    required this.onFolderSelected,
    required this.searchOpen,
    required this.query,
    required this.onQuery,
  });

  final List<FavoriteFolder> folders;
  final List<FavoriteEntry> favorites;

  /// Unfiltered collection. Folder chips must keep showing real counts even
  /// while another folder or a search query is active.
  final List<FavoriteEntry> allFavorites;
  final int total;
  final String? selectedFolderId;
  final ValueChanged<String?> onFolderSelected;
  final bool searchOpen;
  final String query;
  final ValueChanged<String> onQuery;

  @override
  Widget build(BuildContext context) {
    final pad = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
    String? folderName;
    for (final folder in folders) {
      if (folder.id == selectedFolderId) {
        folderName = folder.name;
        break;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (searchOpen)
          Padding(
            key: const ValueKey('favorites-search-pad'),
            // 搜索框与胶囊统一 12px 顶部留白，胶囊不再紧贴搜索框。
            padding: EdgeInsets.fromLTRB(pad, 12, pad, 0),
            child: _FavoritesSearchBar(query: query, onQuery: onQuery),
          ),
        Padding(
          key: const ValueKey('favorites-chips-pad'),
          // Keep the chips on the same 40px gutter as the 历史/收藏/追剧 tabs.
          // 顶部统一 12px：搜索开关切换时胶囊不跳动，也不贴着搜索框。
          // 12px total chip-to-poster gap: 8 here + 4 grid top below.
          padding: EdgeInsets.fromLTRB(pad, 12, pad, 8),
          child: _FolderFilterRow(
            folders: folders,
            allFavorites: allFavorites,
            total: total,
            selectedFolderId: selectedFolderId,
            onSelected: onFolderSelected,
          ),
        ),
        Expanded(
          child: favorites.isEmpty
              ? _FavoritesEmpty(
                  folderName: folderName,
                  query: query,
                  onReset: () {
                    onQuery('');
                    onFolderSelected(null);
                  },
                )
              : _FavoritesGrid(entries: favorites),
        ),
      ],
    );
  }
}

/// Inline filter row opened by the favourites header's 放大镜. Shares the
/// resource page's search-chrome (filled rounded tile, tinted magnifier,
/// borderless dense field) so the two pages read as one control family.
class _FavoritesSearchBar extends StatelessWidget {
  const _FavoritesSearchBar({required this.query, required this.onQuery});

  final String query;
  final ValueChanged<String> onQuery;

  @override
  Widget build(BuildContext context) {
    return LcbSearchField(
      fieldKey: const ValueKey('favorites-search-field'),
      clearKey: const ValueKey('favorites-search-clear'),
      query: query,
      onChanged: onQuery,
      hintText: '在收藏中查找',
      autofocus: true,
    );
  }
}

/// Empty result inside an otherwise populated collection. The filter row stays
/// mounted so a user who taps an empty folder can always get back to 全部.
class _FavoritesEmpty extends StatelessWidget {
  const _FavoritesEmpty({
    this.folderName,
    required this.query,
    required this.onReset,
  });

  final String? folderName;
  final String query;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final searching = query.trim().isNotEmpty;
    final title = searching
        ? '没有找到匹配的收藏'
        : folderName != null
            ? '「$folderName」还是空的'
            : '还没有收藏影片';
    final subtitle = searching
        ? '换个关键词，或清除筛选查看全部收藏。'
        : folderName != null
            ? '这部影片还没放进这个分组。点「全部」能看到未分组的收藏。'
            : '在影片详情页点收藏后会放到这里';
    return Center(
      child: Transform.translate(
        offset: const Offset(0, -13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _EmptyHint(
              icon: CupertinoIcons.heart,
              title: title,
              subtitle: subtitle,
            ),
            if (searching || folderName != null) ...[
              const SizedBox(height: 16),
              RemoteGestureDetector(
                onTap: onReset,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: LcbColors.primaryDim,
                    borderRadius: BorderRadius.circular(LcbRadius.sheet),
                  ),
                  child: const Text(
                    '查看全部',
                    style: TextStyle(fontSize: LcbType.bodyLarge, color: Colors.white),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Horizontal row of folder chips: 「全部 N」 then one chip per folder.
class _FolderFilterRow extends StatelessWidget {
  const _FolderFilterRow({
    required this.folders,
    required this.allFavorites,
    required this.total,
    required this.selectedFolderId,
    required this.onSelected,
  });

  final List<FavoriteFolder> folders;
  final List<FavoriteEntry> allFavorites;
  final int total;
  final String? selectedFolderId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _FolderChip(
            label: '全部',
            count: total,
            selected: selectedFolderId == null,
            onTap: () => onSelected(null),
          ),
          for (final folder in folders)
            Padding(
              padding: const EdgeInsets.only(left: 10),
              child: _FolderChip(
                label: folder.name,
                count: allFavorites
                    .where((e) => e.folderId == folder.id)
                    .length,
                selected: selectedFolderId == folder.id,
                onTap: () => onSelected(folder.id),
              ),
            ),
        ],
      ),
    );
  }
}

/// A single filter chip. 1.1.9 gives both states a capsule: selected is the
/// purple fill with white text, unselected is the same capsule in #F6F6F8
/// with dark text. Both carry a trailing count.
class _FolderChip extends StatelessWidget {
  const _FolderChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = selected ? Colors.white : LcbColors.text;
    return RemoteGestureDetector(
      onTap: onTap,
      child: Container(
        // 1.1.9 chip: 36px tall, 14px leading / 16px trailing inset.
        padding: const EdgeInsets.fromLTRB(14, 7, 16, 7),
        decoration: BoxDecoration(
          color: selected ? LcbColors.primaryDim : LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.sheet),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(
            fontSize: LcbType.subtitle,
            fontWeight: FontWeight.w500,
            color: textColor,
          ),
        ),
      ),
    );
  }
}

/// 收藏卡片 ⋯ 的 1.1.9 弹框：标题是影片名，浅灰选项区列出「移动到"XX"」
/// （每个其它收藏夹一行）与红色「取消收藏」，复用通用白色选择框外壳。
Future<void> _showFavoriteMenu(
  BuildContext context,
  FavoriteEntry entry,
) async {
  final store = StoreScope.of(context);
  final options = <LcbChoiceOption<String>>[
    for (final folder in store.favoriteFolders)
      if (folder.id != entry.folderId)
        (
          value: 'move:${folder.id}',
          label: '移动到“${folder.name}”',
          hint: null,
        ),
    (value: 'remove', label: '取消收藏', hint: null),
  ];
  final picked = await showLcbChoiceDialog<String>(
    context: context,
    title: entry.title,
    options: options,
    isCurrent: (_) => false,
    showCheck: false,
    dangerValue: 'remove',
  );
  if (picked == 'remove') {
    await store.toggleFavorite(entry);
  } else if (picked != null && picked.startsWith('move:')) {
    await store.moveFavoriteToFolder(entry.key, picked.substring(5));
  }
}

/// Responsive poster grid for the favourites page, reusing the home poster
/// card. 1.1.9 renders a 163x245 poster (x264..426, y122..366 at 1344x851);
/// home rails keep their wider 196px card, so this width is local to 收藏.
class _FavoritesGrid extends StatelessWidget {
  const _FavoritesGrid({required this.entries});

  static const posterWidth = 163.0;

  final List<FavoriteEntry> entries;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gutter = LcbMetrics.posterGap;
        final pad = LcbMetrics.pagePaddingFor(constraints.maxWidth);
        final columns =
            ((constraints.maxWidth - pad * 2 + gutter) /
                    (posterWidth + gutter))
                .floor()
                .clamp(3, 8);

        // Keep the left gutter aligned with the page; spend the leftover width
        // on the right so each cell is exactly the measured 163px. Narrow
        // phones fall back to evenly stretched cells instead of overflowing.
        final gridWidth = columns * posterWidth + (columns - 1) * gutter;
        final rightPad = constraints.maxWidth - pad - gridWidth;
        final fixed = rightPad >= 0;
        final cellWidth = fixed
            ? posterWidth
            : (constraints.maxWidth - pad * 2 - gutter * (columns - 1)) /
                columns;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            pad,
            4,
            fixed ? rightPad : pad,
            40,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 24,
            crossAxisSpacing: gutter,
            // PosterCard = poster (width*1.5) + 10 gap + one title line.
            // The title is a fixed 20px line; 2 extra pixels of headroom keep
            // the Column from overflowing regardless of the test font.
            mainAxisExtent: cellWidth * 1.5 + 32,
          ),
          itemCount: entries.length,
          itemBuilder: (_, i) {
            final entry = entries[i];
            final item = entry.toMediaItem();
            return PosterCard(
              item: item,
              width: cellWidth,
              onTap: () => LcbDetailScope.openOf(context, item),
              onMore: (_) => _showFavoriteMenu(context, entry),
            );
          },
        );
      },
    );
  }
}

/// 历史页：观看记录。默认是一行一卡的紧凑列表；页头「网格」按钮切到海报网格，
/// 两者都读同一份 `flutter.history`，不是两套假数据。批量选择时固定回列表，
/// 让「已选 N / 全选 / 删除 / 完成」始终有明确的行可点。
class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final entries = store.history;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (entries.isEmpty) {
          return const Center(
            child: _EmptyHint(
              icon: CupertinoIcons.clock,
              title: '还没有观看记录',
              subtitle: '看过的影片会自动记在这里',
            ),
          );
        }
        if (store.historyGrid && !store.historySelecting) {
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: true),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pad = LcbMetrics.pagePaddingFor(constraints.maxWidth);
                const gutter = LcbMetrics.posterGap;
                const cellWidth = 121.0;
                final usable = constraints.maxWidth - pad * 2;
                // 原版历史网格是固定窄卡，宽窗口只增加列数，不把卡片撑大。
                final columns = ((usable + gutter) / (cellWidth + gutter))
                    .floor()
                    .clamp(2, 12);
                return GridView.builder(
                  padding: EdgeInsets.fromLTRB(pad, 17, pad, 40),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 24,
                    crossAxisSpacing: gutter,
                    mainAxisExtent: cellWidth * 1.5 + 52,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (_, i) => _HistoryGridCard(
                    entry: entries[i],
                    width: cellWidth,
                  ),
                );
              },
            ),
          );
        }
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: true),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pad = LcbMetrics.pagePaddingFor(constraints.maxWidth);
              // On a phone each row fills the content column, the same width a
              // 资源 page source card gets. Desktop keeps the original 347px
              // card so the two-column wrap is unchanged.
              final rowWidth = constraints.maxWidth < 600
                  ? constraints.maxWidth - pad * 2
                  : 347.0;
              return Padding(
                padding: EdgeInsets.fromLTRB(pad, 17, pad, 40),
                child: Wrap(
                  spacing: 20,
                  runSpacing: 12,
                  children: [
                    for (final entry in entries)
                      _HistoryRow(entry: entry, width: rowWidth),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// 历史网格态的一张卡：原版在海报下只写剧名与当前集数，不重复进度条。
class _HistoryGridCard extends StatelessWidget {
  const _HistoryGridCard({required this.entry, required this.width});

  final HistoryEntry entry;
  final double width;

  @override
  Widget build(BuildContext context) {
    void openDetail() => LcbDetailScope.openOf(
      context,
      entry.toMediaItem(),
      episodeIndex: entry.episodeIndex,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: openDetail,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(LcbRadius.sm),
                child: SizedBox(
                  width: width,
                  height: width * 1.5,
                  child: PosterArt(
                    seed: entry.title.hashCode,
                    image: entry.poster,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.text,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                entry.episode,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.caption,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

/// Centred empty state shared by the list pages. The original renders a bare
/// outline glyph in the sidebar-label grey with no tinted background chip.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  /// Only the resources page needs a filled call-to-action; the other empty
  /// hints stay quiet and keep their existing footprint.
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    // Long subtitles used to run to the very edge of the phone screen. The
    // regular phone gutter (16) still reads too tight here, so empty states
    // get at least 32 while wider layouts keep their usual page padding.
    final pageGutter = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
    final gutter = pageGutter < 32 ? 32.0 : pageGutter;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 54, color: LcbColors.sidebarLabel),
          const SizedBox(height: 16),
          Text(
            title,
            style: TextStyle(
              fontFamily: LcbText.body,
              fontSize: LcbType.heading,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: LcbType.title,
              height: 1.6,
              color: LcbColors.settingsQuiet,
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 28),
            SizedBox(
              width: 212,
              height: 50,
              child: FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: LcbColors.primary,
                  foregroundColor: Colors.white,
                ).copyWith(
                  // 空资源页的「添加资源」是侧栏右键后落到的第一个焦点目标：
                  // 原生按钮没有可见焦点态，TV 上按了右键也看不出焦点在哪。
                  shape: WidgetStateProperty.resolveWith((states) {
                    final focused = states.contains(WidgetState.focused);
                    return RoundedRectangleBorder(
                      borderRadius: LcbRadius.pill(50),
                      side: focused
                          ? const BorderSide(
                              color: Color(0xFF5B4BDB),
                              width: 3,
                            )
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
                    return null;
                  }),
                ),
                child: LText(
                  actionLabel ?? '添加资源',
                  style: const TextStyle(
                    fontSize: LcbType.section,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One watch-history row: thumbnail, title, episode + progress line, a source
/// + time line, and a play button on the right. Hovering the card reveals a
/// delete button in its top-right corner.
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry, this.width = 347});

  final HistoryEntry entry;

  /// Row width. On a phone the caller passes the full content width (same as a
  /// resource card); desktop keeps the original 347px for the two-column wrap.
  final double width;

  String get _progressLabel {
    final pct = (entry.progress * 100).round();
    return '看到 $pct%';
  }

  String _timeSourceLabel(AppStore store) {
    final days = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(entry.updatedAt))
        .inDays;
    final time = days <= 0
        ? '今天'
        : days == 1
        ? '昨天'
        : '$days 天前';
    final src = store.siteNameOf(
      entry.sourceId,
      entry.siteKey,
      fallback: entry.sourceName ?? '猫源',
    );
    return '$time · $src';
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final selected = store.selectedHistoryKeys.contains(entry.key);
    void openDetail() => LcbDetailScope.openOf(
      context,
      entry.toMediaItem(),
      episodeIndex: entry.episodeIndex,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTap: () => store.enterHistorySelection(entry.key),
        // Touch has no right-click: long-press a row enters the same batch
        // selection mode with that row pre-picked, then normal taps toggle.
        onLongPress: () => store.enterHistorySelection(entry.key),
        onTap: () {
          if (store.historySelecting) {
            store.toggleHistorySelection(entry.key);
          } else {
            openDetail();
          }
        },
        child: Container(
          width: width,
          height: 104,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: LcbColors.card,
            borderRadius: BorderRadius.circular(LcbRadius.card),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(LcbRadius.sm),
                child: SizedBox(
                  width: 64,
                  height: 80,
                  child: PosterArt(
                    seed: entry.title.hashCode,
                    image: entry.poster,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.section,
                        fontWeight: FontWeight.w600,
                        color: LcbColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${entry.episode} · $_progressLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.body,
                        color: LcbColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      height: 2,
                      decoration: BoxDecoration(
                        color: const Color(0x33FFFFFF),
                        borderRadius: BorderRadius.circular(LcbRadius.hairline),
                      ),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: entry.progress.clamp(0.0, 1.0),
                        child: ColoredBox(color: LcbColors.primaryDim),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _timeSourceLabel(store),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.body,
                        color: LcbColors.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (store.historySelecting)
                Icon(
                  selected
                      ? CupertinoIcons.check_mark_circled_solid
                      : CupertinoIcons.circle,
                  size: 22,
                  color: selected
                      ? LcbColors.primaryDim
                      : LcbColors.textTertiary,
                )
              else
                _PlayButton(onTap: openDetail),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RemoteGestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: LcbColors.primaryDim,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          CupertinoIcons.play_fill,
          size: 12,
          color: Colors.white,
        ),
      ),
    );
  }
}
