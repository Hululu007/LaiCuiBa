/// 1.1.9 首页「切换资源 / 切换平台」合并弹框。
///
/// 原版一个弹框里同时换源和换站，两个视图用标题行的 ↔ 圆钮互换：
///   * 切换资源 —— 列出全部资源（图标 + 名称 + type 副标题 + 勾选）；
///   * 切换平台 —— 「自定义组件」折叠组 + TMDB 首页项 + 当前资源的站点，
///     站点支持列表/网格两态，标题行有定位、布局、搜索圆钮。
///
/// 数据全部来自真实 store：资源来自 [AppStore.sources]，站点来自当前资源的
/// [AppStore.activeSites]，自定义页面来自 [WidgetCenter.pages]。不造占位数据。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/store.dart';
import '../../services/widgets/widget_center.dart';
import 'group_chips.dart';
import 'lcb_dialog_shell.dart';
import 'remote_dialog_scope.dart';
import 'remote_focusable.dart';
import 'search_field.dart';

/// 首页入口打开哪一页：换源按钮给 [SourceSwitchTab.source]，平台按钮给
/// [SourceSwitchTab.platform]。打开后仍可用标题栏 ↔ 自由切换。
enum SourceSwitchTab { source, platform }

/// 打开合并弹框。[initialTab] 只决定首次落在资源还是平台视图。
Future<void> showSourceSwitchDialog(
  BuildContext context, {
  SourceSwitchTab initialTab = SourceSwitchTab.source,
}) {
  return showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => SourceSwitchDialog(initialTab: initialTab),
  );
}

class SourceSwitchDialog extends StatefulWidget {
  const SourceSwitchDialog({super.key, this.initialTab = SourceSwitchTab.source});

  final SourceSwitchTab initialTab;

  @override
  State<SourceSwitchDialog> createState() => _SourceSwitchDialogState();
}

class _SourceSwitchDialogState extends State<SourceSwitchDialog> {
  late SourceSwitchTab _tab = widget.initialTab;
  bool _grid = false;
  bool _searching = false;
  bool _customExpanded = false;
  String _query = '';
  // 「切换资源」的分组筛选：与资源页共用分组顺序与“全部”开关，但选中项是
  // 弹框自己的临时状态；搜索时不参与筛选。
  String? _sourceGroup;
  // 定位圆钮的锚点：平台页里当前勾选的站点 / 自定义组件行。用 GlobalKey
  // 而不是遍历列表，确保搜索过滤、列表/网格切换、折叠之后仍能找到那一行。
  final _siteLocateKey = GlobalKey();
  final _pageLocateKey = GlobalKey();
  // 平台页里 TMDB 项自己也是一次首页选择，选中时定位要能找到它。
  final _tmdbLocateKey = GlobalKey();

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _query = '';
    });
  }

  /// Locate 圆钮：真正把当前勾选的站点/组件滚进可视区。
  /// 先清搜索、切回列表、展开自定义组件让目标行一定在树里，等这一帧布局
  /// 完成后再用 Scrollable.ensureVisible 滚过去（1.1.9 的定位行为）。
  void _locate() {
    setState(() {
      if (_searching) {
        _searching = false;
        _query = '';
      }
      _grid = false;
      _customExpanded = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _siteLocateKey.currentContext ??
          _pageLocateKey.currentContext ??
          _tmdbLocateKey.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.45,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final isSource = _tab == SourceSwitchTab.source;
    // 桌面沿用 1.1.9 量取的 558px 外壳；手机竖屏让外壳跟着可用宽度收窄，
    // 否则固定 558px 会在 411dp 的屏幕上溢出（原失败态弹框的 12px 边距就是
    // 为这个场景准备的）。
    final compact = MediaQuery.sizeOf(context).width < 600;
    return LcbDialogShell(
      width: compact ? double.maxFinite : 558,
      shellKey: const ValueKey('source-switch-shell'),
      closeKey: const ValueKey('source-switch-close'),
      title: isSource ? '切换资源' : '切换平台',
      bottomPadding: 16,
      // The two/three circular controls between the title and the close disc.
      titleActions: [
        _RoundAction(
          key: const ValueKey('source-switch-flip'),
          icon: CupertinoIcons.arrow_right_arrow_left,
          label: '切换资源与平台',
          onTap: () => setState(
            () => _tab = isSource ? SourceSwitchTab.platform : SourceSwitchTab.source,
          ),
        ),
        if (!isSource) ...[
          _RoundAction(
            key: const ValueKey('source-switch-locate'),
            icon: CupertinoIcons.scope,
            label: '定位当前选择',
            onTap: _locate,
          ),
          _RoundAction(
            key: const ValueKey('source-switch-layout'),
            icon: _grid
                ? CupertinoIcons.square_grid_2x2
                : CupertinoIcons.list_bullet,
            label: _grid ? '切换为列表' : '切换为网格',
            active: _grid,
            onTap: () => setState(() => _grid = !_grid),
          ),
        ],
        _RoundAction(
          key: ValueKey(isSource ? 'source-switch-search-src' : 'source-switch-search-site'),
          icon: CupertinoIcons.search,
          label: '搜索',
          active: _searching,
          onTap: _toggleSearch,
        ),
      ],
      child: SizedBox(
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1.1.9 量取：标题圆钮底到第一行数据顶 15px。其它弹框各自在
            // child 首部加这个间距，这里补上，避免贴在一起。
            const SizedBox(height: LcbDialogShell.titleGap),
            if (_searching) ...[
              // 与设置搜索、资源页筛选、收藏搜索共用同一只 1.1.9 搜索框。
              LcbSearchField(
                query: _query,
                hintText: isSource ? '搜索资源名称' : '搜索平台名称',
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: isSource
                  ? _SourceList(
                      store: store,
                      query: _query,
                      selectedGroup: _sourceGroup,
                      onSelectGroup: (id) =>
                          setState(() => _sourceGroup = id),
                    )
                  : _PlatformList(
                      store: store,
                      query: _query,
                      grid: _grid,
                      customExpanded: _customExpanded,
                      siteLocateKey: _siteLocateKey,
                      pageLocateKey: _pageLocateKey,
                      tmdbLocateKey: _tmdbLocateKey,
                      onToggleCustom: () =>
                          setState(() => _customExpanded = !_customExpanded),
                    ),
            ),
            // The explanatory line belongs to the platform view only -- the
            // original's 切换资源 sheet is just the resource list.
            if (!isSource) ...[
              const SizedBox(height: 10),
              Text(
                '只记住当前资源的首页选择，重启后保留。TMDB 和自定义组件里的条目会在当前资源中搜索；原平台与分类仍可随时切回。',
                style: TextStyle(
                  fontSize: LcbType.labelSmall,
                  height: 1.5,
                  color: LcbColors.textTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 34px disc with a muted-purple glyph -- 1.1.9 measures 34x34 with a
/// #9186C2 (LcbColors.primaryDim) icon at 14px. Active state fills the disc
/// with the primary purple. The shell's close disc stays 24px grey: that
/// chrome is shared by every dialog and must not change here.
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: RemoteGestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: active ? LcbColors.primary : LcbColors.dialogField,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 15,
            color: active ? Colors.white : LcbColors.primaryDim,
          ),
        ),
      ),
    );
  }
}

/// 切换资源：全部资源，选中项勾紫色。副标题按真实站点数给出。
class _SourceList extends StatelessWidget {
  const _SourceList({
    required this.store,
    required this.query,
    required this.selectedGroup,
    required this.onSelectGroup,
  });

  final AppStore store;
  final String query;
  final String? selectedGroup;
  final ValueChanged<String> onSelectGroup;

  @override
  Widget build(BuildContext context) {
    final needle = query.trim();
    final tabs = <GroupChipTab>[
      if (store.settings.showAllSourceGroup)
        GroupChipTab(
          id: kGroupTabAll,
          label: '全部',
          count: store.sources.length,
        ),
      for (final group in store.sourceGroups)
        GroupChipTab(id: group.name, label: group.name, count: group.count),
    ];
    var activeTab = selectedGroup;
    if (activeTab == null || !tabs.any((tab) => tab.id == activeTab)) {
      activeTab = tabs.isEmpty ? null : tabs.first.id;
    }
    final searching = needle.isNotEmpty;
    final sources = store.sources.where((source) {
      if (searching) return source.name.contains(needle);
      if (activeTab == null || activeTab == kGroupTabAll) return true;
      return store.sourceGroupOf(source) == activeTab;
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tabs.isNotEmpty && !searching) ...[
          GroupChipsBar(
            tabs: tabs,
            selectedId: activeTab,
            onSelected: onSelectGroup,
            keyPrefix: 'source-switch-group',
          ),
          const SizedBox(height: 12),
        ],
        Expanded(
          child: sources.isEmpty
              ? Center(
                  child: Text(
                    '没有匹配的资源',
                    style: TextStyle(
                      fontSize: LcbType.bodyLarge,
                      color: LcbColors.textTertiary,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: sources.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final source = sources[index];
                    final selected = source.id == store.currentSourceId;
                    final sites = source.searchableSites.length;
                    final kind = sourceTypeLabelOf(source.type);
                    return RemoteGestureDetector(
                      key: ValueKey('source-switch-item-${source.id}'),
                      onTap: () async {
                        await store.selectSource(source.id);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        height: 58,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: LcbColors.card,
                          borderRadius: BorderRadius.circular(LcbRadius.card),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: LcbColors.dialogSurface,
                                borderRadius: BorderRadius.circular(
                                  LcbRadius.control,
                                ),
                              ),
                              child: Icon(
                                switch (source.type) {
                                  'tvbox' => CupertinoIcons.film,
                                  'cat' => CupertinoIcons.square_grid_2x2,
                                  _ => CupertinoIcons.tray_2,
                                },
                                size: 16,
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
                                    sites == 0
                                        ? kind
                                        : '$kind · $sites 个站点',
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
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 切换平台：自定义组件折叠组 + TMDB 首页项 + 当前资源站点（列表/网格两态）。
class _PlatformList extends StatelessWidget {
  const _PlatformList({
    required this.store,
    required this.query,
    required this.grid,
    required this.customExpanded,
    required this.siteLocateKey,
    required this.pageLocateKey,
    required this.tmdbLocateKey,
    required this.onToggleCustom,
  });

  final AppStore store;
  final String query;
  final bool grid;
  final bool customExpanded;
  final GlobalKey siteLocateKey;
  final GlobalKey pageLocateKey;
  final GlobalKey tmdbLocateKey;
  final VoidCallback onToggleCustom;

  @override
  Widget build(BuildContext context) {
    final needle = query.trim();
    final sites = store.activeSites
        .where((site) => needle.isEmpty || site.name.contains(needle))
        .toList();
    final pages = WidgetCenter.pages(store);
    final homePageId = store.settings.homePageId;
    // TMDB 需要设置里的 API Key 才能提供首页内容：未配置时只显示引导文案，
    // 整行不可选、不参与勾选；配置后它才独占勾选，存的站点/组件页保持原值待切回。
    final tmdbConfigured = store.settings.tmdbApiKey.trim().isNotEmpty;
    final tmdbOn = tmdbConfigured && store.tmdbHomeEnabled;
    final currentKey = tmdbOn ? null : store.homeSite?.key;

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        // 自定义组件折叠组
        _GroupCard(
          icon: CupertinoIcons.square_grid_2x2,
          title: '自定义组件',
          subtitle: '用组件页面当这个资源的首页，搜索仍用这个资源',
          expanded: customExpanded,
          chevronDown: !customExpanded,
          onTap: onToggleCustom,
        ),
        if (customExpanded) ...[
          const SizedBox(height: 6),
          KeyedSubtree(
            key: !tmdbOn && homePageId.isEmpty ? pageLocateKey : null,
            child: _ChoiceRow(
              label: '使用资源自己的首页',
              selected: !tmdbOn && homePageId.isEmpty,
              onTap: () async {
                await WidgetCenter.setHomePage(store, null);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ),
          for (final page in pages) ...[
            const SizedBox(height: 2),
            KeyedSubtree(
              key: !tmdbOn && homePageId == page.id ? pageLocateKey : null,
              child: _ChoiceRow(
                label: page.displayName,
                selected: !tmdbOn && homePageId == page.id,
                onTap: () async {
                  await WidgetCenter.setHomePage(store, page.id);
                  if (context.mounted) Navigator.of(context).pop();
                },
              ),
            ),
          ],
        ],
        const SizedBox(height: 16),
        // TMDB 首页项：沿用原版分组标题的「TMDB + 副标题」外观；
        // 未配 Key 时副标题改为配置引导，整行禁用。
        KeyedSubtree(
          key: tmdbOn ? tmdbLocateKey : null,
          child: _ChoiceRow(
            key: const ValueKey('source-switch-tmdb'),
            label: 'TMDB',
            subtitle: tmdbConfigured
                ? '趋势、电影与剧集推荐'
                : '请先到设置配置 TMDB API Key',
            emphasized: true,
            selected: tmdbOn,
            onTap: tmdbConfigured
                ? () async {
                    await store.setTmdbHomeData(true);
                    if (context.mounted) Navigator.of(context).pop();
                  }
                : null,
          ),
        ),
        const SizedBox(height: 10),
        if (sites.isEmpty)
          Padding(
padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                '这个资源没有可切换的站点',
                style: TextStyle(fontSize: LcbType.bodyLarge, color: LcbColors.textTertiary),
              ),
            ),
          )
        else if (grid)
          _SiteGrid(
            store: store,
            sites: sites,
            currentKey: currentKey,
            locateKey: siteLocateKey,
          )
        else
          _SiteRows(
            store: store,
            sites: sites,
            currentKey: currentKey,
            locateKey: siteLocateKey,
          ),
      ],
    );
  }
}

/// Grey rounded card with a purple glyph and a chevron, used for the
/// 自定义组件 fold. Tapping toggles the rows beneath it.
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.expanded,
    required this.chevronDown,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool expanded;
  final bool chevronDown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RemoteGestureDetector(
      key: const ValueKey('source-switch-custom-fold'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: LcbColors.primaryContainer,
                borderRadius: BorderRadius.circular(LcbRadius.control),
              ),
              child: Icon(icon, size: 17, color: LcbColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: LcbType.title,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.labelSmall,
                      color: LcbColors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              chevronDown
                  ? CupertinoIcons.chevron_down
                  : CupertinoIcons.chevron_up,
              size: 14,
              color: LcbColors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.subtitle,
    this.emphasized = false,
  });

  final String label;
  final String? subtitle;
  final bool selected;

  /// 分组标题级别的字重与字号（TMDB 项沿用原版分组标题外观）。
  final bool emphasized;

  /// 为空表示这一行不可选：不接点击/手型光标/遥控确认；外观与其他行保持一致。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasDetail = subtitle != null;
    final title = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: emphasized ? LcbType.subtitle : LcbType.bodyLarge,
        color: selected ? LcbColors.primaryDim : LcbColors.text,
        fontWeight: emphasized || selected ? FontWeight.w700 : FontWeight.w400,
      ),
    );
    final Widget body = hasDetail
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              title,
              const SizedBox(height: 2),
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.caption,
                  color: LcbColors.textSecondary,
                ),
              ),
            ],
          )
        : title;
    final row = Row(
      children: [
        Expanded(child: body),
        if (selected)
          Icon(
            CupertinoIcons.checkmark_alt,
            size: 16,
            color: LcbColors.primaryDim,
          ),
      ],
    );
    return RemoteGestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: hasDetail
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: row,
              ),
            )
          : SizedBox(height: 40, child: row),
    );
  }
}

/// 站点列表：文字 + 分隔线 + 勾选，与 1.1.9 的列表态一致。
class _SiteRows extends StatelessWidget {
  const _SiteRows({
    required this.store,
    required this.sites,
    required this.currentKey,
    required this.locateKey,
  });

  final AppStore store;
  final List<SiteInfo> sites;
  final String? currentKey;
  final GlobalKey? locateKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final site in sites) ...[
          KeyedSubtree(
            key: site.key == currentKey ? locateKey : null,
            child: RemoteGestureDetector(
              key: ValueKey('source-switch-site-${site.key}'),
              onTap: () async {
                await store.selectHomeSite(site.key);
                if (context.mounted) Navigator.of(context).pop();
              },
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                height: 44,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        site.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: LcbType.title,
                          color: site.key == currentKey
                              ? LcbColors.primaryDim
                              : LcbColors.text,
                          fontWeight: site.key == currentKey
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (site.key == currentKey)
                      Icon(
                        CupertinoIcons.checkmark_alt,
                        size: 16,
                        color: LcbColors.primaryDim,
                      ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: LcbColors.cardDivider),
        ],
      ],
    );
  }
}

/// 站点网格：每行两个浅灰胶囊。
class _SiteGrid extends StatelessWidget {
  const _SiteGrid({
    required this.store,
    required this.sites,
    required this.currentKey,
    required this.locateKey,
  });

  final AppStore store;
  final List<SiteInfo> sites;
  final String? currentKey;
  final GlobalKey? locateKey;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < sites.length; i += 2) {
      final left = sites[i];
      final right = i + 1 < sites.length ? sites[i + 1] : null;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(child: _gridCell(context, left)),
              const SizedBox(width: 8),
              Expanded(
                child: right == null
                    ? const SizedBox.shrink()
                    : _gridCell(context, right),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _gridCell(BuildContext context, SiteInfo site) {
    final selected = site.key == currentKey;
    return KeyedSubtree(
      key: selected ? locateKey : null,
      child: RemoteGestureDetector(
        key: ValueKey('source-switch-site-${site.key}'),
        onTap: () async {
          await store.selectHomeSite(site.key);
          if (context.mounted) Navigator.of(context).pop();
        },
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: LcbColors.card,
            borderRadius: BorderRadius.circular(LcbRadius.control),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  site.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: LcbType.bodyLarge,
                    color: selected ? LcbColors.primaryDim : LcbColors.text,
                  ),
                ),
              ),
              if (selected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 14,
                  color: LcbColors.primaryDim,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
