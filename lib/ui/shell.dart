import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:window_manager/window_manager.dart';

import '../core/detail_nav.dart';
import '../core/nav.dart';
import '../core/platform_info.dart';
import '../core/resources_state.dart';
import '../core/search_state.dart';
import '../core/store_scope.dart';
import '../core/theme.dart';
import 'widgets/field_optics.dart';
import '../models/models.dart';
import '../services/awake.dart';
import '../services/cat_panel_session.dart' show CatPanelSession;
import '../services/player/boss_key.dart';
import '../services/player/keyboard_shortcuts.dart' as shortcuts;
import '../services/player/line_auto_switch.dart';
import '../services/play_target.dart';
import '../services/short_drama_preload.dart';
import '../services/short_drama_preload_coordinator.dart';
import '../services/ai/subtitle_translate.dart';
import '../services/store.dart';
import '../services/tmdb.dart';
import '../services/track_choice.dart';
import '../services/tv_lan_host.dart' show TvLanHost;
import '../services/tv_mirror.dart' show TvLanBridge, TvMirrorController;
import '../services/tv_lan_pairing.dart' show TvWebMedia;
import '../services/widgets/widget_center.dart';
import 'custom/custom_home.dart';
import 'pages/common_pages.dart';
import 'pages/detail_page.dart';
import 'pages/grid_page.dart';
import 'pages/home_page.dart';
import 'pages/player_page.dart';
import 'pages/search_page.dart';
import 'pages/settings_page.dart';
import 'page_header.dart';
import 'widgets/l10n_text.dart';
import 'widgets/manual_scrape_dialog.dart';
import 'widgets/manage_folders_sheet.dart';
import 'widgets/manage_groups_dialog.dart';
import 'cat_panel_launcher.dart' show openCatPanel, resolveCatPanel;
import 'widgets/browse_dialog.dart';
import 'widgets/background_image.dart';
import 'widgets/shell_header.dart';
import 'widgets/shell_bottom_nav.dart';
import 'widgets/remote_nav_focus.dart';
import 'widgets/remote_focusable.dart';
import 'widgets/outline_grid_fab.dart';
import 'widgets/page_scroll.dart';
import 'widgets/add_source_menu.dart';
import 'widgets/source_dialogs.dart';
import 'widgets/source_switch_dialog.dart';
import 'widgets/cat_netdisk_login_dialog.dart' show showCatNetdiskLoginDialog;
import 'widgets/cat_panel_qr_card.dart'
    show openCatPanelInApp, showCatPanelOpenSheet;
import 'widgets/confirm_dialog.dart' show showLcbConfirmDialog;
import 'widgets/user_agreement_gate.dart' show UserAgreementGate;

/// 首页顶部平台按钮的文字上限。0 表示整名显示；按 rune 截断，避免切坏 emoji。
String clipPlatformName(String name, int limit) {
  if (limit <= 0) return name;
  final runes = name.runes;
  if (runes.length <= limit) return name;
  return '${String.fromCharCodes(runes.take(limit))}…';
}

/// 全局影视搜索只在首页常驻。资源与「我的 → 收藏」各有自己的局部搜索，
/// 历史/追剧/设置没有影视搜索场景；Ctrl+K 仍可在任何页唤出搜索。
bool shellPageShowsSearch(LcbPage page) => page == LcbPage.home;

/// 播放结束写历史后，详情页「继续」应该显示的集数。
///
/// 详情页的 episodeIndex 是打开时的一次性快照，不随 store 变；播完返回
/// 必须显式同步。只同步当前仍打开着的同一部作品，别的详情/从首页直接
/// 播放都不动，避免把别片的集数串到当前详情上。
int? resumeEpisodeAfterPlayback({
  required MediaItem? openDetail,
  required MediaItem played,
  required int? current,
  required int? playedEpisode,
}) {
  if (openDetail == null || openDetail.id != played.id) return current;
  return playedEpisode;
}

class Shell extends StatefulWidget {
  const Shell({
    super.key,
    this.agreementAccepted = true,
    this.onAgreementAccept,
    this.agreementExit,
  }) : assert(
          agreementAccepted || onAgreementAccept != null,
          'an unaccepted agreement gate needs onAgreementAccept',
        );

  /// 首次启动（或协议版本变更）未完成阅读时，协议仅占用首页内容区，
  /// 侧栏保持可见可切；只有点「同意并继续」才写入已接受版本。
  final bool agreementAccepted;
  final VoidCallback? onAgreementAccept;
  final Future<void> Function()? agreementExit;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  LcbPage _page = LcbPage.home;

  /// 原版语义：协议挂在首页，侧栏可以切换；切到其它页协议即消失，
  /// 未确认时下次启动回到首页还会再弹。
  bool get _showAgreementGate =>
      !widget.agreementAccepted && _page == LcbPage.home;
  final _header = LcbPageHeader('首页');

  /// 搜索框卸载后把焦点接回这里。Ctrl+K / Esc 绑在子树里的
  /// CallbackShortcuts 上，焦点一旦退回 root FocusScope 就再也收不到；
  /// 首次进入靠 autofocus，关闭搜索必须显式归还。
  final FocusNode _shellFocus = FocusNode();

  /// When a page asks to open a specific settings sub-page, remember it until
  /// SettingsPage mounts. Reset on every other navigation so the next ordinary
  /// visit to 设置 still starts at the root list.
  String? _settingsInitialSub;

  /// SettingsPage's sub-page is page state, not a route. Every navigation to
  /// 设置 gets a new key so a sidebar tap from inside a sub-page really returns
  /// to the root list (the header title alone cannot do that), and repeated
  /// deep links always land on their requested row.
  int _settingsPageId = 0;

  /// The store, captured here so the search mode can resolve which sites to fan
  /// out to. Assigned in didChangeDependencies, which also subscribes the shell
  /// to store changes -- that is what makes a newly added or deleted source
  /// reach the chip row without the search page knowing about sources at all.
  late AppStore _store;
  CatPanelSession? _catSession;

  /// Owns the 搜索 mode: the field in the header and the results in the column.
  late final _search = LcbSearch(
    sourceIds: () =>
        _store.searchableSources.map((source) => source.id).toList(),
    currentSourceId: () => _store.currentSource?.id,
    sitesProvider: (selection) => _store.sitesForSearch(
      selection,
      mode: _store.settings.aggregateSearchMode,
    ),
    realSearchStream: (keyword, {strict = false, onProgress, selection}) =>
        _store.searchRealStreamFor(
          selection,
          keyword,
          strict: strict,
          onProgress: onProgress,
        ),
    canReachSource: (selection) => _store.canSearchRealFor(selection),
    unavailableReason: (selection) =>
        _store.searchUnavailableReasonFor(selection),
    onRecordHistory: (keyword) => _store.recordSearchHistory(keyword),
  );

  /// Owns the 资源 page's transient view state: group tab, folder drilldown,
  /// filter row and 多选. The header's tool icons drive it and the list reads it.
  final LcbResources _resources = LcbResources();

  /// Non-null while the detail page is open in the content column.
  MediaItem? _detail;

  /// 未叠加手动刮削资料的详情原件。清除 TMDB 关联后从它重建，
  /// 否则旧海报/简介会残留在 [_detail] 里。
  MediaItem? _detailRaw;
  int? _detailEpisode;

  /// 详情页补拉剧集（收藏/历史这类轻量卡才需要）的加载/失败状态。
  /// 电视盒子/jar 源这一跳可能很慢或失败，没有它页面就是一片空白，
  /// 用户分不清是在加载、失败还是真的没剧集。
  bool _detailLoading = false;
  String? _detailError;

  /// 详情页的 TMDB 刮削结果。与 [_detail] 同一部片才生效；视频预览即使没开
  /// 详情刮削也会取一次预告片 key，所以与 [_detailTmdbApplied] 分开记。
  TmdbDetail? _detailTmdb;
  Map<int, String> _detailStills = const {};
  bool _detailTmdbApplied = false;
  String? _detailTmdbId;
  String? _detailTmdbSig;
  int _detailTmdbToken = 0;

  /// Non-null while a home rail's 「查看全部」 grid is open. The detail page
  /// can be pushed on top of it, so going back from a poster returns to the
  /// grid rather than to 首页.
  ///
  /// [items] is set for a local rail with no site category behind it (an IPTV
  /// group): its channels came with the home feed, so the grid reads them
  /// instead of asking the source for pages.
  ({String title, String typeId, Map<String, String> filters, List<MediaItem>? items, String? siteKey})?
  _grid;

  /// 递增的网格打开序号：`GridPage` 只在首次挂载时取数，同一标题/分类 id
  /// 或等长的本地列表连续打开时必须换 Key，否则会复用旧 State 显示旧内容。
  int _gridSerial = 0;

  /// 1.1.9 moved the browse panel inline: the header's ⊞ toggles a category
  /// filter row above the home content, and a pick shows that grid right there
  /// instead of pushing a page. Null choice means the home feed is showing.
  bool _homeBrowseOpen = false;
  BrowseChoice? _homeBrowseChoice;

  /// Non-null while the full-screen player is open on top of the shell.
  _PlayerSession? _player;

  /// 自动换线路各试过哪些线路，按「作品 + 集」分开。手动选线路或换集会重置，
  /// 自动切换则沿用，免得两条坏线路来回跳。
  final Map<String, LineAutoSwitch> _autoLineAttempts = {};

  /// 短剧下一集的磁盘缓存。播放页只知道自己这一集的时长，是否值得缓存由
  /// shell 结合设置判断。
  final ShortDramaPreloader _preloader = ShortDramaPreloader();

  /// 预载状态机（触发窗口、失败重试、提示文案）与延迟/重试计时器。
  final ShortDramaPreloadCoordinator _preloadCoord =
      ShortDramaPreloadCoordinator();
  Timer? _preloadTimer;

  /// 播放页顶部临时提示：预载开始/失败/完成时由 shell 写入，播放页监听后
  /// 走自己的 `_showNotice`，避免把 notice 控件搬进 shell。
  final ValueNotifier<String> preloadNotice = ValueNotifier<String>('');

  static String _lineAttemptKey(MediaItem item, int? episode) =>
      '${item.id}|${episode ?? -1}';

  /// One sleep guard for the whole shell. Shared across players because a step
  /// to the next episode mounts the new page before disposing the old one, and
  /// two independent guards would release the lock the new one just took.
  final Awake _awake = SystemAwake();

  /// Ctrl+Alt+H tells the player to pause, then the shell minimizes. One bus
  /// for the whole shell because the player is mounted above it, outside its
  /// shortcut scope, and only reaches the shell through callbacks.
  final BossKeyNotifier _bossKey = BossKeyNotifier();

  /// 当前可见的导航项，按「设置 → 导航栏」的顺序/显隐配置解析。
  /// 侧栏、底栏、方向键焦点都从这一份读，保证三者的顺序与显隐永不漂移。
  List<(IconData, String, LcbPage)> get _visibleNavItems => shellNavItems(
        _store.settings.navOrder,
        _store.settings.extra,
      );

  List<(String, List<(IconData, String, LcbPage)>)> get _visibleNavGroups =>
      resolvedNavGroups(_store.settings.navOrder, _store.settings.extra);

  /// 遥控器/方向键焦点：导航项在侧栏竖排，底栏横排，共用一条序列。
  /// 只在非 compact（侧栏可见）时挂到 widget 树；手机底栏用 Material 的
  /// NavigationBar，自带焦点处理，不走这里。
  ///
  /// 不是 final：入口显隐/排序变化后可见项数量与顺序都会变，_
  /// rebuildNavFocus 会 dispose 旧的、按新列表重建，避免方向键走到位却
  /// 指向已隐藏项。
  late RemoteNavFocus _navFocus;

  /// 上一次建焦点时用的配置签名；didChangeDependencies 里比对，变了才重建。
  String _navConfigKey = '';

  String get _navConfig =>
      '${_store.settings.navOrder.join(',')}|${_visibleNavItems.map((e) => e.$3.name).join(',')}';

  void _buildNavFocus() {
    final items = _visibleNavItems;
    final previous = _navConfigKey.isNotEmpty ? _navFocus : null;
    _navFocus = RemoteNavFocus(
      length: items.length,
      onActivate: (i) {
        if (i >= 0 && i < items.length) _select(items[i].$3);
      },
    );
    _navConfigKey = _navConfig;
    RemoteFocusRegistry.registerSidebar(_navFocus.nodes);
    RemoteFocusRegistry.focusSidebarCallback = () {
      if (_navFocus.nodes.isEmpty) return;
      final idx = _navFocus.index.clamp(0, _navFocus.nodes.length - 1);
      final node = _navFocus.nodes[idx];
      if (node.parent != null) node.requestFocus();
    };
    // 旧节点可能仍挂在即将卸载的侧栏上，帧后再释放，避免 dispose 一个还在
    // 焦点树里的节点导致「used after disposed」。新树这一帧已用上新节点。
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  /// 页面内容区。翻页键从这棵树里找当前页的滚动容器；播放器是它的兄弟节点，
  /// 不在树里，所以播放时按 PageUp/PageDown 不会滚到背后的页面。
  final _pageScrollKey = GlobalKey();

  static const _titles = {
    LcbPage.home: '首页',
    LcbPage.resources: '资源',
    LcbPage.favorites: '收藏',
    LcbPage.history: '历史',
    LcbPage.mine: '我的',
    LcbPage.settings: '设置',
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = StoreScope.of(context);
    final catSession = _store.catPanelSession;
    if (!identical(_catSession, catSession)) {
      final previous = _catSession;
      if (previous != null &&
          previous.netdiskLoginShower == _showCatNetdiskLogin) {
        previous.netdiskLoginShower = null;
        previous.clearAllPlaybackRetry();
      }
      _catSession = catSession;
      catSession.netdiskLoginShower = _showCatNetdiskLogin;
    }
    // 首次进入或「导航栏」顺序/显隐变化后，按当前可见项重建焦点序列。
    // 只在签名变化时做，避免 store 的无关通知（播放、收藏等）反复重建节点。
    if (_navConfigKey != _navConfig) {
      _buildNavFocus();
      // 电视/桌面打开就有可见焦点落在首个导航项；手机底栏节点没挂到树上，
      // context 为 null 时跳过，交给 Material NavigationBar 自己处理。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _navFocus.nodes.isNotEmpty &&
            _navFocus.nodes.first.context != null) {
          _navFocus.focusFirst();
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    // _navFocus 依赖 _store，在 didChangeDependencies 里建（见上）。
    // 内容视口登记给焦点注册表：侧栏右键、内容区边界与顶栏下键据此区分区域。
    RemoteFocusRegistry.contentKey = _pageScrollKey;
    // 「扫码控制 / 网页端」弹框通过桥读取抓帧、动作与播放能力，
    // 不直接依赖 Shell；关闭 Shell 时只在仍属于自己时释放。
    TvLanBridge.onAction = TvMirrorController.dispatchAction;
    TvLanBridge.favoritesProvider = _lanFavoritesPayload;
    TvLanBridge.webDetailProvider = _lanWebDetail;
    TvLanBridge.webPlayProvider = _lanWebPlay;
    TvLanBridge.webProgressHandler = _lanWebProgress;
    TvLanBridge.frameProvider = TvMirrorController.captureFrame;
    TvLanBridge.screenSizeProvider = TvMirrorController.screenSize;
  }

  @override
  void dispose() {
    // 实例方法 tear-off 每次读取都是新闭包，identical 永远为 false，
    // 这里要用 == 比较（同一对象的同一方法 tear-off 相等）。
    if (TvLanBridge.webPlayProvider == _lanWebPlay) {
      unawaited(TvLanHost.instance.stop());
      TvLanBridge.clear();
    }
    final catSession = _catSession;
    if (catSession != null) {
      if (catSession.netdiskLoginShower == _showCatNetdiskLogin) {
        catSession.netdiskLoginShower = null;
      }
      catSession.clearAllPlaybackRetry();
      _catSession = null;
    }
    RemoteFocusRegistry.unregisterContent(_pageScrollKey);
    RemoteFocusRegistry.focusSidebarCallback = null;
    RemoteFocusRegistry.unregisterSidebar();
    _header.dispose();
    _shellFocus.dispose();
    _search.dispose();
    _resources.dispose();
    _bossKey.dispose();
    _navFocus.dispose();
    _preloadTimer?.cancel();
    preloadNotice.dispose();
    super.dispose();
  }

  /// 老板键：应用内热键，先让播放器停住，有窗口能力才最小化窗口。
  /// 回来时点任务栏图标，播放页保持暂停，由用户点播放继续——窗口藏起来后
  /// 收不到第二次按键。移动端 / TV 没有 window_manager，只做暂停。
  void _triggerBossKey() {
    unawaited(triggerBossKey(
      canMinimizeWindow: detectLcbPlatform().windowManagement,
      onPause: _bossKey.fire,
      onMinimize: windowManager.minimize,
    ));
  }

  void _select(LcbPage page, {String? settingsSub}) {
    RemoteFocusRegistry.cancelPendingContentFocus();
    // 离开资源页时收起它的临时视图（搜索词、多选）：那些只对那一屏有意义。
    if (_page == LcbPage.resources && page != LcbPage.resources) {
      _resources.resetView();
    }
    if (page == LcbPage.settings) {
      // A fresh key forces a new SettingsPage even when the shell is already
      // showing 设置: its _sub would otherwise survive a sidebar tap and only
      // the header would flip back to 「设置」.
      _settingsPageId++;
    }
    setState(() {
      _page = page;
      _settingsInitialSub = page == LcbPage.settings ? settingsSub : null;
      _detailTmdbToken++;
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
      _grid = null;
    });
    _search.close();
    _header.reset(_titles[page]!, showSearch: shellPageShowsSearch(page));
    // 点击切页后把物理焦点也移到新项，方向键从新页面继续。
    // 只 select(index) 不够：焦点仍停在旧项，旧项继续画焦点框，
    // 于是出现「首页紫框 + 资源紫底」两个高亮并存的假象。
    final idx = _visibleNavItems.indexWhere((item) => item.$3 == page);
    if (idx >= 0) _navFocus.focusIndex(idx);
  }

  /// 内容区换页/关闭覆盖层后把焦点落在新内容的第一项；第一帧仍在加载时
  /// 由注册表挂起，等第一个可聚焦项挂载后自动补上。
  void _focusContentSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      RemoteFocusRegistry.focusContent();
    });
  }

  /// Enters 搜索 mode and puts the caret in the field.
  void _openSearch() {
    // 协议门禁展示时首页被整块替换，Ctrl+K 不能在这里打开搜索并抢走焦点，
    // 否则接受协议后会直接落到搜索页。
    if (_showAgreementGate) return;
    RemoteFocusRegistry.cancelPendingContentFocus();
    if (_search.isOpen) {
      _search.focus.requestFocus();
      return;
    }
    setState(() {
      _detailTmdbToken++;
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
    });
    _search.open();
    _header.push('', () {}, showSearch: false);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _search.focus.requestFocus(),
    );
  }

  /// 导航/推荐源的条目（id 带 `msearch:` 前缀，如「导航|万事顺遂」）没有
  /// 播放地址、是去别处搜的入口。原版点这类卡片直接跳搜索页并按片名搜；这里
  /// 复用搜索模式，把标题写进输入框后立刻提交。所有 msearch 入口——卡片
  /// 点击、播放按钮、首页 [HomePage.onSearchTitle] 回调——统一汇到这里，
  /// 搜索范围都遵循「搜索哪些资源」的默认勾选（进入搜索页默认只勾当前源）。
  ///
  /// 只搜当前源是有意收窄，不是忘了全源扇出：用户正停留在某个源上，默认
  /// 假设就是「先在当前源找这部片」；当前源搜不到时，用户会在「搜索哪些
  /// 资源」里自行勾选更多源（或全选）再搜，而不是一上来就全源扇出打满
  /// 所有站点。`open()` 每次都会把勾选重置回默认（当前源），所以已勾选的
  /// 多源在再次点 msearch 卡片后也会回到当前源——这与手动点搜索框进入
  /// 搜索页的行为一致。
  void _openSearchFor(String keyword) {
    if (keyword.trim().isEmpty) return;
    setState(() {
      _detailTmdbToken++;
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
      if (_search.isOpen) _search.close();
      _search.open();
    });
    // 标题写片名而不是空串：搜索态下 `_HeaderContent` 直接返回搜索框、不渲染
    // 标题，所以今天两者看起来一样；但空标题 + 一个空的返回回调只是靠「搜索
    // 分支永远先返回」才不出事，一旦哪天多一个渲染标题的分支，就是一条空白
    // 标题配一个点不动的返回箭头。
    _header.push(keyword, () {}, showSearch: false);
    // TextField 的输入框控制器由用户输入时自己维护；这里代码触发跳转，必须
    // 同步写一次，搜索框才会显示片名（setQuery 只更新状态，不碰控制器）。
    _search.text.text = keyword;
    _search.setQuery(keyword);
    _search.submit();
  }

  /// Hands a card's raw action back to its source instead of opening a detail
  /// page. The shell is a host: every card that carries an instruction —
  /// config panels (网弹|设置, 我的|网盘), market cards (说明-<url>, zip 直链,
  /// 更新提示开关), anything else — is forwarded verbatim. Only the source
  /// knows what its own action means; we never enumerate or reinterpret it.
  /// Hands a card's action to its source without blocking later taps.
  ///
  /// A config panel can take a minute to appear, and a jar stuck in its own
  /// poll loop shows nothing at all for minutes. The tap itself gives no
  /// feedback, so a silence notice is raised once the wait clearly isn't
  /// instant. Repeating the same card does not start a second call (the source
  /// joins the one already running); different cards stay independent, because
  /// blocking them would turn one slow panel into a dead site.
  Future<void> _forwardAction(MediaItem item) async {
    final notice = Timer(const Duration(milliseconds: 1200), () {
      _toast('源正在处理，请稍候…');
    });
    try {
      final ok = await _store.sourceAction(item);
      if (mounted && !ok) _toast('源没有响应这个操作');
    } finally {
      notice.cancel();
    }
  }

  /// A non-empty action means the source wants to handle this card itself,
  /// not open a detail/player page. No verb list, no shell-side interpretation.
  bool _isSourceAction(MediaItem item) =>
      (item.action?.trim().isNotEmpty ?? false);

  /// 「配置」站点（猫源 baseset）的卡片：通用配置 / 弹幕服务 / 网页入口。
  /// 它们不是影视，源在 detail 里顺手把配置网页交给浏览器打开并回一份空壳。
  bool _isCatConfigCard(MediaItem item) =>
      isCatConfigSiteKey(item.siteKey ?? '');

  /// 点「配置」卡片：原版两端行为不同——电脑端直接拿 loopback 面板地址
  /// （`http://127.0.0.1:<port>/website`）跳系统浏览器，不做其他动作；安卓端
  /// 转成局域网地址，并在「通用配置」这一项上拦截为「在应用里打开 / 用浏览器
  /// 打开 / 复制地址」三选一。其他配置卡片（弹幕服务等）交给源在 detail 里
  /// 打开配置网页，不进入详情。
  Future<void> _openCatConfigCard(MediaItem item) async {
    if (item.id == 'openInternalWebsite') {
      if (lcbIsMobilePlatform) {
        await _openCatConfigSheet();
      } else {
        await openCatPanel(context, store: _store);
      }
      return;
    }
    try {
      final full = await _store.detailReal(item);
      if (mounted && full == null) _toast('源没有响应这个操作');
    } on Object {
      if (mounted) _toast('源没有响应这个操作');
    }
  }

  Future<void> _openCatConfigSheet() async {
    final target = await resolveCatPanel(_store, source: _store.currentSource);
    if (!mounted) return;
    final uri = target.uri;
    if (uri == null) {
      _toast(target.reason ?? '当前没有可打开的配置网页。');
      return;
    }
    await showCatPanelOpenSheet(
      context,
      store: _store,
      loopbackUri: uri,
      title: '猫源配置网页',
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _closeSearch() {
    RemoteFocusRegistry.cancelPendingContentFocus();
    if (!_search.isOpen) return;
    setState(() => _search.close());
    _header.reset(_titles[_page]!, showSearch: shellPageShowsSearch(_page));
    // The field owned search.focus; once it unmounts, focus falls back to the
    // root scope, outside CallbackShortcuts. Hand it back explicitly so the
    // next Ctrl+K still reaches the shell.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _shellFocus.requestFocus(),
    );
  }

  /// 手动刮削记下的 TMDB 海报/简介叠加到详情；没刮削过原样返回。
  MediaItem _withManualTmdb(MediaItem item) {
    final match = _store.manualTmdbFor(item.title);
    return match == null ? item : item.withTmdbMeta(match);
  }

  /// 详情页需要走的 TMDB 功能开关（设置 -> TMDB）。
  bool get _tmdbScrapeOn => _store.settings.extra['tmdbDetailScrape'] == true;
  bool get _tmdbPreviewOn => _store.settings.extra['tmdbVideoPreview'] == true;

  /// 源条目更像剧集还是电影：多集、或最新集带「更新/集」按剧集猜；
  /// 单集电影不硬猜，交给匹配时按类型打分。
  bool? _preferTv(MediaItem item) {
    if (item.episodes.length > 1) return true;
    final latest = item.latest ?? '';
    if (latest.contains('集') || latest.contains('更新')) return true;
    return null;
  }

  /// 从标题里取「第 N 季」的季号；取不到按第 1 季。
  int _seasonNumber(String title) {
    final match = RegExp(r'第\s*(\d+)\s*季').firstMatch(title);
    return int.tryParse(match?.group(1) ?? '') ?? 1;
  }

  Future<TmdbDetail?> _manualTmdbDetail(
    String apiKey,
    int id,
    String? kindHint,
    MediaItem item,
  ) async {
    final preferred = kindHint == 'tv' || kindHint == 'movie'
        ? kindHint!
        : (_preferTv(item) == true ? 'tv' : 'movie');
    try {
      return await TmdbService.detail(apiKey, preferred, id);
    } on Object {
      try {
        return await TmdbService.detail(
          apiKey,
          preferred == 'tv' ? 'movie' : 'tv',
          id,
        );
      } on Object {
        return null;
      }
    }
  }

  /// 打开详情后按设置自动刮削 TMDB：可靠匹配才覆盖海报/简介/演员/分类，
  /// 不确定保留源信息；同时取分集剧照和预告片 key。失败静默，不打断详情。
  Future<void> _startDetailTmdb(MediaItem raw, {bool force = false}) async {
    final settings = _store.settings;
    final apiKey = settings.tmdbApiKey.trim();
    final manual = _store.manualTmdbFor(raw.title);
    final scrapeOn = _tmdbScrapeOn;
    final previewOn = _tmdbPreviewOn;
    final manualOn = manual != null;
    final enabled = apiKey.isNotEmpty && (scrapeOn || previewOn || manualOn);
    final preferTv = _preferTv(raw);
    // 用 preferTv 而非集数作签名：轻量卡补拉成完整详情后若类型判断没变，
    // 不应因此再刮削一次。
    final sig = '${raw.id}|${raw.title}|${raw.year}|$preferTv|'
        '$apiKey|$scrapeOn|$previewOn';
    if (!force && _detailTmdbSig == sig) return;

    if (!enabled) {
      _detailTmdbSig = sig;
      if (mounted &&
          _detail?.id == raw.id &&
          (_detailTmdb != null || _detailTmdbApplied)) {
        final base = _detailRaw ?? raw;
        setState(() {
          _detailTmdb = null;
          _detailTmdbId = null;
          _detailStills = const {};
          _detailTmdbApplied = false;
          _detail = _withManualTmdb(base);
        });
      }
      return;
    }
    _detailTmdbSig = sig;
    final token = ++_detailTmdbToken;
    final detailId = raw.id;
    try {
      TmdbDetail? detail;
      if (manual != null) {
        final id = int.tryParse(manual['id'] ?? '');
        if (id != null) {
          detail = await _manualTmdbDetail(apiKey, id, manual['kind'], raw);
        }
      } else {
        detail = await TmdbService.scrape(
          apiKey,
          title: raw.title,
          year: raw.year,
          preferTv: _preferTv(raw),
        );
      }
      if (detail == null) return;
      // 只开视频预览时不会展示剧照，不必为一季剧照多发一次请求。
      final applied = scrapeOn || manualOn;
      var stills = const <int, String>{};
      if (applied && detail.kind == 'tv') {
        final wanted = _seasonNumber(raw.title);
        final season = detail.seasons.contains(wanted)
            ? wanted
            : (detail.seasons.isNotEmpty ? detail.seasons.first : wanted);
        try {
          stills = await TmdbService.episodeStills(
            apiKey,
            detail.id,
            season: season,
          );
        } on Object {
          stills = const {};
        }
      }
      if (!mounted || _detail?.id != detailId || token != _detailTmdbToken) {
        return;
      }
      final base = _detailRaw;
      setState(() {
        _detailTmdb = detail;
        _detailTmdbId = detailId;
        _detailStills = stills;
        _detailTmdbApplied = applied;
        if (base != null) {
          _detail = applied
              ? base.withTmdbMeta(detail!.toMetaMap())
              : _withManualTmdb(base);
        }
      });
    } on Object {
      // 刮削失败保留源信息；预告/剧照的位置保持为空，不影响详情与播放。
    }
  }

  /// Pushes the detail page into the content column; the sidebar keeps its
  /// selection so the back arrow returns exactly where the user came from.
  void _openDetail(MediaItem item, {int? episodeIndex}) {
    // 凡是带 action 的卡片（配置面板、市场动作、任何自定义指令）都原样交还
    // 给源，壳子不枚举、不解释；进详情对它没有意义。
    if (_isSourceAction(item)) {
      unawaited(_forwardAction(item));
      return;
    }
    // 「配置」站点的卡片只让源打开配置网页，不进入详情页。
    if (_isCatConfigCard(item)) {
      unawaited(_openCatConfigCard(item));
      return;
    }
    // 导航源的条目（id = msearch:<站外id>）自身没有播放地址：进详情只会得到
    // 一个没有选集、点播放没反应的空页。原版对这类条目直接跳搜索页按片名搜，
    // 这里对齐同一行为，且对所有入口（首页/轮播/网格/收藏）统一生效。
    if (item.isSearchLink) {
      _openSearchFor(item.title);
      return;
    }
    // 目录/合集卡片（vod_tag=folder，如「名师」→「杨丽萍老师」）：加载时
    // 就已判定，点开直接列出子视频。detail 对这类 id 只回空壳，走详情必然
    // 没有选集。用卡片所属站点取二级目录，与 AinaPlayer 的逐级浏览一致。
    if (item.isDirectory) {
      _openGrid(item.title, item.id, const {}, siteKey: item.siteKey);
      return;
    }
    final raw = _store.detailOf(item);
    final resolved = _withManualTmdb(raw);
    setState(() {
      _detailRaw = raw;
      _detail = resolved;
      // 普通海报/搜索结果进来都不带集数。此时从历史取上次那一集，
      // 否则详情页「继续」永远停在「第01集」，要回首页继续观看轨道
      // 再点进来才对。显式传值（轨道卡片、历史行）仍然优先。
      _detailEpisode = episodeIndex ?? _store.startEpisodeFor(raw);
      // 补拉前先清掉上一部片残留的错误；是否需要 loading 由下面决定。
      _detailError = null;
      _detailLoading = AppStore.needsDetailLookup(resolved);
    });
    _header.push(resolved.title, _closeDetail, showSearch: false);
    _focusContentSoon();
    unawaited(_startDetailTmdb(raw));

    // A TVBox/jar card already carries the full detail payload: vodToItem
    // parses vod_play_url / vod_content / vod_actor straight off the home,
    // category and search rows. The original TV app renders its detail page
    // from that card too and only calls detailContent when playback starts.
    // Asking again here is a redundant source round-trip — on jar sources it
    // is the wait the viewer feels on first entry — so skip it when the card
    // already has play lines.
    //
    // Lightweight cards (收藏/历史) carry only id/title/poster, so they still
    // need one detail call to fill in the lines and synopsis.
    if (!AppStore.needsDetailLookup(resolved)) return;
    _store.detailReal(item).then((full) async {
      if (!mounted) return;
      if (_detail?.id != resolved.id) return; // user navigated away already
      // 兜底：带 vod_tag=folder 的卡片已在上方按目录直接分流，不会走到这里。
      // 这里只服务「源答了详情、但没有剧集」的空壳卡片——有些源同样把合集
      // 做成空壳却不写 vod_tag，试探同一 id 的 category 还能救回二级列表。
      // full == null 是请求失败，不再拿这个 id 去试探分类：那会多一次请求，
      // 还可能因 id 冲突误开无关分类，失败就交给下面如实报错。
      final emptyShell =
          full != null && full.playLines.isEmpty && full.episodes.isEmpty;
      if (emptyShell) {
        List<MediaItem> children = const [];
        try {
          // 复用网格的分类链路（含脚本宿主分支），并按卡片所属站点定位。
          // 本地导入的脚本源没有 http 地址，categoryReal 的 spider 分支拿不到
          // 它——只有 categoryPageReal 的 hasScriptHome 分支能取到 folder 的
          // 二级列表；homeSite 口径也可能与卡片不同，故显式传 siteKey。
          final page = await _store.categoryPageReal(
            resolved.id,
            siteKey: resolved.siteKey,
          );
          children = page.items;
        } on Object {
          children = const [];
        }
        if (children.isNotEmpty && mounted && _detail?.id == resolved.id) {
          _openLocalGrid(resolved.title, children);
          return;
        }
      }
      if (!mounted || _detail?.id != resolved.id) return;
      if (full == null) {
        // 同一部片仍在页面上才算这次补拉失败；切走后不写旧片的状态。
        // 没有可用剧集时如实报「暂时不可用」，不替用户改成按片名搜索。
        setState(() {
          _detailLoading = false;
          _detailError = '这个平台没有返回剧集列表，可能是暂时不可用。';
        });
        return;
      }
      final rawFull = full.withPosterFrom(resolved);
      if (!mounted) return;
      _detailRaw = rawFull;
      final loadedTmdb = _detailTmdbId == rawFull.id ? _detailTmdb : null;
      setState(() {
        _detail = loadedTmdb != null && _detailTmdbApplied
            ? rawFull.withTmdbMeta(loadedTmdb.toMetaMap())
            : _withManualTmdb(rawFull);
        _detailLoading = false;
        _detailError = null;
      });
      unawaited(_startDetailTmdb(rawFull));
    });
  }

  /// 详情页「重试 / 下拉刷新」：对当前详情原件重新补拉一次剧集。
  /// 返回的 Future 在刷新真正落定时完结，下拉刷新指示器据此等到数据
  /// 到齐再收回，而不是发完请求就收。
  Future<void> _retryDetail() async {
    final raw = _detailRaw;
    if (raw == null) return;
    setState(() {
      _detailLoading = true;
      _detailError = null;
    });
    _focusContentSoon();
    // 重试是「强制刷新」：绕过 15 分钟的详情缓存，直接问源站拿最新剧集。
    final full = await _store.detailReal(raw, force: true);
    if (!mounted) return;
    if (_detail?.id != raw.id) return;
    if (full == null) {
      // 与首次进入保持一致：补拉失败如实显示原因，不改跳搜索。
      setState(() {
        _detailLoading = false;
        _detailError = '这个平台没有返回剧集列表，可能是暂时不可用。';
      });
      return;
    }
    final rawFull = full.withPosterFrom(raw);
    final loadedTmdb = _detailTmdbId == rawFull.id ? _detailTmdb : null;
    setState(() {
      _detailRaw = rawFull;
      _detail = loadedTmdb != null && _detailTmdbApplied
          ? rawFull.withTmdbMeta(loadedTmdb.toMetaMap())
          : _withManualTmdb(rawFull);
      _detailLoading = false;
      _detailError = null;
    });
    unawaited(_startDetailTmdb(rawFull, force: true));
  }

  /// 手动刮削保存/清除后，用原件重建详情的 TMDB 叠加，立即反映结果。
  Future<void> _refreshAfterScrape() async {
    final raw = _detailRaw;
    if (raw == null) return;
    _detailTmdb = null;
    _detailTmdbId = null;
    _detailStills = const {};
    _detailTmdbApplied = false;
    _detailTmdbSig = null;
    setState(() => _detail = _withManualTmdb(raw));
    await _startDetailTmdb(raw, force: true);
  }

  void _closeDetail() {
    if (!mounted) return;
    final grid = _grid;
    _detailTmdbToken++;
    setState(() {
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
    });
    if (grid != null) {
      // Came from a grid: back lands on that category, not on 首页.
      _header.push(grid.title, _closeGrid, showSearch: false);
      _focusContentSoon();
      return;
    }
    _header.reset(_titles[_page]!, showSearch: shellPageShowsSearch(_page));
    _focusContentSoon();
  }

  /// Opens one category as a paged grid, replacing the page in the content
  /// column (the sidebar keeps its 首页 selection).
  void _openGrid(
    String title,
    String typeId,
    Map<String, String> filters, {
    String? siteKey,
  }) {
    setState(() {
      _detailTmdbToken++;
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
      _gridSerial++;
      _grid = (
        title: title,
        typeId: typeId,
        filters: filters,
        items: null,
        siteKey: siteKey,
      );
    });
    _header.push(title, _closeGrid, showSearch: false);
    _focusContentSoon();
  }

  /// 「查看全部」for an IPTV group: the channels are already in the home feed,
  /// so the grid shows all of them without a category request.
  void _openLocalGrid(String title, List<MediaItem> items) {
    setState(() {
      _detailTmdbToken++;
      _detail = null;
      _detailRaw = null;
      _detailEpisode = null;
      _detailLoading = false;
      _detailError = null;
      _detailTmdb = null;
      _detailTmdbId = null;
      _detailStills = const {};
      _detailTmdbApplied = false;
      _detailTmdbSig = null;
      _gridSerial++;
      _grid = (
        title: title,
        typeId: '',
        filters: const {},
        items: List.unmodifiable(items),
        siteKey: null,
      );
    });
    _header.push(title, _closeGrid, showSearch: false);
    _focusContentSoon();
  }

  /// The ⊞ button toggles 1.1.9's inline browse row. Closing it returns to the
  /// home feed; a pick is reported back by [HomeBrowseBar] and shown inline.
  void _openBrowse() {
    setState(() {
      _homeBrowseOpen = !_homeBrowseOpen;
      if (!_homeBrowseOpen) _homeBrowseChoice = null;
    });
  }

  void _onHomeBrowsePick(BrowseChoice choice) {
    if (!mounted) return;
    setState(() => _homeBrowseChoice = choice);
  }

  void _closeGrid() {
    if (!mounted) return;
    setState(() => _grid = null);
    _header.reset(_titles[_page]!, showSearch: shellPageShowsSearch(_page));
    _focusContentSoon();
  }

  /// 网页端收藏列表：按原版网页端期望的 items/folders 结构输出，
  /// 观看进度取自本地历史（用于卡片上的进度条与「看到第几集」）。
  Map<String, dynamic> _lanFavoritesPayload() => {
        'folders': [
          for (final folder in _store.favoriteFolders)
            {'id': folder.id, 'name': folder.name},
        ],
        'items': [
          for (final fav in _store.favorites) _lanFavoriteItem(fav),
        ],
      };

  Map<String, dynamic> _lanFavoriteItem(FavoriteEntry fav) {
    final history = _historyForFavorite(fav);
    return {
      'key': fav.key,
      'title': fav.title,
      'poster': fav.poster,
      'folderId': fav.folderId,
      'latest': fav.latest,
      'watched': _watchedLabel(history),
      'progress': history?.progress ?? 0,
    };
  }

  FavoriteEntry? _favoriteByKey(String key) {
    for (final fav in _store.favorites) {
      if (fav.key == key) return fav;
    }
    return null;
  }

  HistoryEntry? _historyByKey(String key) {
    for (final entry in _store.history) {
      if (entry.key == key) return entry;
    }
    return null;
  }

  HistoryEntry? _historyForFavorite(FavoriteEntry fav) {
    HistoryEntry? fallback;
    for (final entry in _store.history) {
      if (entry.key == fav.key) return entry;
      if (fallback == null &&
          fav.vodId != null &&
          entry.vodId == fav.vodId &&
          (entry.siteKey ?? '') == (fav.siteKey ?? '')) {
        fallback = entry;
      }
    }
    return fallback;
  }

  String _watchedLabel(HistoryEntry? history) {
    if (history == null || history.positionMs <= 0) return '';
    if (history.durationMs > 0 &&
        history.positionMs >= history.durationMs - 3000) {
      return '已看完';
    }
    final episode = history.episode.isNotEmpty ? history.episode : '';
    if (episode.isEmpty) {
      final minutes = (history.positionMs / 60000).round();
      return minutes > 0 ? '看到 $minutes 分钟' : '看了开头';
    }
    return '看到 $episode';
  }

  MediaItem? _lanWebItemForKey(String key) {
    final fav = _favoriteByKey(key);
    if (fav != null) return fav.toMediaItem();
    return _historyByKey(key)?.toMediaItem();
  }

  /// 网页端详情：返回原版网页端期望的标题/简介/线路/选集与续播位置。
  Future<Map<String, dynamic>?> _lanWebDetail(String key) async {
    final fav = _favoriteByKey(key);
    final history = fav != null ? _historyForFavorite(fav) : _historyByKey(key);
    final base = fav?.toMediaItem() ?? history?.toMediaItem();
    if (base == null) return null;
    final full = await _store.detailReal(base);
    if (full == null) return null;
    // 续播位置只对得上历史记录所在的那条线路时才有效；对不上就不续播，
    // 避免拿 A 线路的集数去续播 B 线路。
    var resumeLine = 0;
    var resumeIndex = 0;
    var resumeMs = 0;
    if (history != null) {
      final flag = history.flag;
      var lineIndex = 0;
      if (flag != null && flag.isNotEmpty) {
        lineIndex = full.playLines.indexWhere((line) => line.name == flag);
      }
      if (lineIndex >= 0) {
        resumeLine = lineIndex;
        resumeIndex = history.episodeIndex;
        resumeMs = history.positionMs;
      }
    }
    final fullImage = full.image;
    final poster = (fullImage != null && fullImage.isNotEmpty)
        ? fullImage
        : (fav?.poster ?? history?.poster ?? '');
    return {
      'title': full.title.isEmpty
          ? (fav?.title ?? history?.title ?? '')
          : full.title,
      'poster': poster,
      'overview': full.overview ?? '',
      'lines': [
        for (final line in full.playLines)
          {
            'name': line.name,
            'episodes': [
              for (final ep in line.episodes)
                ep.label.isEmpty ? '正片' : ep.label,
            ],
          },
      ],
      'resumeLine': resumeLine,
      'resumeIndex': resumeIndex,
      'resumeMs': resumeMs,
    };
  }

  /// 网页端播放：按线路与集数解析上游播放地址（含源站要求的请求头），
  /// 由局域网服务的媒体代理转发给浏览器。
  Future<TvWebMedia?> _lanWebPlay(String key, int line, int index) async {
    final base = _lanWebItemForKey(key);
    if (base == null) return null;
    final full = await _store.detailReal(base);
    if (full == null) return null;
    final lines = full.playLines;
    if (line < 0 || line >= lines.length) return null;
    final episodes = lines[line].episodes;
    if (index < 0 || index >= episodes.length) return null;
    final raw = episodes[index].url;
    PlayTarget? target;
    final catSource = _store.currentSource;
    final isCatSource =
        catSource != null && _store.spiderAddressOf(catSource) != null;
    // 猫源直链同样先经 playTargetReal 走一次 `/play`（取源附加请求头）；
    // 站点不兼容时它会回退到 raw 这条直链并按站点记住。
    if (_store.resolvesPlayUrl ||
        PlayTarget.isLiveId(raw) ||
        (isCatSource && raw.isNotEmpty)) {
      target = await _store.playTargetReal(
        full,
        flag: lines[line].name,
        nid: index,
        directUrl: raw,
      );
    } else if (raw.isNotEmpty) {
      target = PlayTarget(url: raw);
    }
    if (target == null || target.url.isEmpty) return null;
    return TvWebMedia(url: target.url, headers: target.headers);
  }

  /// 网页端进度回写：保留收藏 key 对应的历史行，浏览器每 5 秒上报一次。
  Future<void> _lanWebProgress(
    String key,
    int line,
    int index,
    int positionMs,
    int durationMs,
  ) async {
    final fav = _favoriteByKey(key);
    final existing = fav != null ? _historyForFavorite(fav) : _historyByKey(key);
    final base = fav?.toMediaItem() ?? existing?.toMediaItem();
    if (base == null) return;
    MediaItem? full;
    try {
      full = await _store.detailReal(base);
    } on Object {
      full = null;
    }
    final lines = full?.playLines ?? const <PlayLine>[];
    final lineValid = line >= 0 && line < lines.length;
    final lineName = lineValid ? lines[line].name : (existing?.flag ?? '');
    final episodes = lineValid ? lines[line].episodes : const <PlayEpisode>[];
    String episodeLabel;
    if (index >= 0 && index < episodes.length && episodes[index].label.isNotEmpty) {
      episodeLabel = episodes[index].label;
    } else if (full != null && index >= 0 && index < full.episodes.length) {
      episodeLabel = full.episodes[index];
    } else {
      episodeLabel = existing?.episode ?? '第${index + 1}集';
    }
    final entry = HistoryEntry(
      key: key,
      sourceId: fav?.sourceId ?? existing?.sourceId ?? key.split('|').first,
      title: full?.title ?? fav?.title ?? existing?.title ?? '',
      poster: (full?.image != null && full!.image!.isNotEmpty)
          ? full.image!
          : (fav?.poster ?? existing?.poster ?? ''),
      episode: episodeLabel,
      episodeIndex: index,
      positionMs: positionMs,
      durationMs: durationMs,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      siteKey: fav?.siteKey ?? existing?.siteKey,
      vodId: fav?.vodId ?? existing?.vodId,
      flag: lineName.isEmpty ? null : lineName,
      sourceName: existing?.sourceName ?? full?.sourceName,
      sourceUrl: existing?.sourceUrl,
      sourceType: existing?.sourceType,
      isFavorite: fav != null || (existing?.isFavorite ?? false),
      isFollowing: existing?.isFollowing ?? false,
    );
    await _store.putHistory(entry);
  }

  /// Plays a card that was not opened through the detail page -- the hero's
  /// 播放 button, the continue-watching rail, a history row's play button.
  ///
  /// A rail card only carries what the rail showed, so the full record is
  /// resolved first: 播放 needs the episode list and play lines. [episodeIndex]
  /// is the caller's explicit choice (a history row knows its episode); without
  /// it the work resumes the episode it was last watched on -- pressing 播放 on
  /// a series used to always start 第1集, even with 第39集 in the history.
  void _playItem(MediaItem item, {int? episodeIndex}) {
    // 带 action 的卡片一律交还源执行，不开播放器。
    if (_isSourceAction(item)) {
      unawaited(_forwardAction(item));
      return;
    }
    // 「配置」卡片的「播放」与点击一致：只触发源打开网页，不打开播放器。
    if (_isCatConfigCard(item)) {
      unawaited(_openCatConfigCard(item));
      return;
    }
    // 轮播/网格/继续观看的「播放」按钮与卡片点击一样：导航源（msearch:）条目
    // 本身没有播放地址，原版是跳搜索页按片名搜，而不是开一个空播放器。
    if (item.isSearchLink) {
      _openSearchFor(item.title);
      return;
    }
    // 目录卡片不走播放：与卡片点击一致，直接列出子视频（例如轮播或历史入口
    // 拿到 vod_tag=folder 的条目）。
    if (item.isDirectory) {
      _openGrid(item.title, item.id, const {}, siteKey: item.siteKey);
      return;
    }
    // As with _openDetail, a TVBox/jar card already carries its play lines;
    // re-asking the source here just delays 播放 by one detailContent round-trip.
    // Lightweight cards (history/favourite) have no lines and still need the
    // lookup before they can pick an episode.
    if (!AppStore.needsDetailLookup(item)) {
      final index = episodeIndex ?? _store.startEpisodeFor(item);
      final at = item.episodes.isEmpty && index == 0 ? null : index;
      _openPlayer(item, at, _store.playLineFor(item));
      return;
    }
    _store.detailReal(item).then((full) {
      if (!mounted) return;
      final record = full ?? item;
      final index = episodeIndex ?? _store.startEpisodeFor(record);
      // A film has no episode list: null is "the whole thing", not 第0集.
      final at = record.episodes.isEmpty && index == 0 ? null : index;
      _openPlayer(record, at, _store.playLineFor(record));
    });
  }

  /// True when the viewer has moved to a different title while a URL was being
  /// resolved, so opening the player now would pop it over someone else's page.
  ///
  /// Only a real navigation counts: playback started from the home screen has
  /// no detail page open at all, and the old check read that as "navigated
  /// away" and dropped the request -- 播放 from the hero did nothing on any
  /// source that resolves its URLs through `playerContent`.
  bool _navigatedAway(MediaItem item) {
    final detail = _detail;
    return detail != null && detail.id != item.id;
  }

  /// Resolves a playable URL for [item]'s chosen episode (on [lineIndex]) and
  /// opens the player, resuming from the saved position when there is one.
  ///
  /// Prefers the URLs the detail payload already carries ([MediaItem.playLines],
  /// the chosen line); falls back to the source's `play` action when they are
  /// absent (e.g. a row whose detail has not been fetched yet). Keeps
  /// the resolution async so the spider round-trip never blocks the tap.
  void _openPlayer(
    MediaItem item,
    int? episodeIndex,
    int lineIndex, {
    ResumePoint? carry,
    bool openEpisodePanel = false,
  }) {
    final previous = _player;
    if (previous != null &&
        previous.item.id == item.id &&
        previous.episodeIndex != episodeIndex) {
      // 换集是新一轮：上一集自动试过的线路不该挡住这一集。
      _autoLineAttempts.remove(_lineAttemptKey(item, episodeIndex));
    }

    // A mount row can be a folder: a WebDAV share lists directories, and its
    // episode URLs only exist after the detail call. Resolving that first means
    // 播放 starts the first episode instead of handing the player a directory
    // URL that cannot be opened.
    if (item.playLines.isEmpty && _store.hasMount) {
      _store.detailReal(item).then((full) {
        if (!mounted) return;
        if (full == null || full.playLines.isEmpty) return;
        _openPlayer(
          full,
          episodeIndex ?? 0,
          0,
          carry: carry,
          openEpisodePanel: openEpisodePanel,
        );
      });
      return;
    }

    final lines = item.playLines;
    final line = (lineIndex >= 0 && lineIndex < lines.length)
        ? lines[lineIndex]
        : (lines.isNotEmpty ? lines.first : null);
    final eps = line?.episodes ?? const <PlayEpisode>[];

    String? url;
    if (eps.isNotEmpty) {
      final i = (episodeIndex ?? 0).clamp(0, eps.length - 1);
      // This branch hands the address straight to the player without a
      // PlayTarget, so the IDNA fix has to happen here too.
      url = PlayTarget.normalizePlayUrl(eps[i].url);
    }
    // 直播频道的 id 就是 `<平台>_rid:<房间号>`，detail 会把它写进 play_url。
    // 它既不是地址，也没有可续播的时间轴，播放页要按直播显示。
    final live =
        item.live == true ||
        PlayTarget.isLiveId(item.id) ||
        (url != null && PlayTarget.isLiveId(url));

    // 猫源「全盘搜」的 detail 给的是网盘凭证串（不含 ://）：必须把它作为
    // vodId 交给猫源 /play，用配置网页已扫码登录的 Cookie 换直链与请求头。
    // 直接塞给 mpv 会被当成本地路径，Windows 上因含 * 报 Invalid argument。
    // 只在当前源确实是猫源时才这样判：其它源的无协议串可能是本地路径等，
    // 不能被误送进猫源 /play。
    final catSource = _store.currentSource;
    final isCatSource =
        catSource != null && _store.spiderAddressOf(catSource) != null;
    final playId = (isCatSource &&
            url != null &&
            url.isNotEmpty &&
            !url.contains('://') &&
            !live)
        ? url
        : null;

    // 猫源直链（m3u8/mp4）：也先经 playTargetReal 走一次 `/play`，拿源附加
    // 的请求头与转换后的地址；站点不兼容时 store 回退这条直链并按站点记住。
    final catDirect = isCatSource &&
        url != null &&
        url.isNotEmpty &&
        url.contains('://') &&
        !live;

    // A TVBox source's play_url entries are inputs to its playerContent, not
    // final addresses. A live row goes further: its "URL" is a channel id such
    // as `huya_rid:52647`, which the source's play action turns into a stream.
    // Handing that id straight to the player only produces a "file not found".
    if (_store.resolvesPlayUrl ||
        (url != null && PlayTarget.isLiveId(url)) ||
        playId != null ||
        catDirect) {
      final session = _store.catPanelSession;
      final retryToken = session.setPlaybackRetry(
        () => _openPlayer(
          item,
          episodeIndex,
          lineIndex,
          carry: carry,
          openEpisodePanel: openEpisodePanel,
        ),
      );
      int? playStatus;
      Map<String, dynamic>? playBody;
      _store.playTargetReal(
        item,
        flag: line?.name,
        nid: episodeIndex,
        playId: playId,
        directUrl: catDirect ? url : null,
        onPlayStatus: (status, body) {
          playStatus = status;
          playBody = body;
        },
      ).then((
        target,
      ) {
        if (!mounted) {
          session.clearPlaybackRetry(retryToken);
          return;
        }
        if (_navigatedAway(item)) {
          session.clearPlaybackRetry(retryToken);
          return;
        }
        // Some TVBox sources answer parse=0 with an empty url when their own
        // parse API fails. That used to be a silent no-op on tap -- the button
        // looked broken. Treat it like any other dead line instead.
        if (target == null || target.url.isEmpty) {
          if (playStatus == 401 ||
              playBody?['code'] == 'PANEL_LOGIN_REQUIRED') {
            // 保留这次重试回调，用户登录后点「已登录，重试播放」重跑本集。
            unawaited(_showCatNetdiskLogin(null));
            return;
          }
          session.clearPlaybackRetry(retryToken);
          _nextPlayLine(
            item,
            episodeIndex,
            lineIndex,
            carry,
            openEpisodePanel: openEpisodePanel,
          );
          return;
        }
        session.clearPlaybackRetry(retryToken);
        _showPlayer(
          item,
          episodeIndex,
          lineIndex,
          target.url,
          extraHeaders: target.headers,
          carry: carry,
          live: live,
          openEpisodePanel: openEpisodePanel,
        );
      });
      return;
    }

    if (url != null && url.isNotEmpty) {
      _showPlayer(
        item,
        episodeIndex,
        lineIndex,
        url,
        carry: carry,
        live: live,
        openEpisodePanel: openEpisodePanel,
      );
      return;
    }

    // Fallback: ask the current source's play action when detail carried no
    // playable URL (some bundles answer {parse:1} here).
    _store.playReal(item, flag: line?.name, nid: episodeIndex).then((resolved) {
      if (!mounted || resolved == null || resolved.isEmpty) return;
      if (_navigatedAway(item)) return;
      _showPlayer(
        item,
        episodeIndex,
        lineIndex,
        resolved,
        carry: carry,
        live: live,
        openEpisodePanel: openEpisodePanel,
      );
    });
  }

  /// 猫源网盘登录失效时给统一的可操作弹窗：打开配置网页扫码、已登录重试播放。
  /// 桌面/电视端与手机端共用这一条，不再让手机只报「猫源返回 401」。
  Future<void> _showCatNetdiskLogin(String? message) async {
    if (!mounted) return;
    final ctx = context;
    final store = _store;
    final session = store.catPanelSession;
    await showCatNetdiskLoginDialog(
      context: ctx,
      message: message,
      onOpenPanel: () async {
        if (!mounted || !ctx.mounted) return;
        await openCatPanel(
          ctx,
          store: store,
          preferInApp: lcbIsMobilePlatform,
          inAppOpener: (context, uri) => openCatPanelInApp(
            context,
            uri,
            session: session,
          ),
        );
      },
      onRetry: session.invokePlaybackRetry,
    );
  }

  /// A line that never produced a URL is a dead line. Try the next one the
  /// same way playback failures are handled, so a single bad parse API does
  /// not make the play button look inert. Only report when all lines failed.
  void _nextPlayLine(
    MediaItem item,
    int? episode,
    int lineIndex,
    ResumePoint? carry, {
    bool openEpisodePanel = false,
  }) {
    final attempts = _autoLineAttempts.putIfAbsent(
      _lineAttemptKey(item, episode),
      () => LineAutoSwitch(),
    );
    final next = attempts.nextAfterFailure(lineIndex, item.playLines.length);
    if (next == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('这条片源暂时拿不到播放地址，换一条线路试试'),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }
    _openPlayer(
      item,
      episode,
      next,
      carry: carry,
      openEpisodePanel: openEpisodePanel,
    );
  }

  void _showPlayer(
    MediaItem item,
    int? episodeIndex,
    int lineIndex,
    String url, {
    Map<String, String> extraHeaders = const {},
    ResumePoint? carry,
    required bool live,
    bool openEpisodePanel = false,
  }) {
    // Resume from the saved position, but only when the requested episode is
    // the one the history row recorded (a fresh episode starts from zero). The
    // row's total rides along: the player rejects the position if the stream it
    // actually got lasts something else entirely.
    //
    // [carry] wins over that: it is where the viewer was a moment ago, when the
    // page is being reopened on another line, and it already carries its own
    // total so the same check still applies.
    // 直播没有可续播的时间轴：源重解析后频道地址也会变，记住旧位置只会把
    // 下次点进来的画面拖到一个早已过去的时间点。
    final playLines = item.playLines;
    final selectedLine = (lineIndex >= 0 && lineIndex < playLines.length)
        ? playLines[lineIndex]
        : null;
    // 选集列表以当前线路的剧集表为准：切线路后抽屉里直接是新线路的集名；
    // 线路没带剧集（少数源只给出一份规范列表）时退回 item.episodes。
    final episodes = selectedLine != null && selectedLine.episodes.isNotEmpty
        ? List<String>.unmodifiable(
            selectedLine.episodes.map((e) => e.label),
          )
        : item.episodes;
    final safeEpisode = episodeIndex == null
        ? null
        : (episodes.isEmpty
              ? episodeIndex
              : episodeIndex.clamp(0, episodes.length - 1));
    final resume = live
        ? null
        : carry ??
            (safeEpisode == null
                ? null
                : _store.resumePointFor(item, episodeIndex: safeEpisode));
    final lines = playLines.map((l) => l.name).toList(growable: false);
    final lineName = (lineIndex >= 0 && lineIndex < lines.length)
        ? lines[lineIndex]
        : '';
    if (lineName.isNotEmpty) _store.savePlayLine(item, lineName);
    // 「上次异常退出已降级」只在这次启动、这条视频第一次开播时提示一次。
    // 在开播（而非 build）里消费，避免重建反复弹；切线路/换集不重复提示。
    final noticeKey = '${item.id}|ep${safeEpisode ?? 0}';
    final codecNotice = _store.consumeCodecNotice(noticeKey);
    // 换集/切线路是新的播放会话，预载计时与状态全部重置。
    _resetPreload();
    // 上一集预载好的文件直接拿来播；url 仍是源地址，投屏和历史不受影响。
    final cached = _preloader.cachedPathFor(url);
    setState(() {
      _player = _PlayerSession(
        item: item,
        title: item.title,
        url: url,
        preloadFile: cached,
        headers: {..._store.playbackHeaders, ...extraHeaders},
        subtitle: StoreScope.of(
          context,
        ).siteNameOfKey(item.siteKey, fallback: item.sourceName ?? ''),
        episodes: episodes,
        episodeIndex: safeEpisode,
        lineIndex: lineIndex,
        lines: lines,
        trackKey: '${item.id}|$lineName',
        subtitleKey: '${item.id}|ep${safeEpisode ?? 0}',
        codecNotice: codecNotice,
        resume: resume,
        live: live,
        openEpisodePanel: openEpisodePanel,
      );
    });
  }

  /// mpv 报出这一集的真实时长后，安排「临近结尾」再检测并缓存下一集。
  ///
  /// 1.1.9「（剩余）N 分钟时，检测并缓存下一集」：不是一开局就下载。用
  /// [Timer] 延迟到剩余时长进入触发窗口，避免占用开播时的带宽，也避免每帧
  /// 进度回调。只对直链视频生效：猫源/TVBox 的 `play` 返回输入地址，m3u8 是
  /// 清单文件，都不是能缓存的视频本身。
  void _onDurationChanged(Duration duration) {
    final session = _player;
    if (session == null || duration <= Duration.zero) return;
    if (playerSessionIsLive(
      session.live,
      id: session.item.id,
      url: session.url,
    )) {
      return;
    }
    final settings = _store.settings;
    if (!settings.shortDramaPreload || _store.resolvesPlayUrl) return;
    final index = session.episodeIndex;
    if (index == null) return;
    final lines = session.item.playLines;
    if (session.lineIndex < 0 || session.lineIndex >= lines.length) return;
    final eps = lines[session.lineIndex].episodes;
    if (index + 1 >= eps.length) return;
    final next = eps[index + 1].url;
    final aheadMinutes = settings.preloadMaxMinutes;
    // 用协调器判断这一集是否够短、下一集是不是短剧、是否已有缓存。
    if (!_preloadCoord.shouldTrigger(
      enabled: settings.shortDramaPreload,
      nextIsDirectVideo: ShortDramaPreloader.isDirectVideo(next),
      alreadyCached: _preloader.cachedPathFor(next) != null,
      currentDuration: duration,
      aheadMinutes: aheadMinutes,
    )) {
      return;
    }
    // 提前量 = 本集时长 - 触发窗口；短剧可能整集都短于窗口，那就立刻检查。
    final delay = duration - Duration(minutes: aheadMinutes);
    _preloadTimer?.cancel();
    _preloadTimer = Timer(
      delay > Duration.zero ? delay : Duration.zero,
      () => _runPreload(session, next, duration, aheadMinutes),
    );
  }

  /// 真正执行一次预载，处理结果（成功/不是短剧/超上限/失败重试）。
  Future<void> _runPreload(
    _PlayerSession session,
    String next,
    Duration currentDuration,
    int aheadMinutes,
  ) async {
    if (!mounted || !identical(_player, session)) return;
    if (!_preloadCoord.markStarted()) return;
    preloadNotice.value = _preloadCoord.notice;
    final outcome = await _preloader.preloadDetailed(
      next,
      headers: session.headers,
      currentDuration: currentDuration,
      maxDuration: Duration(minutes: aheadMinutes),
    );
    if (!mounted || !identical(_player, session)) return;
    final retry = _preloadCoord.markOutcome(outcome);
    preloadNotice.value = _preloadCoord.notice;
    if (retry) {
      // 「稍后自动重试」：退避一点再试，失败次数由协调器计数封顶。
      _preloadTimer?.cancel();
      _preloadTimer = Timer(
        Duration(seconds: 5 * _preloadCoord.attempts),
        () => _runPreload(session, next, currentDuration, aheadMinutes),
      );
    }
  }

  /// 换集/关闭/切线路时取消挂起的预载，避免给上一集下载下一集。
  void _resetPreload() {
    _preloadTimer?.cancel();
    _preloadTimer = null;
    _preloadCoord.reset();
    preloadNotice.value = '';
  }

  /// The tail the viewer configured was reached. A series moves on to the next
  /// episode; a film (or the last episode) is simply finished — the player has
  /// already recorded it as watched, so closing does not offer a resume point a
  /// minute before the credits.
  void _onOutro(_PlayerSession session) {
    final index = session.episodeIndex;
    if (index == null) {
      _closePlayer();
      return;
    }
    if (index + 1 >= session.episodes.length) {
      _closePlayer();
      return;
    }
    _openPlayer(session.item, index + 1, session.lineIndex);
  }

  /// 这一集自然播完了（没配片尾时间点，或用户看到了片尾之后）。只有「还有
  /// 下一集」的剧集才继续：电影、单集、最后一集就停在最后一帧——自动关掉
  /// 播放页等于替用户做了个他没要求的决定。
  void _onFinished(_PlayerSession session) {
    if (!_store.settings.autoNextEpisode) return;
    final index = session.episodeIndex;
    if (index == null || index + 1 >= session.episodes.length) return;
    _openPlayer(session.item, index + 1, session.lineIndex);
  }

  void _closePlayer() {
    if (!mounted) return;
    final session = _player;
    if (session != null) {
      _autoLineAttempts.remove(
        _lineAttemptKey(session.item, session.episodeIndex),
      );
    }
    // 1.1.9「下一集预载未完成」：退出时若还在下载/重试，如实提示一次。
    final unfinished = _preloadCoord.noticeOnClose();
    _resetPreload();
    if (unfinished.isNotEmpty) {
      // ignore: unawaited_futures
      _showShellNotice(unfinished);
    }
    setState(() => _player = null);
    _focusContentSoon();
  }

  /// 退出播放后的提示走外层 Scaffold 的临时消息，不依赖已关闭的播放页。
  Future<void> _showShellNotice(String text) async {
    preloadNotice.value = text;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (preloadNotice.value == text) preloadNotice.value = '';
  }

  /// The viewer picked another line in the player's track panel. The URL has
  /// to be resolved again through the source, so this is a reopen — with the
  /// position carried over, so it feels like a switch and not a restart.
  void _switchLine(
    _PlayerSession session,
    int index,
    ResumePoint carry, {
    bool fromAuto = false,
  }) {
    // 用户自己点线路 = 新的一轮尝试，自动切换则沿用同一张表防循环。
    if (!fromAuto) {
      _autoLineAttempts.remove(
        _lineAttemptKey(session.item, session.episodeIndex),
      );
    }
    _openPlayer(
      session.item,
      session.episodeIndex,
      index,
      carry: carry,
      // 手动切线路：新页保持选集抽屉打开并展开线路区，用户能直接看到
      // 新线路下的剧集；失败自动换线不抢用户的界面状态。
      openEpisodePanel: !fromAuto,
    );
  }

  /// 播放页报「这一集打不开」。挑下一条没自动试过的线路；全试过了就不动，
  /// 让失败态留在屏幕上，而不是两条坏线路来回跳。
  void _autoSwitchLine(_PlayerSession session, ResumePoint carry) {
    if (session.lines.length < 2) return;
    final key = _lineAttemptKey(session.item, session.episodeIndex);
    final attempts = _autoLineAttempts.putIfAbsent(key, () => LineAutoSwitch());
    attempts.markTried(session.lineIndex);
    final next = attempts.next(session.lineIndex, session.lines.length);
    if (next == null || next == session.lineIndex) return;
    _switchLine(session, next, carry, fromAuto: true);
  }

  /// Persists the final playback position when the player tears down. Only a
  /// position with a known duration is worth recording; a zero-length session
  /// (opened and closed instantly) is dropped rather than polluting history.
  void _recordProgress(
    _PlayerSession session, {
    required Duration position,
    required Duration duration,
  }) {
    if (duration <= Duration.zero) return;

    // The session's own record, not the open detail page: playing from the
    // home screen has no detail page, and that path used to record nothing.
    final detail = session.item;
    final lines = detail.playLines;
    String lineName = '';
    if (session.lineIndex >= 0 && session.lineIndex < lines.length) {
      lineName = lines[session.lineIndex].name;
    }

    _store.recordPlayback(
      detail,
      episodeIndex: session.episodeIndex,
      positionMs: position.inMilliseconds,
      durationMs: duration.inMilliseconds,
      lineName: lineName,
    );

    // 播放页 dispose 时才写历史，返回时详情页还挂在 shell 里。它的
    // 「继续」读的是打开那刻的快照，不跟着 store 变，所以播完第18集
    // 直接返回仍显示「第01集」，要先回首页再进才刷新。这里在写入后
    // 同步成刚播的集数，只对同一部作品生效，避免串到别的详情。
    final next = resumeEpisodeAfterPlayback(
      openDetail: _detail,
      played: detail,
      current: _detailEpisode,
      playedEpisode: session.episodeIndex,
    );
    // 播放页在 dispose 里回报最终进度，而 dispose 可能发生在
    // BuildOwner.finalizeTree 的锁树阶段（例如点关闭后这一帧移除播放器）。
    // 此时直接 setState 会抛「setState() called when widget tree was locked」。
    // 历史写入同步完成；只把详情页「继续」集数的 UI 同步推到下一帧。
    if (!mounted || next == _detailEpisode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || next == _detailEpisode) return;
      setState(() => _detailEpisode = next);
    });
  }

  Widget _body() {
    final detail = _detail;
    if (detail != null) {
      final tmdb = _detailTmdbId == detail.id ? _detailTmdb : null;
      final tmdbOn = tmdb != null;
      return DetailPage(
        key: ValueKey('detail-${detail.id}'),
        item: detail,
        episodeIndex: _detailEpisode,
        initialLine: _store.playLineFor(detail),
        detailLoading: _detailLoading,
        detailError: _detailError,
        onRetryDetail: _retryDetail,
        onPlay: (i, line) => _openPlayer(detail, i, line),
        tmdbBackdrop: tmdbOn && _detailTmdbApplied ? tmdb.backdrop : null,
        tmdbStills: tmdbOn && _detailTmdbApplied
            ? _detailStills
            : const {},
        tmdbTrailerKey: tmdb?.trailerKey,
        videoPreview: _tmdbPreviewOn,
        stillCardsDefault: _store.settings.extra['tmdbEpisodeStills'] == true,
      );
    }
    final grid = _grid;
    if (grid != null) {
      return GridPage(
        key: ValueKey('grid-$_gridSerial-${grid.typeId}'),
        title: grid.title,
        typeId: grid.typeId,
        filters: grid.filters,
        items: grid.items,
        siteKey: grid.siteKey,
      );
    }
    switch (_page) {
      case LcbPage.home:
        final custom = WidgetCenter.homePage(StoreScope.of(context));
        final choice = _homeBrowseChoice;
        // The custom component page owns its own body; leave it alone. The
        // stock home gets the filter row below its banner and the inline grid
        // in place of the rails, matching 1.1.9's layout.
        if (custom != null) return CustomHomePage(pageId: custom.id);
        final gutter = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
        // 直播源没有站点分类/筛选（browseHome 只认 CMS/脚本/猫源），给它留
        // 分类栏只会报「没有答上来」。源切换后这里会重建，残留的展开态/选择
        // 也一并忽略，直播频道直接从首页分组 rail 浏览。
        final canBrowse = !_store.hasLiveHome;
        return HomePage(
          onSearchTitle: _openSearchFor,
          browseBar: canBrowse && _homeBrowseOpen
              ? HomeBrowseBar(selection: choice, onPick: _onHomeBrowsePick)
              : null,
          inlineContent: !canBrowse || choice == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1.1.9 keeps the picked category as a bold heading between
                    // the filter row and the grid even when it answers nothing.
                    Padding(
                      padding: EdgeInsets.fromLTRB(gutter, 14, gutter, 8),
                      child: Text(
                        choice.title,
                        key: const ValueKey('home-browse-heading'),
                        style: TextStyle(
                          fontSize: LcbType.section,
                          fontWeight: FontWeight.w700,
                          color: LcbColors.text,
                        ),
                      ),
                    ),
                    GridPage(
                      key: ValueKey(
                        'inline-browse-${choice.typeId}-${choice.filters.hashCode}',
                      ),
                      title: choice.title,
                      typeId: choice.typeId,
                      filters: choice.filters,
                      inline: true,
                    ),
                  ],
                ),
        );
      case LcbPage.resources:
        return ResourcesPage(state: _resources);
      case LcbPage.favorites:
      case LcbPage.history:
      case LcbPage.mine:
        return const MinePage();
      case LcbPage.settings:
        return SettingsPage(
          key: ValueKey('settings-$_settingsPageId'),
          initialSub: _settingsInitialSub,
        );
    }
  }

  /// 系统返回键（Android BACK / TV 遥控器返回）要关闭最上层的应用内覆盖，
  /// 而不是直接结束 Activity。这些覆盖都是页面内状态切换、不是 Navigator 路由，
  /// 没有 PopScope 时返回键会直接退出 app。优先级按视觉层级：播放 > 详情 >
  /// 分类网格 > 搜索。设置子页由 SettingsPage 自己的 PopScope 处理（二者互斥）。
  bool get _hasShellOverlay =>
      _player != null || _detail != null || _grid != null || _search.isOpen;

  void _handleSystemBack() {
    if (_player != null) {
      _closePlayer();
    } else if (_detail != null) {
      _closeDetail();
    } else if (_grid != null) {
      _closeGrid();
    } else if (_search.isOpen) {
      _closeSearch();
    }
  }

  /// PageUp/PageDown 只滚内容区；方向键在原生可聚焦控件（Material 按钮/输入框）
  /// 上冒泡到这里时补上内容区边界规则。
  ///
  /// 用 Focus.onKeyEvent 而不是 CallbackShortcuts：后者一旦绑定就吞掉按键，
  /// 输入框里的 PageUp/PageDown 会失效。这里在门控不过时返回 ignored，让
  /// 事件继续冒泡给输入框自己的文本编辑快捷键。
  KeyEventResult _onPageScrollKey(FocusNode node, KeyEvent event) {
    final repeat = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && !repeat) return KeyEventResult.ignored;
    final down = event.logicalKey == LogicalKeyboardKey.pageDown;
    final up = event.logicalKey == LogicalKeyboardKey.pageUp;
    if (down || up) {
      final context = _pageScrollKey.currentContext;
      if (context == null || !pageScrollAllowed(blocked: _player != null)) {
        return KeyEventResult.ignored;
      }
      unawaited(scrollPageBy(context, down: down, blocked: false));
      return KeyEventResult.handled;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      _ => null,
    };
    if (direction == null) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    // 弹窗有自己的焦点作用域，不该把方向键转发到背后的内容区。
    if (RemoteFocusRegistry.dialogDepth > 0) return KeyEventResult.ignored;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused == node) return KeyEventResult.ignored;
    if (!RemoteFocusRegistry.isInContent(focused)) {
      return KeyEventResult.ignored;
    }
    // RemoteFocusable 包装的控件已经消费了方向键；能冒泡到这里的通常是
    // Material 原生按钮、输入框等。先让它在内容区作用域内尝试移动，没目标
    // 再按跨区域边界处理，避免落到全局快捷键把焦点弹回侧栏。
    final before = focused;
    final intent = DirectionalFocusIntent(direction);
    final action = Actions.maybeFind<DirectionalFocusIntent>(
      context,
      intent: intent,
    );
    if (action != null && action.isActionEnabled) {
      Actions.invoke(context, intent);
    }
    if (FocusManager.instance.primaryFocus != before) {
      return KeyEventResult.handled;
    }
    // 长按连发时整屏加速翻页；到底/到顶也吞掉事件，不让重复键冒泡到侧栏。
    if (repeat &&
        (direction == TraversalDirection.down ||
            direction == TraversalDirection.up)) {
      RemoteFocusRegistry.scrollContentForFocus(
        focused,
        direction,
        accelerated: true,
      );
      return KeyEventResult.handled;
    }
    // 原生按钮/输入框到可视上下边界时也滚一屏，与 RemoteFocusable 行为一致。
    if ((direction == TraversalDirection.down ||
            direction == TraversalDirection.up) &&
        RemoteFocusRegistry.scrollContentForFocus(focused, direction)) {
      return KeyEventResult.handled;
    }
    switch (direction) {
      case TraversalDirection.left:
        RemoteFocusRegistry.focusSidebar();
        break;
      case TraversalDirection.up:
        if (!RemoteFocusRegistry.focusHeader()) {
          RemoteFocusRegistry.focusSidebar();
        }
        break;
      case TraversalDirection.down:
      case TraversalDirection.right:
        break;
    }
    return KeyEventResult.handled;
  }

  /// 兼容模式列表里给人看的视频名：带上集号，同一部剧的不同集不会混成一条。
  String _codecLabel(_PlayerSession player) {
    final index = player.episodeIndex;
    if (index != null && index >= 0 && index < player.episodes.length) {
      return '${player.title} ${player.episodes[index]}';
    }
    return player.title;
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final codecLabel = player == null ? '' : _codecLabel(player);
    return PopScope(
      canPop: !_hasShellOverlay,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleSystemBack();
      },
      child: RepaintBoundary(
        key: TvMirrorController.boundaryKey,
        child: Stack(
      children: [
        _buildScaffold(),
        if (player != null)
          PlayerPage(
            key: ValueKey('player-${player.url}-${player.lineIndex}'),
            bossKey: _bossKey,
            onBossKey: _triggerBossKey,
            bossActivator: shortcuts.bossActivatorFrom(
              _store.settings.bossKey,
            ),
            miniWindowKey: _store.settings.miniWindowKey,
            title: player.title,
            subtitle: player.subtitle,
            quality: player.item.tag,
            badgeItem: player.item,
            url: player.url,
            isLive: playerSessionIsLive(
              player.live,
              id: player.item.id,
              url: player.url,
            ),
            headers: player.headers,
            customUserAgent: _store.settings.browserUA,
            mpvConfig: _store.settings.mpvConfig,
            mpvMaxBufferMB: _store.settings.mpvMaxBufferMB,
            mpvMaxBufferSeconds: _store.settings.mpvMaxBufferSeconds,
            mpvRenderer: _store.settings.mpvRenderer,
            preloadFile: player.preloadFile,
            episodes: player.episodes,
            episodeIndex: player.episodeIndex,
            openEpisodePanel: player.openEpisodePanel,
            resume: player.resume,
            // 全局值 + 本剧覆盖分两份交进去：播放页自己合并，面板才能说清
            // 「这 90 秒是你给本剧设的，还是设置页那个默认值」。
            skipGlobal: _store.skipRule,
            skipOverride: _store.skipOverrideFor(player.title),
            skipEnabled: _store.settings.skipIntroOutro,
            onSkip: (o) => _store.setSkipOverride(player.title, o),
            awake: _awake,
            lines: player.lines,
            lineIndex: player.lineIndex,
            trackKey: player.trackKey,
            trackPrefs: _store.trackPrefsFor(player.trackKey),
            onTrackPrefs: (key, prefs) => _store.saveTrackPrefs(key, prefs),
            onLine: (index, carry) => _switchLine(player, index, carry),
            initialVolume: _store.settings.playerVolume,
            initialRate: _store.settings.playerRate,
            longPressRate: _store.settings.longPressRate,
            gesturePosition: _store.settings.gesturePosition,
            verticalEpisodeSwitch: _store.settings.verticalEpisodeSwitch,
            twoFingerEpisodeSwitch: _store.settings.twoFingerEpisodeSwitch,
            aspectFit: _store.aspectFit,
            pictureAdjust: _store.pictureAdjust,
            onAspectFit: _store.saveAspectFit,
            onPictureAdjust: _store.savePictureAdjust,
            infoFields: _store.playerInfoFields,
            miniProgress: _store.miniProgress,
            infoPositions: _store.settings.infoPositions,
            onInfoPositionsChanged: (value) => _store.updateSettings(
              _store.settings.copyWith(infoPositions: value),
            ),
            onMiniProgressChanged: _store.saveMiniProgress,
            subtitlePref: SubtitlePref.parse(_store.settings.subtitlePref),
            subtitlePriority: _store.settings.subtitlePriority,
            subtitleSize: _store.settings.subtitleSize,
            secondarySubtitle: SecondarySubtitle.parse(
              _store.settings.secondarySubtitle,
            ),
            initialSubtitleFile: _store.externalSubtitleFor(player.subtitleKey),
            onSubtitleFile: (path) =>
                _store.saveExternalSubtitle(player.subtitleKey, path),
            danmakuSources: _store.danmakuSources,
            danmakuEnabled: _store.settings.danmakuEnabled,
            onDanmakuChanged: (value) => _store.updateSettings(
              _store.settings.copyWith(danmakuEnabled: value),
            ),
            danmakuBlockTop: _store.settings.danmakuBlockTop,
            danmakuBlockBottom: _store.settings.danmakuBlockBottom,
            onDanmakuBlockTop: (value) => _store.updateSettings(
              _store.settings.copyWith(danmakuBlockTop: value),
            ),
            onDanmakuBlockBottom: (value) => _store.updateSettings(
              _store.settings.copyWith(danmakuBlockBottom: value),
            ),
            buttonsIcon: _store.settings.playerButtons == 'icon',
            buttonLayout: _store.settings.playerButtonLayout,
            decoderMode: _store.settings.decoderMode,
            codecKey: player.subtitleKey,
            codecLabel: codecLabel,
            codecDegraded: _store.isCodecCompat(player.subtitleKey),
            codecDegradedNotice: player.codecNotice,
            onPlaybackStart: _store.beginPlayback,
            onPlaybackEnd: _store.endPlayback,
            onDecoderModeChanged: (mode) => _store.updateSettings(
              _store.settings.copyWith(decoderMode: mode),
            ),
            autoSwitchSource: _store.settings.autoSwitchSource,
            onAutoSwitchLine: (carry) => _autoSwitchLine(player, carry),
            onIntroEnd: (position) => _store.updateSettings(
              _store.settings.copyWith(introSkipMs: position.inMilliseconds),
            ),
            onOutroLength: (remaining) => _store.updateSettings(
              _store.settings.copyWith(outroSkipMs: remaining.inMilliseconds),
            ),
            aiConfig: AiTranslationConfig(
              baseUrl: _store.settings.aiBaseUrl,
              model: _store.settings.aiModel,
              apiKey: _store.settings.aiApiKey,
              targetLang: _store.settings.aiTargetLang,
            ),
            danmakuService: _store.danmaku,
            onPrefs: (volume, rate) =>
                _store.savePlaybackPrefs(volume: volume, rate: rate),
            onEpisode: (i) => _openPlayer(player.item, i, player.lineIndex),
            onOutro: () => _onOutro(player),
            onFinished: () => _onFinished(player),
            onDurationChanged: _onDurationChanged,
            preloadNotice: preloadNotice,
            onClose: _closePlayer,
            onProgress: (pos, dur) =>
                _recordProgress(player, position: pos, duration: dur),
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildScaffold() {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    return Scaffold(
      backgroundColor: LcbColors.surface,
      // edge-to-edge (the default when 隐藏状态栏 is off) paints content
      // under the system status bar. Reserve only the top inset so the
      // clock/battery cannot overlap the title row; the bottom nav already
      // sits above the gesture bar, and immersiveSticky reports top=0 so
      // 隐藏状态栏 still fills the screen.
      body: SafeArea(
        top: true,
        bottom: false,
        child: LcbSearchScope(
          search: _search,
          child: LcbDetailScope(
            open: _openDetail,
            child: LcbNavScope(
              openPage: _select,
              child: LcbPlayScope(
                play: _playItem,
                child: LcbGridScope(
                  open: _openGrid,
                  openLocal: _openLocalGrid,
                  child: LcbPageHeaderScope(
                    controller: _header,
                    child: CallbackShortcuts(
                      bindings: {
                        // The field advertises Ctrl+K, so it has to work from
                        // anywhere.
                        const SingleActivator(
                          LogicalKeyboardKey.keyK,
                          control: true,
                        ): _openSearch,
                        const SingleActivator(LogicalKeyboardKey.escape):
                            _closeSearch,
                        // 原版「老板键」：当前是应用内热键，藏窗后靠点任务栏恢复。
                        shortcuts.bossActivatorFrom(
                          _store.settings.bossKey,
                        ): _triggerBossKey,
                        // 侧栏 5 项走显式线性序列（上次 TV 自证已通过）。顶栏和
                        // 卡片的 RemoteFocusable 会就地消费方向键并触发自己的
                        // 遍历，不会冒泡到这里被弹回侧栏。
                        if (!compact) ...{
                          ..._navFocus.bindings,
                          // 右键不在侧栏内循环，而是直接进入当前页内容区的
                          // 第一个可聚焦项（顶栏仍可从内容区按上到达）。
                          const SingleActivator(LogicalKeyboardKey.arrowRight):
                              RemoteFocusRegistry.focusContentOrHeader,
                        },
                      },
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _onPageScrollKey,
                        child: Focus(
                          autofocus: true,
                          focusNode: _shellFocus,
                          child: Column(
                            children: [
                              ShellHeader(
                                compact: compact,
                                content: _showAgreementGate
                                    ? Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          24,
                                          0,
                                          8,
                                          0,
                                        ),
                                        child: LText(
                                          '用户协议',
                                          style: TextStyle(
                                            fontSize: compact ? 24 : 28,
                                            fontWeight: FontWeight.w700,
                                            color: LcbColors.text,
                                          ),
                                        ),
                                      )
                                    : _HeaderContent(
                                        page: _page,
                                        detail: _detail != null,
                                        onOpenSearch: _openSearch,
                                        onCloseSearch: _closeSearch,
                                        onSelectPage: _select,
                                        onOpenBrowse: _openBrowse,
                                        browseOpen: _homeBrowseOpen,
                                        grid: _grid != null,
                                        resources: _resources,
                                        compact: compact,
                                        onScraped: _refreshAfterScrape,
                                      ),
                              ),
                              Expanded(
                                child: Row(
                                  // Stretch, otherwise a page whose content is
                                  // shorter than the viewport (the detail page)
                                  // gets centred and floats down.
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    if (!compact)
                                      _Sidebar(
                                        current: _page,
                                        onSelect: _select,
                                        navFocus: _navFocus,
                                        groups: _visibleNavGroups,
                                        items: _visibleNavItems,
                                      ),
                                    Expanded(
                                      key: _pageScrollKey,
                                      child: FocusScope(
                                        // 独立作用域：内容区方向遍历只在内容内找
                                        // 目标，找不到再由边界规则转到顶栏/侧栏。
                                        child: Stack(
                                          children: [
                                            Positioned.fill(
                                              child: LcbBackgroundImage(
                                                config: _store.backgroundConfig,
                                                slot: 'main',
                                              ),
                                            ),
                                            Positioned.fill(
                                              child: Builder(
                                                // Detail wins over search: tapping a result
                                                // opens the detail page while the search
                                                // stays open, so going back returns to the
                                                // results.
                                                builder: (ctx) =>
                                                    _showAgreementGate
                                                        ? UserAgreementGate(
                                                            onAccept:
                                                                widget
                                                                    .onAgreementAccept ??
                                                                () {},
                                                            onDecline:
                                                                widget
                                                                    .agreementExit,
                                                          )
                                                        : (_detail != null
                                                            ? _body()
                                                            : (LcbSearchScope.of(ctx)
                                                                  .isOpen
                                                                ? const SearchPage()
                                                                : _body())),
                                              ),
                                            ),
                                            // 手机端顶栏隐藏了 ⊞ 分类入口，改由右下角悬浮按钮
                                            // 承担同一动作。只在首页且没有任何覆盖（详情/网格/
                                            // 搜索/播放器）时显示，避免压住其它页面；直播源和
                                            // 关闭该开关时同样不显示，规则与顶栏 ⊞ 一致。
                                            if (compact &&
                                                _page == LcbPage.home &&
                                                !_showAgreementGate &&
                                                _detail == null &&
                                                _grid == null &&
                                                !_search.isOpen &&
                                                _player == null)
                                              Positioned(
                                                right: 24,
                                                bottom: 24,
                                                child: ListenableBuilder(
                                                  listenable:
                                                      StoreScope.of(context),
                                                  builder: (context, _) {
                                                    final store =
                                                        StoreScope.of(context);
                                                    if (store.hasLiveHome ||
                                                        !store.settings
                                                            .homeCategoryButton) {
                                                      return const SizedBox
                                                          .shrink();
                                                    }
                                                    return LcbOutlineGridFab(
                                                      buttonKey: const ValueKey(
                                                        'home-category-fab',
                                                      ),
                                                      onTap: _openBrowse,
                                                      active: _homeBrowseOpen,
                                                    );
                                                  },
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (compact)
                                ShellBottomNav(
                                  current: _page,
                                  onSelect: _select,
                                  order: _store.settings.navOrder,
                                  enabled: _store.settings.extra,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The in-flight player session held by the shell while the full-screen player
/// is open. Carries everything [PlayerPage] needs; the shell owns it so the
/// detail page can keep the spider resolution out of its own render path.
class _PlayerSession {
  const _PlayerSession({
    required this.item,
    required this.title,
    required this.url,
    required this.episodes,
    required this.trackKey,
    required this.subtitleKey,
    this.codecNotice = false,
    this.lines = const [],
    this.subtitle,
    this.headers = const {},
    this.preloadFile,
    this.episodeIndex,
    this.lineIndex = 0,
    this.resume,
    this.live = false,
    this.openEpisodePanel = false,
  });

  /// The record being played. Kept on the session because 播放 can start from
  /// the home screen, where no detail page is open: next-episode, line
  /// switching and the history write all used to read `_detail` and did nothing
  /// (or recorded nothing) on that path.
  final MediaItem item;

  final String title;
  final String url;
  final String? subtitle;

  /// Extra headers the stream needs. A WebDAV share authenticates per request,
  /// so its player must send Basic auth along with the URL.
  final Map<String, String> headers;

  /// 已经下载好的下一集文件；非空时播放器用本地文件，投屏仍用 [url]。
  final String? preloadFile;

  final List<String> episodes;
  final int? episodeIndex;

  /// The play line this URL came from; next/prev episode stays on it.
  final int lineIndex;

  /// Every line the work offers, in the source's order, so the player can show
  /// a line picker next to the audio/subtitle ones.
  final List<String> lines;

  /// `'<item id>|<line name>'` — the key track picks are remembered under.
  final String trackKey;

  /// `'<item id>|ep<集>'` — 外挂字幕挂在「这一集」上，不跟线路走：换线路还是
  /// 同一集，字幕文件当然还该在。
  final String subtitleKey;

  /// 本次启动刚从异常退出恢复，进播放页时提示一次降级；不等于 codecDegraded。
  final bool codecNotice;

  /// Where to seek on open, for 续播, and the total it was recorded against.
  final ResumePoint? resume;

  /// 直播频道：没有可拖拽的时间轴，也不写观看历史。
  ///
  /// 故意留成可空：热重载不会重新执行构造函数，早于这个字段创建的会话读回
  /// 来就是 null。用 [playerSessionIsLive] 收口，别让一次 `r` 把播放页搞崩。
  final bool? live;

  /// 切线路重开时让新播放页首帧就打开选集抽屉并展开线路区。
  final bool openEpisodePanel;
}

/// 热重载遗留的会话里 [flag] 可能是 null；此时按频道 id 兜底，老直播会话
/// 仍按直播显示，普通剧集按点播处理。
bool playerSessionIsLive(bool? flag, {required String id, required String url}) =>
    flag ?? (PlayTarget.isLiveId(id) || PlayTarget.isLiveId(url));

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.current,
    required this.onSelect,
    required this.navFocus,
    required this.groups,
    required this.items,
  });

  final LcbPage current;
  final ValueChanged<LcbPage> onSelect;
  final RemoteNavFocus navFocus;

  /// 按「设置 → 导航栏」配置解析出的分组与展平项，caption 跟随入口。
  final List<(String, List<(IconData, String, LcbPage)>)> groups;
  final List<(IconData, String, LcbPage)> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: LcbMetrics.sidebarWidth,
      decoration: BoxDecoration(
        color: LcbColors.page,
        border: Border(right: BorderSide(color: LcbColors.topBarBorder)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: LcbBackgroundImage(
              config: StoreScope.of(context).backgroundConfig,
              slot: 'sidebar',
            ),
          ),
          ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        children: [
          for (final (gi, group) in groups.indexed) ...[
            // Caption box is 18 high with the 11px copy centred, 8 of air below
            // it, and 18 above the next group. The first caption starts flush
            // with the header, so only later groups get the top gap.
            Padding(
              padding: EdgeInsets.fromLTRB(12, gi == 0 ? 0 : 18, 12, 8),
              child: SizedBox(
                height: 18,
                child: Align(
                  alignment: Alignment.centerLeft,
                  // The measured original sits one pixel above the optical
                  // centre of the caption box.
                  child: Transform.translate(
                    offset: const Offset(0, -1),
                    child: LText(
                      group.$1,
                      style: TextStyle(
                        fontSize: LcbType.labelSmall,
                        fontWeight: FontWeight.w600,
                        color: LcbColors.sidebarLabel,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            for (final (ii, item) in group.$2.indexed)
              Padding(
                padding: EdgeInsets.only(
                  bottom: ii == group.$2.length - 1 ? 0 : 3,
                ),
                child: () {
                  // 展平索引必须与 RemoteNavFocus / items 的顺序一致。
                  final flat = items.indexWhere((e) => e.$3 == item.$3);
                  return navFocus.wrap(
                    flat < 0 ? 0 : flat,
                    _NavItem(
                      icon: item.$1,
                      text: item.$2,
                      selected: item.$3 == current,
                      onTap: () => onSelect(item.$3),
                    ),
                  );
                }(),
              ),
          ],
        ],
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.icon,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final bg = selected
        ? LcbColors.primaryContainer
        : (_hover ? LcbColors.hover : Colors.transparent);
    final fg = selected ? LcbColors.primaryDim : LcbColors.text;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        // 焦点由外层 RemoteNavFocus.wrap 的 Focus 节点负责，内层不再套一层。
        focusable: false,
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // Instant highlight, like every other hover surface in the shell and
        // the original: a 140ms AnimatedContainer here only showed a half-faded
        // grey while the pointer crossed the rail, reading as a flicker.
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(LcbRadius.control),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 18, color: fg),
              const SizedBox(width: 12),
              LText(
                widget.text,
                style: TextStyle(
                  fontSize: LcbType.title,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderContent extends StatelessWidget {
  const _HeaderContent({
    required this.page,
    this.detail = false,
    required this.onOpenSearch,
    required this.onCloseSearch,
    required this.onSelectPage,
    required this.onOpenBrowse,
    this.browseOpen = false,
    this.grid = false,
    required this.resources,
    this.compact = false,
    this.onScraped,
  });

  /// 手动刮削保存/清除后由 shell 重建详情叠加；无操作时为 null。
  final Future<void> Function()? onScraped;

  final LcbPage page;

  /// Phone layout: shrink the 40px content gutter so the header fits a 411dp
  /// viewport (the desktop gutter was the other half of the overflow).
  final bool compact;

  /// Owns the 资源 page's view mode. The header's three tool icons drive it, so
  /// the stateless header needs the object rather than reading it from a scope.
  final LcbResources resources;

  /// True while the detail page is pushed: the bar collapses to a back arrow
  /// plus the title and drops the page controls and the search field.
  final bool detail;

  /// True while a category grid is open. The original's grid header is just
  /// 「← 分类名」 -- no source chips, no search field.
  final bool grid;

  final VoidCallback onOpenSearch;
  final VoidCallback onCloseSearch;

  /// The home header's source chip jumps to 资源, the way the original's does.
  final ValueChanged<LcbPage> onSelectPage;

  /// The ⊞ button toggles the inline browse row (分类 + 筛选).
  final VoidCallback onOpenBrowse;

  /// True while that row is open, so the glyph stays theme-tinted.
  final bool browseOpen;

  @override
  Widget build(BuildContext context) {
    final header = LcbPageHeaderScope.of(context);
    final onBack = header.onBack;

    // Detail and grid beat search: opening a detail from a search result, or a
    // category from the ⊞ button, shows the back-arrow bar, not the search
    // field and not the source chips.
    if ((detail || grid) && onBack != null) {
      final title = LText(
        header.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: LcbType.heading,
          fontWeight: FontWeight.w600,
          color: LcbColors.text,
        ),
      );
      return Padding(
        padding: EdgeInsets.only(
          left: compact ? 12 : 24,
          // 手机端标题是 Expanded，TMDB 胶囊是最后一个孩子；没有右边距时
          // 它会齐平贴住屏幕右缘。桌面端后面还有拖拽占位，不需要补。
          right: compact && detail && !grid ? 12 : 0,
        ),
        child: Row(
          children: [
            _BackButton(onTap: onBack, circle: 36, iconSize: 19),
            const SizedBox(width: 15),
            // 手机上标题必须占满剩余宽度并省略超长部分：原来的 Flexible(flex: 0)
            // 是无约束布局，Text 取完整片名，长标题会把右侧 TMDB 胶囊挤出屏幕。
            // 桌面端保持 flex: 0 + 拖拽区，让标题按内容宽紧贴返回按钮。
            if (compact)
              Expanded(child: title)
            else
              Flexible(flex: 0, child: title),
            // 1.1.9 详情页标题右侧的 TMDB 胶囊：点开手动刮削，真实搜索并落库。
            // 分类网格沿用「← 分类名」，没有这个按钮。
            if (detail && !grid) ...[
              const SizedBox(width: 10),
              _TmdbHeaderButton(
                onTap: () async {
                  final changed = await showManualScrapeDialog(
                    context,
                    header.title,
                    store: StoreScope.of(context),
                  );
                  if (changed) await onScraped?.call();
                },
              ),
            ],
            // 手机没有可拖拽的无边框窗口，这个占位只会在标题省略后抢走空间；
            // 但顶栏仍需满高：否则 ShellHeader 的分割线会缩到 36px 按钮下沿，
            // 返回图标和标题就紧贴着它。零宽满高占位不影响标题的 Expanded。
            if (!compact)
              const Expanded(child: HeaderDragGap())
            else
              const SizedBox(width: 0, height: LcbMetrics.headerHeight),
          ],
        ),
      );
    }

    // 搜索 mode owns the whole bar: an expanded field flush with the content
    // gutter, the 严格 toggle, the source picker and 取消. No title, no back.
    if (LcbSearchScope.of(context).isOpen) {
      return _SearchHeader(
        onClose: onCloseSearch,
        compact: compact,
      );
    }

    // 设置子页（← 外观）在原版里比其它带返回的页面更靠左：返回箭头距侧栏 36
    // （40 留白时为 50），标题与箭头间距也更宽。按 1.1.9 实测对齐到 26/16。
    final settingsSub = page == LcbPage.settings && onBack != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : (settingsSub ? 26 : 40),
        0,
        8,
        0,
      ),
      // The whole strip sits 2px below the optical centre of the 60px header in
      // the original; YaHei UI centres it higher, so nudge the row down.
      child: Transform.translate(
        offset: const Offset(0, 2),
        child: Row(
          children: [
            if (onBack != null) ...[
              _BackButton(onTap: onBack),
              SizedBox(width: settingsSub && !compact ? 16 : 6),
            ],
            // Each page owns its own left-side header content.
            _buildHeaderLeft(context, page, header, compact: compact),
            const Expanded(child: HeaderDragGap()),
            if (header.showSearch)
              compact
                  ? _CompactSearchButton(onTap: onOpenSearch)
                  : _SearchBox(onTap: onOpenSearch),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteSelectedHistory(BuildContext context) async {
    final store = StoreScope.of(context);
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '删除选中的观看记录？',
      confirmLabel: '删除',
    );
    if (confirmed == true) {
      await store.deleteSelectedHistory();
    }
  }

  /// Confirmation dialog before wiping the watch history, mirroring the
  /// original's guard on the destructive 清空 action.
  Future<void> _confirmClearHistory(BuildContext context) async {
    final store = StoreScope.of(context);
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清空观看历史？',
      message: '清空后将无法恢复，确定要删除全部观看记录吗？',
      confirmLabel: '清空',
    );
    if (confirmed == true) {
      await store.clearHistory();
    }
  }

  Widget _buildHeaderLeft(
    BuildContext context,
    LcbPage page,
    LcbPageHeader header, {
    bool compact = false,
  }) {
    switch (page) {
      case LcbPage.home:
        return ListenableBuilder(
          listenable: StoreScope.of(context),
          builder: (context, _) {
            final store = StoreScope.of(context);
            final settings = store.settings;
            // 直播源没有分类/筛选，隐藏 ⊞ 入口，免得点开只报「没有答上来」。
            final canBrowse = !store.hasLiveHome;
            // 「首页布局」的三个开关只隐藏入口，不改能力：资源/平台仍可从
            // 资源页切换，分类仍可从资源页进入。第一个可见入口前留 16px。
            var firstChip = true;
            Widget gap() {
              final widget = SizedBox(width: firstChip ? 16 : 8);
              firstChip = false;
              return widget;
            }
            // 手机端 chip 共享标题与搜索钮之外的空间：扣除页面标题的实测宽度
            // 后按可见入口数均分并留余量，避免 320dp 窄屏把搜索钮挤出顶栏。
            final compactChipCount =
                (settings.homeSourceButton ? 1 : 0) +
                (settings.homePlatformButton ? 1 : 0);
            final titleStyle = TextStyle(
              fontSize: LcbType.heading,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            );
            final titlePainter = TextPainter(
              text: TextSpan(text: header.title, style: titleStyle),
              textDirection: TextDirection.ltr,
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final compactChipMax = compactChipCount == 0
                ? 0.0
                : ((MediaQuery.sizeOf(context).width -
                              // 左右边距 24 + 搜索钮 36 + 8px 呼吸余量 + 标题后 16px。
                              (32 +
                                  36 +
                                  titlePainter.width +
                                  16 +
                                  (compactChipCount > 1 ? 8 : 0))) /
                          compactChipCount)
                      .clamp(72.0, 200.0);

            return Row(
              children: [
                LText(
                  header.title,
                  style: titleStyle,
                ),
                // 手机端空间有限：源与平台都保留当前值（带截断的紧凑
                // chip），分类入口隐藏、仍可从资源页进入。
                if (compact) ...[
                  if (settings.homeSourceButton) ...[
                    gap(),
                    KeyedSubtree(
                      key: const ValueKey('home-source-button'),
                      child: _SourceChip(
                        label: store.currentSource?.name ?? '未选择源',
                        glyph: const _SourceGlyph(),
                        dense: true,
                        labelGap: 4,
                        maxWidth: compactChipMax,
                        onTap: () => showSourceSwitchDialog(
                          context,
                          initialTab: SourceSwitchTab.source,
                        ),
                      ),
                    ),
                  ],
                  if (settings.homePlatformButton) ...[
                    gap(),
                    KeyedSubtree(
                      key: const ValueKey('home-platform-button'),
                      child: _SourceChip(
                        icon: CupertinoIcons.layers,
                        iconSize: 15,
                        dense: true,
                        label: clipPlatformName(
                          store.homeSite?.name ?? '全部站点',
                          settings.platformNameLimit,
                        ),
                        labelGap: 4,
                        maxWidth: compactChipMax,
                        onTap: () => showSourceSwitchDialog(
                          context,
                          initialTab: SourceSwitchTab.platform,
                        ),
                      ),
                    ),
                  ],
                ],
                if (settings.homeSourceButton && !compact) ...[
                  gap(),
                  KeyedSubtree(
                    key: const ValueKey('home-source-button'),
                    child: _SourceChip(
                      label:
                          StoreScope.of(context).currentSource?.name ?? '未选择源',
                      glyph: const _SourceGlyph(),
                      onTap: () => showSourceSwitchDialog(
                        context,
                        initialTab: SourceSwitchTab.source,
                      ),
                    ),
                  ),
                ],
                if (settings.homePlatformButton && !compact) ...[
                  gap(),
                  KeyedSubtree(
                    key: const ValueKey('home-platform-button'),
                    child: _SourceChip(
                      icon: CupertinoIcons.layers,
                      iconSize: 15,
                      // The site the cards and the detail page claim to come from --
                      // real name from the config (`「直」荐片`), not a literal.
                      label: clipPlatformName(
                        StoreScope.of(context).homeSite?.name ?? '全部站点',
                        settings.platformNameLimit,
                      ),
                      labelGap: 5,
                      onTap: () => showSourceSwitchDialog(
                        context,
                        initialTab: SourceSwitchTab.platform,
                      ),
                    ),
                  ),
                ],
                if (settings.homeCategoryButton && canBrowse && !compact) ...[
                  gap(),
                  KeyedSubtree(
                    key: const ValueKey('home-category-button'),
                    child: _IconGhost(
                      icon: CupertinoIcons.square_grid_2x2,
                      onTap: onOpenBrowse,
                      active: browseOpen,
                    ),
                  ),
                ],
              ],
            );
          },
        );
      case LcbPage.favorites:
      case LcbPage.history:
      case LcbPage.mine:
        return _MineHeaderTabs(
          onClearHistory: () => _confirmClearHistory(context),
          onDeleteSelectedHistory: () =>
              _confirmDeleteSelectedHistory(context),
          compact: compact,
        );
      case LcbPage.resources:
        return ListenableBuilder(
          listenable: resources,
          builder: (context, _) => Row(
            children: [
              LText(
                header.title,
                style: TextStyle(
                  fontSize: LcbType.heading,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.text,
                ),
              ),
              const SizedBox(width: 16),
              _HeaderToolIcon(
                icon: CupertinoIcons.slider_horizontal_3,
                onTap: () => showManageGroupsDialog(context),
              ),
              const SizedBox(width: 8),
              _HeaderToolIcon(
                icon: CupertinoIcons.search,
                active: resources.filtering,
                onTap: resources.toggleFilter,
              ),
              const SizedBox(width: 8),
              _HeaderToolIcon(
                icon: CupertinoIcons.plus,
                onTap: () => showAddSourceMenu(context),
              ),
              const SizedBox(width: 8),
              _HeaderToolIcon(
                icon: CupertinoIcons.checkmark_circle,
                active: resources.selecting,
                onTap: resources.toggleSelecting,
              ),
              const SizedBox(width: 8),
              _HeaderToolIcon(
                icon: CupertinoIcons.waveform_path_ecg,
                onTap: () => checkAllSources(context),
              ),
            ],
          ),
        );
      case LcbPage.settings:
        return Row(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LText(
                  header.title,
                  style: TextStyle(
                    fontSize: LcbType.heading,
                    fontWeight: FontWeight.w600,
                    color: LcbColors.text,
                  ),
                ),
                if (header.subtitle != null)
                  Text(
                    header.subtitle!,
                    style: TextStyle(
                      fontSize: LcbType.labelSmall,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
              ],
            ),
            // 1.1.9「播放页按钮布局」标题右边的「恢复默认」是文字动作，
            // 不是搜索/导入这类图标动作；由页面自己按当前子页绑定。
            if (header.onBack != null &&
                header.inlineActionLabel != null &&
                header.onInlineAction != null) ...[
              const SizedBox(width: 12),
              KeyedSubtree(
                key: const ValueKey('settings-inline-action'),
                child: _HeaderAction(
                  label: header.inlineActionLabel!,
                  color: LcbColors.primary,
                  onTap: header.onInlineAction!,
                ),
              ),
            ],
            if (header.onBack != null) ...[
              if (header.title == '组件') ...[
                // 1.1.9 的三枚页头动作：搜索组件、恢复内置组件库、新建页面。
                const SizedBox(width: 16),
                _HeaderGlyph(
                  icon: CupertinoIcons.search,
                  semanticLabel: '搜索组件',
                  onTap: header.onTitleAction ?? () {},
                ),
                const SizedBox(width: 8),
                _HeaderGlyph(
                  icon: CupertinoIcons.checkmark_circle,
                  semanticLabel: '恢复内置组件库',
                  onTap: header.onExtraAction ?? () {},
                ),
                const SizedBox(width: 8),
                _HeaderGlyph(
                  icon: CupertinoIcons.plus,
                  semanticLabel: '新建页面',
                  onTap: header.onSecondAction ?? () {},
                ),
              ] else if (header.extraActionIcon != null &&
                  header.onExtraAction != null) ...[
                const SizedBox(width: 16),
                _HeaderGlyph(
                  icon: header.extraActionIcon!,
                  semanticLabel: header.title == '新页面' ||
                          header.title == '编辑页面'
                      ? '保存页面'
                      : header.title == '弹幕源'
                          ? '添加弹幕源'
                          : header.title == '媒体徽章'
                              ? '添加徽章包'
                              : header.title == '源图标包'
                                  ? '导入源图标包'
                                  : '导入字体文件',
                  onTap: header.onExtraAction!,
                ),
              ],
              if (header.extra2ActionIcon != null &&
                  header.onExtra2Action != null) ...[
                const SizedBox(width: 8),
                _HeaderGlyph(
                  icon: header.extra2ActionIcon!,
                  semanticLabel: header.extra2SemanticLabel,
                  onTap: header.onExtra2Action!,
                ),
              ],
            ] else ...[
              const SizedBox(width: 16),
              // 与其他页面的顶部操作图标一致：32px 灰底圆角方形 + 15px 深色图标。
              _HeaderGlyph(
                key: const ValueKey('settings-search-trigger'),
                icon: CupertinoIcons.search,
                semanticLabel: header.onTitleAction != null ? '搜索设置项' : null,
                onTap: () {
                  final action = header.onTitleAction;
                  if (action != null) {
                    action();
                  } else {
                    onOpenSearch();
                  }
                },
              ),
            ],
          ],
        );
    }
  }

}

/// 1.1.9 详情页标题右侧的浅灰 TMDB 胶囊。原版量取：约 50×28、`#F6F6F8`
/// 底、13px 圆角、灰色 11px 字，点开「手动刮削」。
class _TmdbHeaderButton extends StatelessWidget {
  const _TmdbHeaderButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => RemoteGestureDetector(
    key: const ValueKey('detail-tmdb-button'),
    onTap: onTap,
    child: Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: LcbColors.dialogGroup,
        borderRadius: BorderRadius.circular(LcbRadius.panel),
      ),
      child: Center(
        child: Text(
          'TMDB',
          style: TextStyle(
            fontSize: LcbType.labelSmall,
            fontWeight: FontWeight.w600,
            color: LcbColors.settingsQuiet,
          ),
        ),
      ),
    ),
  );
}

class _BackButton extends StatefulWidget {
  const _BackButton({required this.onTap, this.circle = 0, this.iconSize = 18});

  final VoidCallback onTap;

  /// Non-zero renders the detail page's filled circle instead of the bordered
  /// square tile the settings sub-pages use.
  final double circle;
  final double iconSize;

  @override
  State<_BackButton> createState() => _BackButtonState();
}

class _BackButtonState extends State<_BackButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isCircle = widget.circle > 0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: isCircle ? widget.circle : 30,
          height: isCircle ? widget.circle : 30,
          decoration: BoxDecoration(
            color: isCircle
                ? (_hover ? LcbColors.hoverCircle : LcbColors.searchFill)
                : (_hover ? LcbColors.hover : Colors.transparent),
            shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: isCircle ? null : BorderRadius.circular(LcbRadius.sm),
          ),
          child: Icon(
            Icons.arrow_back,
            size: widget.iconSize,
            color: isCircle ? const Color(0xFF5A5A5D) : LcbColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// The mark on the first chip is a 10x7 pictogram that neither bundled icon font
/// carries: a hairline rounded frame holding two short bars. It is painted from
/// the measured pixels rather than approximated with a similar glyph.
class _SourceGlyph extends StatelessWidget {
  const _SourceGlyph();

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(10, 7),
    painter: _SourceGlyphPainter(LcbColors.text),
  );
}

class _SourceGlyphPainter extends CustomPainter {
  const _SourceGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
        const Radius.circular(LcbRadius.hairline),
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final bar = Paint()..color = color;
    canvas.drawRect(const Rect.fromLTWH(3, 1, 4, 2), bar);
    canvas.drawRect(const Rect.fromLTWH(3, 4, 4, 2), bar);
  }

  @override
  bool shouldRepaint(_SourceGlyphPainter old) => old.color != color;
}

class _SourceChip extends StatefulWidget {
  const _SourceChip({
    required this.label,
    this.icon,
    this.iconSize = 16,
    this.glyph,
    this.labelGap = 8,
    this.maxWidth,
    this.dense = false,
    this.onTap,
  });

  final IconData? icon;
  final String label;
  final double iconSize;

  /// Opens the source page (first chip) or the site picker (second chip).
  final VoidCallback? onTap;

  /// Replaces [icon] when the mark is not in any bundled icon font.
  final Widget? glyph;

  /// Air between the label and the chevron.
  final double labelGap;

  /// Optional width cap for compact headers: the label ellipsizes instead of
  /// pushing the remaining header actions off a narrow phone screen.
  final double? maxWidth;

  /// Tighter horizontal chrome for phone headers so two chips fit side by side.
  final bool dense;

  @override
  State<_SourceChip> createState() => _SourceChipState();
}

class _SourceChipState extends State<_SourceChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 32,
          padding: widget.dense
              ? const EdgeInsets.only(left: 8, right: 8)
              : const EdgeInsets.only(left: 10, right: 9),
          constraints: widget.maxWidth == null
              ? null
              : BoxConstraints(maxWidth: widget.maxWidth!),
          decoration: BoxDecoration(
            color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.sm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Both chips reserve a 20 wide slot for their glyph so the labels
              // line up even though one mark is drawn much smaller than the other.
              SizedBox(
                width: widget.dense ? 18 : 20,
                child: Center(
                  child:
                      widget.glyph ??
                      Icon(
                        widget.icon,
                        size: widget.iconSize,
                        color: LcbColors.text,
                      ),
                ),
              ),
              SizedBox(width: widget.dense ? 5 : 6),
              if (widget.maxWidth == null)
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: LcbType.body,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: LcbColors.text,
                  ),
                )
              else
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: LcbType.body,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                      color: LcbColors.text,
                    ),
                  ),
                ),
              SizedBox(width: widget.labelGap),
              Icon(
                CupertinoIcons.chevron_compact_down,
                size: 12,
                color: LcbColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconGhost extends StatefulWidget {
  const _IconGhost({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;

  /// Tints the glyph with the theme colour while its mode is on, matching the
  /// resources page's active tool icons.
  final bool active;

  @override
  State<_IconGhost> createState() => _IconGhostState();
}

class _IconGhostState extends State<_IconGhost> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.sm),
          ),
          child: Icon(
            widget.icon,
            size: 15,
            color: widget.active ? LcbColors.primary : LcbColors.text,
          ),
        ),
      ),
    );
  }
}

/// Filled rounded-square header action, matching the home page's three icon
/// entries: 32px tile with 15px dark glyph. Used by settings sub-pages and by
/// the history page's clear-records action.
class _HeaderGlyph extends StatefulWidget {
  const _HeaderGlyph({
    super.key,
    required this.icon,
    required this.onTap,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  State<_HeaderGlyph> createState() => _HeaderGlyphState();
}

class _HeaderGlyphState extends State<_HeaderGlyph> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.sm),
          ),
          child: Icon(
            widget.icon,
            size: 15,
            color: LcbColors.text,
            semanticLabel: widget.semanticLabel,
          ),
        ),
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    child: Text(label, style: TextStyle(fontSize: LcbType.subtitle, color: color)),
  );
}

/// 1.1.9「我的」页头：历史 / 收藏 / 追剧 三枚纯文字标签，右侧动作随标签切换。
/// 标签共用 [AppStore.mineTab]，正文与页头不会各记一份状态。
class _MineHeaderTabs extends StatelessWidget {
  const _MineHeaderTabs({
    required this.onClearHistory,
    required this.onDeleteSelectedHistory,
    this.compact = false,
  });

  final VoidCallback onClearHistory;
  final VoidCallback onDeleteSelectedHistory;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final activeTab = store.mineTab;
    final gap = compact ? 10.0 : 19.0;

    Widget tab(String label, int i, {bool showDot = false}) {
      final selected = i == activeTab;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: RemoteGestureDetector(
          onTap: () => store.setMineTab(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: LcbType.heading,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? LcbColors.text : LcbColors.settingsQuiet,
                  ),
                ),
                // 1.1.9「发现更新后『我的』显示红点，进入后自动已读」。
                if (showDot && store.hasUnreadShortDramaUpdate)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(left: 5),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // 1.1.9「我的界面」可拖拽排序：页头顺序读持久化设置，默认仍是历史/收藏/追剧。
    Widget tabs() => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, id) in store.mineTabOrder.indexed) ...[
          if (i > 0) SizedBox(width: gap),
          tab(lcbMineTabLabel(id), id, showDot: id == lcbMineTabFollow),
        ],
      ],
    );

    if (activeTab == lcbMineTabHistory && store.historySelecting) {
      return Row(
        children: [
          if (!compact) ...[tabs(), const SizedBox(width: 18)],
          Text(
            '已选 ${store.selectedHistoryKeys.length}',
            style: TextStyle(
              fontSize: LcbType.heading,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            ),
          ),
          const SizedBox(width: 22),
          KeyedSubtree(
            key: const ValueKey('history-select-all-button'),
            child: _HeaderAction(
              label: '全选',
              color: LcbColors.primaryDim,
              onTap: store.selectAllHistory,
            ),
          ),
          const SizedBox(width: 18),
          KeyedSubtree(
            key: const ValueKey('history-delete-selected-button'),
            child: _HeaderAction(
              label: '删除',
              color: const Color(0xFFE5484D),
              onTap: onDeleteSelectedHistory,
            ),
          ),
          const SizedBox(width: 18),
          KeyedSubtree(
            key: const ValueKey('history-done-button'),
            child: _HeaderAction(
              label: '完成',
              color: LcbColors.primaryDim,
              onTap: store.exitHistorySelection,
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        tabs(),
        const SizedBox(width: 16),
        if (activeTab == lcbMineTabHistory) ...[
          KeyedSubtree(
            key: const ValueKey('history-grid-button'),
            child: _HeaderIconButton(
              // 1.1.9 历史页头：列表态显示网格按钮，网格态显示列表按钮。
              icon: store.historyGrid
                  ? CupertinoIcons.list_bullet
                  : CupertinoIcons.square_grid_2x2,
              active: store.historyGrid,
              onTap: store.toggleHistoryView,
            ),
          ),
          const SizedBox(width: 8),
          KeyedSubtree(
            key: const ValueKey('history-clear-button'),
            child: _HeaderIconButton(
              icon: CupertinoIcons.delete,
              onTap: onClearHistory,
            ),
          ),
        ],
        if (activeTab == lcbMineTabFavorites) ...[
          _HeaderIconButton(
            icon: CupertinoIcons.search,
            active: store.favoritesSearchOpen,
            onTap: store.toggleFavoritesSearch,
          ),
          const SizedBox(width: 8),
          KeyedSubtree(
            key: const ValueKey('favorites-create-folder-button'),
            child: _HeaderIconButton(
              icon: CupertinoIcons.folder_badge_plus,
              onTap: () => showCreateFolderDialog(context),
            ),
          ),
          const SizedBox(width: 8),
          _HeaderIconButton(
            icon: CupertinoIcons.slider_horizontal_3,
            onTap: () => showManageFoldersSheet(context),
          ),
        ],
        if (activeTab == lcbMineTabFollow)
          KeyedSubtree(
            key: const ValueKey('follow-refresh-button'),
            child: _HeaderIconButton(
              icon: CupertinoIcons.refresh,
              onTap: () => lcbFollowCalendarRefresh.value =
                  lcbFollowCalendarRefresh.value + 1,
            ),
          ),
      ],
    );
  }
}

/// A filled rounded-square header button for the favourites header (search,
/// create folder, manage folders). Same tile and glyph size as the home page
/// entries so all four pages read as one control family.
class _HeaderIconButton extends StatefulWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;

  /// Tints the glyph [LcbColors.primaryDim] while the toggled view is on, so
  /// the grid/list switch reads as a state rather than a plain action.
  final bool active;

  @override
  State<_HeaderIconButton> createState() => _HeaderIconButtonState();
}

class _HeaderIconButtonState extends State<_HeaderIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.sm),
          ),
          child: Icon(
            widget.icon,
            size: 15,
            color: widget.active ? LcbColors.primaryDim : LcbColors.text,
          ),
        ),
      ),
    );
  }
}

/// A header tool button on the resources page. Same filled rounded tile as
/// the home page entries; the active mode tints the glyph rather than the
/// tile so 分组 / 搜索 / 多选 stay readable on hover.
class _HeaderToolIcon extends StatefulWidget {
  const _HeaderToolIcon({required this.icon, this.onTap, this.active = false});

  final IconData icon;

  /// Null keeps the glyph decorative. Every entry is wired now, so this stays
  /// for the pages that still draw a tool row without behaviour.
  final VoidCallback? onTap;

  /// Tinted while the mode it toggles is on (分组 / 搜索 / 多选). With no filled
  /// tile to light up, the glyph itself carries the state so clicking it again
  /// still reads as turning the mode off.
  final bool active;

  @override
  State<_HeaderToolIcon> createState() => _HeaderToolIconState();
}

class _HeaderToolIconState extends State<_HeaderToolIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.sm),
      ),
      child: Icon(
        widget.icon,
        size: 15,
        color: widget.active ? LcbColors.primary : LcbColors.text,
      ),
    );
    if (widget.onTap == null) return box;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: box,
      ),
    );
  }
}

/// Phone header: a 36px search icon instead of the fixed 232px field with its
/// desktop Ctrl+K caps. Same action, a fraction of the width.
class _CompactSearchButton extends StatelessWidget {
  const _CompactSearchButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => RemoteGestureDetector(
    onTap: onTap,
    child: Container(
      key: const ValueKey('global-search-entry'),
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.control),
      ),
      child: Icon(
        CupertinoIcons.search,
        size: 17,
        color: LcbColors.textSecondary,
      ),
    ),
  );
}

class _SearchBox extends StatefulWidget {
  const _SearchBox({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RemoteGestureDetector(
        onTap: widget.onTap,
        child: Container(
          key: const ValueKey('global-search-entry'),
          width: 232,
          height: 36,
          padding: const EdgeInsets.only(left: 12, right: 12),
          decoration: BoxDecoration(
            color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.control),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.search,
                size: 16,
                color: LcbColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                '搜索...',
                style: TextStyle(
                  fontSize: LcbType.body,
                  color: LcbColors.textSecondary,
                ),
              ),
              const Spacer(),
              const _KeyCap('Ctrl'),
              const SizedBox(width: 4),
              const _KeyCap('K'),
            ],
          ),
        ),
      ),
    );
  }
}

/// The header strip while 搜索 mode is open.
///
/// Measured at 1920x1040: the field runs 240..1625 (13px corners), 12px
/// to the 42x26 严格 pill, 21px to the 16px source glyph, then 取消 in the brand
/// violet ending at 1769. 输入框高度在原版 48 基础上略收到 44，避免在 60 高
/// 顶栏里上下几乎贴满。两端都保持视觉尺寸与水平占位：手机端 40 高输入框、
/// 8px 视觉间距，严格/视图/取消热区 44/40/44×40；桌面端热区只做垂直扩展
/// （44/21/文字宽 × 40），输入框内清除圆热区 28×28，水平布局不变。
class _SearchHeader extends StatelessWidget {
  const _SearchHeader({required this.onClose, this.compact = false});

  final VoidCallback onClose;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final search = LcbSearchScope.of(context);
    final gap = compact ? 6.0 : 12.0;
    return Padding(
      // 16 = the content gutter; the trailing 8 matches the page headers.
      // The right-hand gaps are redistributed (17 + 23) rather than the field
      // being shortened, so the Expanded field keeps its original width.
      padding: const EdgeInsets.only(left: 16, right: 8, top: 2),
      child: Row(
        children: [
          Expanded(child: _SearchField(search: search, compact: compact)),
          SizedBox(width: gap),
          _StrictPill(search: search, compact: compact),
          if (!compact) const SizedBox(width: 12),
          _SearchViewToggle(compact: compact),
          if (!compact) const SizedBox(width: 12),
          _CancelButton(onTap: onClose, compact: compact),
          if (!compact) const SizedBox(width: 16),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.search, this.compact = false});

  final LcbSearch search;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final clearGlyph = Container(
      width: compact ? 16 : 18,
      height: compact ? 16 : 18,
      decoration: const BoxDecoration(
        color: Color(0xFFBFBFC2),
        shape: BoxShape.circle,
      ),
      child: Icon(
        CupertinoIcons.xmark,
        size: compact ? 9 : 10,
        color: Colors.white,
      ),
    );
    return Container(
      key: const ValueKey('global-search-field'),
      height: compact ? 40 : 44,
      padding: EdgeInsets.only(
        left: compact ? 12 : 14,
        right: compact ? 0 : 6,
      ),
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(
          compact ? LcbRadius.control : LcbRadius.field,
        ),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.search,
            size: compact ? 17 : 18,
            color: LcbColors.textTitle,
          ),
          SizedBox(width: compact ? 6 : 8),
          Expanded(
            child: LcbFieldOptics.nudgeText(
              TextField(
                controller: search.text,
                focusNode: search.focus,
                onChanged: search.setQuery,
                onSubmitted: (_) => search.submit(),
                cursorColor: LcbColors.primary,
                cursorWidth: 1.5,
                style: TextStyle(
                  fontSize: LcbType.section,
                  height: 1.2,
                  color: LcbColors.text,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '全网搜索影视',
                  hintStyle: TextStyle(
                    fontSize: LcbType.section,
                    height: 1.2,
                    color: LcbColors.textSecondary,
                  ),
                ),
              ),
              // 16px 且显式 height: 1.2 的全局搜索框在 Windows 上墨迹比框
              // 中线低 1.5px（见 LcbFieldOptics），只上移文字区。
              shift: -1.5,
            ),
          ),
          if (search.query.isNotEmpty)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: RemoteGestureDetector(
                onTap: search.clearQuery,
                behavior: HitTestBehavior.opaque,
                child: SizedBox(
                  key: const ValueKey('global-search-clear-hit'),
                  width: 28,
                  height: 28,
                  child: compact
                      ? Center(child: clearGlyph)
                      : Align(
                          alignment: Alignment.centerRight,
                          child: clearGlyph,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The 严格 toggle: grey when off, brand violet with white text when on, which
/// turns the query from a contains-match into an exact-title match.
class _StrictPill extends StatelessWidget {
  const _StrictPill({required this.search, this.compact = false});

  final LcbSearch search;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final on = search.strict;
    final pill = Container(
      key: const ValueKey('global-search-strict'),
      width: compact ? 40 : 44,
      height: compact ? 26 : 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: on ? LcbColors.primaryDim : LcbColors.searchFill,
        borderRadius: BorderRadius.circular(
          compact ? 13 : LcbRadius.panel,
        ),
      ),
      child: Text(
        '严格',
        style: TextStyle(
          fontSize: LcbType.bodyLarge,
          fontWeight: FontWeight.w600,
          height: 1.0,
          color: on ? Colors.white : LcbColors.text,
        ),
      ),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        onTap: search.toggleStrict,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          key: const ValueKey('global-search-strict-hit'),
          width: 44,
          height: 40,
          child: Center(child: pill),
        ),
      ),
    );
  }
}

/// 顶栏田字按钮：在海报宫格与紧凑列表之间切换搜索结果。
///
/// 它和右下角的圆形悬浮按钮长得像，但职责不同：悬浮按钮打开「搜索哪些
/// 资源」，这里只切结果视图。原版按田字时结果排成海报墙，再按一次回到列表。
class _SearchViewToggle extends StatelessWidget {
  const _SearchViewToggle({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final search = LcbSearchScope.of(context);
    final size = compact ? 19.0 : 21.0;
    // 图标跟随当前视图：宫格模式显示田字，列表模式显示列表线。
    final icon = search.grid
        ? Icon(
            CupertinoIcons.square_grid_2x2,
            size: size,
            color: LcbColors.textTitle,
          )
        : Icon(
            CupertinoIcons.rectangle_grid_1x2,
            size: size,
            color: LcbColors.primaryDim,
          );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        onTap: search.toggleGrid,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          key: const ValueKey('global-search-view-hit'),
          width: compact ? 40 : size,
          height: 40,
          child: Center(child: icon),
        ),
      ),
    );
  }
}

class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onTap, this.compact = false});

  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      '取消',
      style: TextStyle(
        fontSize: LcbType.subtitle,
        height: 1.0,
        color: LcbColors.primaryDim,
      ),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: RemoteGestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          key: const ValueKey('global-search-cancel-hit'),
          width: compact ? 44 : null,
          height: 40,
          child: Center(child: label),
        ),
      ),
    );
  }
}

/// The little `Ctrl` / `K` keycaps inside the search field.
class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFDEDEE1),
        borderRadius: BorderRadius.circular(LcbRadius.chip),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: LcbType.labelSmall,
          fontWeight: FontWeight.w600,
          height: 1,
          color: LcbColors.textTitle,
        ),
      ),
    );
  }
}
