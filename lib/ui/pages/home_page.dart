import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/material.dart';

import '../../core/detail_nav.dart';
import '../../core/nav.dart';
import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/home_feed_cache.dart';
import '../../services/node_channel.dart'
    show canInstallNode, isNodeSetupError;
import '../../services/source_catalogue.dart';
import '../../services/store.dart';
import '../../services/ratings.dart';
import '../../services/tmdb.dart';
import '../../core/search_state.dart';
import '../widgets/hero_banner.dart';
import '../widgets/l10n_text.dart';
import '../widgets/live_card.dart';
import '../widgets/media_card.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/rail.dart';
import '../widgets/remote_focusable.dart';
import '../widgets/shell_bottom_nav.dart';
import '../widgets/source_switch_dialog.dart'
    show SourceSwitchTab, showSourceSwitchDialog;

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.browseBar,
    this.inlineContent,
    this.onSearchTitle,
  });

  /// 「首页 TMDB 数据」开启时，点 TMDB 推荐条目改为用片名搜索播放资源；
  /// 壳层把搜索结果页的入口传进来，独立测试不传时退回当前搜索态。
  final ValueChanged<String>? onSearchTitle;

  /// 1.1.9's category filter row, placed *after* the hero banner. The shell
  /// owns the open/choice state; the home page only gives it a slot so the
  /// banner stays visible above it, the way the original lays out.
  final Widget? browseBar;

  /// Replaces the normal rails once a category is picked: the bold category
  /// heading plus that category's grid. Null while the home feed is showing.
  final Widget? inlineContent;

  /// Desktop rails fit ~7.25 covers across and cap at 196. On a phone that
  /// formula produced 45px slivers; show about three readable covers instead.
  static double posterWidthFor(double contentWidth) {
    if (shellUsesBottomNav(contentWidth)) {
      return math.min(contentWidth / 3.1, 150);
    }
    return math.min(contentWidth / 7.25, LcbMetrics.posterWidth);
  }

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// The source the rails were requested from. Null while no source answers the
  /// home screen itself -- every source type that cannot run in the host leaves
  /// the page in that state, and it is shown as such rather than papered over.
  String? _askedId;

  /// The site the rails were requested from. Switching the site in the header
  /// is a change of subject for this page, not a reload of the same thing --
  /// keeping only the source id here was why the rails never moved.
  String? _askedSite;

  /// True when the answer comes from a mount rather than a 猫源. Only used to
  /// word the empty and error states ("影片库" vs "首页片单"), since both types
  /// now own the page outright while they load.
  bool _mount = false;

  /// The rails the source answered with, or null before it has answered. An
  /// empty list is a real answer ("the source has nothing right now"), which is
  /// why it cannot be conflated with "not answered yet".
  List<HomeSection>? _sections;

  /// Why the rails are empty, when the source said something specific.
  String? _feedError;

  /// 刷新失败但上次片单仍在屏幕上时的原因。保留可读片单，同时如实提示
  /// 这次刷新出了什么问题，避免失败被静默吞掉。
  String? _refreshError;

  /// Whose site answered (or failed to). The notices name it instead of
  /// blaming the whole source.
  String _feedSite = '';

  bool _failed = false;

  /// A build noticed the rails belong to a different source than the one the
  /// store now points at. Hot reload rebuilds widgets but keeps their state,
  /// so `didChangeDependencies` is not guaranteed to run for a source that was
  /// added while this page was already mounted.
  bool _syncPending = false;

  /// Script sources paint only the first few categories, then append more as
  /// the page reaches the bottom. These drive that footer: one guards against
  /// double fetches, the other says when every category has arrived.
  bool _loadingMore = false;
  bool _feedComplete = true;

  /// True while the opening batch is still arriving. Kept apart from
  /// [_loadingMore] so a scroll gesture cannot start a second batch while the
  /// first one is still painting its rails progressively.
  bool _feedLoading = false;

  /// 首页轮播的 TMDB 元数据（评分、简介与海报），按源条目 id 缓存。
  /// 与详情页刮削开关解耦：只要配了 TMDB API Key 就对轮播的几条做可靠匹配，
  /// 匹配不确定时保留源信息；整条链路有持久化缓存，不会每次启动重复请求。
  final Map<String, MediaItem> _heroTmdb = {};
  String _heroTmdbSig = '';
  String _heroTmdbKeySig = '';

  /// Owns the page's scroll position so the page can ask, without waiting for
  /// a gesture, whether the rails it painted actually made it scrollable.
  final ScrollController _railScroll = ScrollController();

  /// 桌面端滚轮到顶后继续向上滚的累计距离：滚轮事件不会发出下拉刷新所需的
  /// OverscrollNotification，单独累计；一格滚轮约 120 像素，必须连续滚满约
  /// 3 格才算明确下拉，避免刚到顶时多滚一点就触发刷新。
  static const double _kWheelRefreshDistance = 360;

  /// 两次滚轮事件相隔超过这个时长就当作新的手势，累计清零。
  static const Duration _kWheelRefreshWindow = Duration(milliseconds: 350);

  double _wheelRefreshAccum = 0;
  Duration _wheelRefreshLastAt = Duration.zero;

  /// 一次连续向上滚只刷新一次：触发后锁住，向下滚或离开顶部才解除。
  bool _wheelRefreshLocked = false;

  /// 根滚动当前是否停在顶部，由首页的 ScrollNotification 维护。
  bool _atTop = true;

  /// 下拉刷新 / 重试按钮的重入保护，避免拖拽、滚轮与按钮同时触发重复请求。
  bool _retrying = false;

  @override
  void dispose() {
    _railScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncFeed(StoreScope.of(context));
  }

  /// Swaps the rails over when the active source starts (or stops) answering
  /// the home screen itself. The store notifies on selection and source edits,
  /// so this runs on every change that could matter.
  ({String? id, String? site}) _feedTarget(AppStore store) {
    final answers = store.hasMount ||
        store.hasLiveHome ||
        store.hasCmsHome ||
        store.hasSpiderHome ||
        store.hasScriptHome;
    return (
      // Home is drawn from one site, so the site is half of the identity of
      // what is on screen. Two keys, not one.
      id: answers ? store.currentSource?.id : null,
      site: answers ? store.homeSite?.key : null,
    );
  }

  /// Catches a source change that arrived without a dependency notification --
  /// most often a hot reload that added live-source support while this page
  /// was already open. The store is the truth; the cached keys are only a
  /// description of what the rails were last asked for.
  void _ensureFeedTarget(AppStore store) {
    final target = _feedTarget(store);
    if (target.id == _askedId && target.site == _askedSite) return;
    if (_syncPending) return;
    _syncPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncPending = false;
      if (mounted) _syncFeed(store);
    });
  }

  void _syncFeed(AppStore store) {
    final target = _feedTarget(store);
    final id = target.id;
    final site = target.site;
    if (id == _askedId && site == _askedSite) return;
    // A source answers slowly enough (a node round trip, a Python boot) that
    // leaving and coming back used to mean a white page every time. Whatever
    // this source+site answered last is painted straight away and refreshed
    // behind the page.
    final key = id == null ? null : HomeFeedCache.keyOf(id, site);
    final cached = key == null ? null : store.homeFeed.sectionsOf(key);
    setState(() {
      _askedId = id;
      _askedSite = site;
      _sections = cached;
      _feedError = null;
      _refreshError = null;
      _feedSite = cached == null
          ? ''
          : store.homeFeed.siteNameOf(key!);
      _failed = false;
      _loadingMore = false;
      _feedLoading = id != null;
      _feedComplete = true;
      _mount = id != null && store.hasMount;
      // 切换源后新的滚动视图从顶部开始；旧的 _atTop 残留会拦住桌面端滚轮刷新。
      _atTop = true;
      _wheelRefreshAccum = 0;
      _wheelRefreshLocked = false;
    });
    if (id != null) _loadFeed(store, id, site);
  }

  /// True when this answer still belongs to what the page is asking for.
  bool _current(String id, String? site) =>
      mounted && _askedId == id && _askedSite == site;

  /// 轮播补齐缓存的键带站点身份：不同猫源的 `vod_id` 很容易撞号（1/2/3），
  /// 只按 id 存会让切源后的条目沿用旧源的 TMDB 标题、简介、海报与评分。
  static String _heroEnrichKey(MediaItem item, String? askedId, String? site) =>
      '$askedId|$site|${item.siteKey ?? ''}|${item.id}';

  /// 为轮播的源条目异步补齐豆瓣 / Trakt（配了 Client ID 才查）与 TMDB 评分、简介。
  /// 只在候选集合或 Key 变化时触发，逐条写回缓存并局部 setState，不阻塞片单首帧。
  void _syncHeroTmdb(AppStore store, List<MediaItem> hero) {
    final apiKey = store.settings.tmdbApiKey.trim();
    final traktClientId =
        (store.settings.extra['traktClientId'] as String?)?.trim() ?? '';
    final mdblistApiKey =
        (store.settings.extra['mdblistApiKey'] as String?)?.trim() ?? '';
    final candidates = [
      for (final item in hero)
        if (item.live != true &&
            item.action == null &&
            !item.isDirectory &&
            !item.isSearchLink &&
            !item.id.startsWith('tmdb-'))
          item,
    ];
    final sig = '$apiKey|$traktClientId|$mdblistApiKey|$_askedId|$_askedSite|'
        '${candidates.map((e) => '${e.id}:${e.title}:${e.year}').join(';')}';
    if (sig == _heroTmdbSig) return;
    // Key 或源/站点变化时清空内存补齐结果，否则 containsKey 会一直跳过，
    // 必须重启才会看到新评分或正确来源的数据。
    final keySig = '$apiKey|$traktClientId|$mdblistApiKey|$_askedId|$_askedSite';
    if (keySig != _heroTmdbKeySig) {
      _heroTmdb.clear();
      _heroTmdbKeySig = keySig;
    }
    _heroTmdbSig = sig;
    final validKeys = {
      for (final item in hero) _heroEnrichKey(item, _askedId, _askedSite),
    };
    _heroTmdb.removeWhere((key, _) => !validKeys.contains(key));
    if (candidates.isEmpty) return;
    unawaited(
      _enrichHeroTmdb(
        apiKey,
        traktClientId,
        mdblistApiKey,
        sig,
        _askedId,
        _askedSite,
        candidates,
      ),
    );
  }

  Future<void> _enrichHeroTmdb(
    String apiKey,
    String traktClientId,
    String mdblistApiKey,
    String sig,
    String? askedId,
    String? askedSite,
    List<MediaItem> items,
  ) async {
    // 回调可能跨过切源才恢复：源身份在发起时捕获，不能用当前的 _askedId /
    // _askedSite 算 key——_syncFeed 改完状态、下一帧 build 更新 _heroTmdbSig
    // 之前的窗口里，旧源条目会以新源身份写进缓存。
    bool stale() =>
        !mounted ||
        _heroTmdbSig != sig ||
        _askedId != askedId ||
        _askedSite != askedSite;
    for (final item in items) {
      if (stale()) return;
      final key = _heroEnrichKey(item, askedId, askedSite);
      if (_heroTmdb.containsKey(key)) {
        continue;
      }
      final latest = item.latest ?? '';
      final preferTv = item.episodes.length > 1 ||
              latest.contains('集') ||
              latest.contains('更新')
          ? true
          : null;
      try {
        var enriched = item;
        TmdbDetail? detail;
        if (apiKey.isNotEmpty) {
          detail = await TmdbService.scrape(
            apiKey,
            title: item.title,
            year: item.year,
            preferTv: preferTv,
          );
          if (detail != null) {
            enriched = enriched.withTmdbMeta(detail.toMetaMap());
          }
        }
        // TMDB 匹配出的英文原名交给 Trakt 检索，中文片名在 Trakt 上查不到。
        final rated = await RatingsService.instance.lookup(
          item.title,
          year: item.year,
          originalTitle: detail?.originalTitle,
          traktClientId: traktClientId,
          mdblistApiKey: mdblistApiKey,
          tmdbId: detail?.id,
          tmdbKind: detail?.kind,
        );
        if (rated.isNotEmpty) enriched = enriched.withRatings(rated);
        if (stale()) return;
        if (enriched != item) {
          setState(() => _heroTmdb[key] = enriched);
        }
      } on Object {
        // 单条匹配或网络失败静默跳过，轮播继续展示源信息。
      }
    }
  }

  Future<void> _loadFeed(AppStore store, String id, String? site) async {
    if (store.hasMount) {
      final items = await store.mountLibrary(limit: 30);
      if (!_current(id, site)) return;
      final sections = items.isEmpty
          ? const <HomeSection>[]
          : [HomeSection(title: '影片库', items: items)];
      store.homeFeed.put(
        HomeFeedCache.keyOf(id, site),
        sections: sections,
        siteName: _sourceNameOf(store),
      );
      setState(() {
        _sections = sections;
        _feedLoading = false;
      });
      return;
    }

    // With nothing cached the page sits on a spinner; script hosts answer
    // categories one at a time, so show each rail as it lands instead of
    // hiding the whole page until the slowest category finishes. Cached rails
    // stay untouched until the refresher returns -- painting a partial batch
    // over them would make the page blink down and back up.
    final progressive = _sections == null;
    void Function(List<HomeSection>)? onProgress;
    if (progressive) {
      onProgress = (sections) {
        if (!_current(id, site) || sections.isEmpty) return;
        setState(() {
          _sections = sections;
          _feedError = null;
          _refreshError = null;
          _failed = false;
          _feedComplete = false;
        });
      };
    }

    // A live list has channels instead of sites; the other two real runtimes
    // answer with VOD rails. All three return null when the source is not theirs.
    final feed = store.hasLiveHome
        ? await store.liveCatalogue()
        : store.hasCmsHome
        ? await store.cmsCatalogue()
        : store.hasScriptHome
        ? await store.scriptCatalogue(onProgress: onProgress)
        : await store.spiderCatalogue();
    if (!_current(id, site)) return;
    // 上次即使答过，也可能是空片单（_sections = []）：那不算「有可读内容
    // 可以保留」，否则这次刷新失败会被误报成「这里空空如也」，把故障藏起来。
    final hadContent = _sections?.isNotEmpty == true;
    if (feed == null || !feed.ok) {
      final reason = feed?.error ?? '源没有返回片单';
      setState(() {
        _feedError = reason;
        // 有上次片单时保留可读内容，但把这次刷新的失败原因放进顶部轻提示，
        // 不再静默吞掉错误；没有可读片单时才整页显示原版「加载失败」。
        if (!hadContent) {
          _failed = true;
          _refreshError = null;
          // 整页失败态会换掉原来的滚动视图，重置顶部状态让滚轮刷新仍可用。
          _atTop = true;
          _wheelRefreshAccum = 0;
          _wheelRefreshLocked = false;
        } else {
          _refreshError = reason;
        }
        _feedLoading = false;
      });
      return;
    }
    // The source answered, just with no categories this time. Keep the rails
    // it gave us last time instead of replacing them with an empty page and
    // crying failure -- the original stays quiet for such sources, and the
    // 「重试」 banner was firing on every revisit for config panels.
    if (feed.sections.isEmpty &&
        feed.note != null &&
        _sections?.isNotEmpty == true) {
      setState(() {
        _feedError = feed.note;
        _feedComplete = true;
        _feedLoading = false;
      });
      return;
    }
    final siteName = feed.siteName;
    store.homeFeed.put(
      HomeFeedCache.keyOf(id, site),
      sections: feed.sections,
      siteName: siteName,
    );
    setState(() {
      _sections = feed.sections;
      _feedSite = siteName.isEmpty ? _feedSite : siteName;
      _feedError = feed.error ?? feed.note;
      _refreshError = null;
      // Only script sources hold a category cursor; every other source already
      // answered in full, so there is nothing left to append.
      _feedComplete = !store.hasScriptHome || !store.scriptFeedHasMore;
      _feedLoading = false;
    });
    // The first batch is on screen: if it did not fill the window, the wait for
    // a scroll gesture that can never happen starts here.
    _pullWhileShort(store, id);
  }

  /// Appends the next batch of categories when the page reaches the bottom.
  /// Only script sources paginate; the guard keeps a single in-flight fetch so
  /// a fling cannot stack duplicate requests on the serial JNI worker.
  Future<void> _loadMore(AppStore store) async {
    if (_loadingMore || _feedLoading || _feedComplete || !store.hasScriptHome) {
      return;
    }
    final id = _askedId;
    final site = _askedSite;
    final base = _sections;
    setState(() => _loadingMore = true);
    var keepPulling = false;
    try {
      final more = await store.scriptCatalogueMore(
        onProgress: (sections) {
          if (id == null || !_current(id, site)) return;
          setState(() => _sections = sections);
        },
      );
      // A source switch while this was in flight makes the batch someone
      // else's rails. Appending them would mix two catalogues on the new page
      // and then cache the mixture under the new source's key.
      if (id == null || !_current(id, site)) return;
      if (more == null) {
        setState(() {
          _sections = base ?? const <HomeSection>[];
          _feedComplete = true;
        });
        return;
      }
      if (more.sections.isEmpty) {
        // A batch of empty categories is not the end while categories remain,
        // but a batch that stalled (timeout / budget spent) must not keep
        // auto-pulling into a slow source: a gesture can ask again.
        setState(() {
          _sections = base ?? const <HomeSection>[];
          _feedComplete = !store.scriptFeedHasMore;
        });
        keepPulling = !store.scriptFeedStalled && store.scriptFeedHasMore;
        return;
      }
      keepPulling = true;
      // [onProgress] may already have merged this batch into the page; build
      // the final list from the pre-batch snapshot so its rails land once.
      final merged = [...?base, ...more.sections];
      store.homeFeed.put(
        HomeFeedCache.keyOf(id, site),
        sections: merged,
        siteName: _feedSite,
      );
      setState(() {
        _sections = merged;
        _feedComplete = !store.scriptFeedHasMore;
      });
    } finally {
      if (mounted) setState(() => _loadingMore = false);
      if (keepPulling) _pullWhileShort(store, id);
    }
  }

  /// A page shorter than the window cannot be scrolled, so there is no
  /// `ScrollEndNotification` to ask for the next batch and the categories after
  /// the first batch stay unreachable -- the case for a source whose first
  /// batch mostly came back empty, or one with a single short rail. After every
  /// paint that can change the page height, look at the view: while it has
  /// nothing to scroll, keep pulling. [id] is the source the paint belongs to,
  /// so a stale paint cannot drive the page that replaced it.
  void _pullWhileShort(AppStore store, String? id) {
    if (id == null || widget.inlineContent != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_railScroll.hasClients) return;
      if (_askedId != id) return;
      if (_railScroll.position.maxScrollExtent > 0) return;
      _loadMore(store);
    });
  }

  /// The active source's name, for the notices that name who did not answer.
  String _sourceNameOf(AppStore store) =>
      store.currentSource?.name ?? '当前来源';

  /// The runtime is a setup step, not a source failure. The button already
  /// says 去安装 Node.js, so take the user straight to the settings sub-page
  /// that holds the install row (now 第三方环境插件配置); stopping at 设置 root
  /// made the guide look broken and left the user hunting for the entry.
  void _openNodeInstall(BuildContext context) {
    LcbNavScope.openOf(
      context,
      LcbPage.settings,
      settingsSub: lcbThirdPartyEnvSub,
    );
  }

  /// Re-asks the active source for its rails, after a failure or a pull-to-refresh.
  Future<void> _retry(AppStore store) async {
    // 下拉手势、滚轮与「重试」按钮可能在同一帧触发，串行化避免并发重复请求。
    if (_retrying || _feedLoading) return;
    final id = _askedId;
    if (id == null) return;
    final site = _askedSite;
    _retrying = true;
    if (mounted) {
      setState(() {
        _failed = false;
        _feedError = null;
        _refreshError = null;
        _feedLoading = true;
        // Rails already on screen stay up while the retry runs: blanking them
        // would trade a readable page for a spinner the user just complained about.
        if (_sections == null) _feedSite = '';
        _atTop = true;
        _wheelRefreshAccum = 0;
      });
    }
    try {
      await _loadFeed(store, id, site);
    } finally {
      _retrying = false;
    }
  }

  /// 原版首页带下拉刷新，失败页也提示「或下拉刷新再试一次」。整个首页共用
  /// 一个明确下拉容器，任何状态都能下拉重取片单；只接根滚动，避免嵌套
  /// 横向 rail 误触发。
  Widget _withPullRefresh(
    AppStore store,
    Widget child, {
    ScrollController? controller,
    bool scrollbars = true,
  }) {
    final config = ScrollConfiguration.of(context);
    return Listener(
      // 桌面端鼠标滚轮没有 overscroll 通知：补一段「到顶后连续向上滚满三格」
      // 才算明确下拉；中途停顿、向下滚过或刷新过都要重新累计。
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        if (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) {
          return;
        }
        final dy = event.scrollDelta.dy;
        if (dy >= 0 || !_atTop) {
          _wheelRefreshAccum = 0;
          if (dy > 0) _wheelRefreshLocked = false;
          return;
        }
        final sinceLast = event.timeStamp - _wheelRefreshLastAt;
        // 一次连续向上滚只刷新一次；但刷新后若停顿超过窗口再向上滚，
        // 应视为新的下拉手势，避免停在顶部时无法再次刷新。
        if (_wheelRefreshLocked) {
          if (sinceLast <= _kWheelRefreshWindow) {
            _wheelRefreshLastAt = event.timeStamp;
            return;
          }
          _wheelRefreshLocked = false;
        }
        if (_wheelRefreshAccum > 0 && sinceLast > _kWheelRefreshWindow) {
          _wheelRefreshAccum = 0;
        }
        _wheelRefreshLastAt = event.timeStamp;
        _wheelRefreshAccum += -dy;
        if (_wheelRefreshAccum >= _kWheelRefreshDistance &&
            !_feedLoading &&
            !_retrying) {
          _wheelRefreshAccum = 0;
          _wheelRefreshLocked = true;
          _retry(store);
        }
      },
      child: ExplicitPullRefresh(
        key: const ValueKey('home-pull-refresh'),
        onRefresh: () => _retry(store),
        color: LcbColors.primaryDim,
        backgroundColor: LcbColors.surface,
        strokeWidth: 3,
        displacement: 48,
        notificationPredicate: (notification) => notification.depth == 0,
        child: ScrollConfiguration(
          behavior: config.copyWith(
            scrollbars: scrollbars,
            // Flutter 桌面端 dragDevices 默认只有触控/触控板，鼠标按住往下拖
            // 不会滚动也不会触发下拉刷新；显式放开鼠标拖动。
            dragDevices: {...config.dragDevices, PointerDeviceKind.mouse},
          ),
          child: SingleChildScrollView(
            controller: controller,
            physics: const AlwaysScrollableScrollPhysics(),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    // 原版 1.1.9「首页 TMDB 数据」：默认显示 TMDB 推荐，点击后搜索播放资源。
    // 关掉后立即回到源首页，不改变已有的片单与分类状态。
    if (widget.inlineContent == null && store.tmdbHomeEnabled) {
      final apiKey = store.settings.tmdbApiKey.trim();
      return _TmdbHomeView(
        key: ValueKey(
          'tmdb-home|$apiKey|${TmdbConfig.apiBase}|${store.settings.language}',
        ),
        apiKey: apiKey,
        bannerEnabled: store.settings.homeBannerEnabled,
        adaptiveColor: store.settings.adaptiveColor,
        onSearchTitle: widget.onSearchTitle,
      );
    }
    _ensureFeedTarget(store);
    final continueWatching = store.continueWatching;
    final answered = _sections;
    // Every row here is an answer from the active source. While it is being
    // fetched the page holds its shape with a spinner and says nothing else;
    // when it fails or comes back empty the page says that too. There is no
    // fixture fallback, so nothing on this screen can be mistaken for content
    // the source does not actually have.
    final asked = _askedId != null;
    final sections = answered ?? const <HomeSection>[];
    final hero = answered == null
        ? const <MediaItem>[]
        : CatalogueFeed.heroOf(answered)
            .map(
              (item) =>
                  _heroTmdb[_heroEnrichKey(item, _askedId, _askedSite)] ?? item,
            )
            .toList();
    // 在当前帧直接触发补齐：addPostFrameCallback 会闭包捕获旧帧的 hero，
    // 切源后回调才执行时会拿旧源条目写进新源缓存，导致同 id 串数据。
    if (hero.isNotEmpty) _syncHeroTmdb(store, hero);
    final loading = asked && answered == null && !_failed;
    // The original spins one big indicator in the middle of the page while
    // the first page is in flight. Keep that the only thing on screen instead
    // of a small spinner parked inside the hero's old footprint up top.
    if (loading) {
      return LayoutBuilder(
        builder: (context, constraints) => _withPullRefresh(
          store,
          SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child:
                  _HeroPlaceholder(wheelchair: store.settings.wheelchairLoading),
            ),
          ),
          scrollbars: false,
        ),
      );
    }
    // No source at all: give the empty state the whole page to centre in,
    // like the resources page does, while keeping the category bar on top.
    if (!asked && widget.inlineContent == null) {
      return LayoutBuilder(
        builder: (context, constraints) => _withPullRefresh(
          store,
          SizedBox(
            height: constraints.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.browseBar != null) widget.browseBar!,
                Expanded(
                  child: Center(
                    child: HomeNotice(
                      icon: CupertinoIcons.tray_2,
                      title: '还没有资源',
                      subtitle: '先到“资源”里添加一个 Emby 服务器或 TVBox 影视源。',
                      onPrimaryAction: () =>
                          LcbNavScope.openOf(context, LcbPage.resources),
                    ),
                  ),
                ),
              ],
            ),
          ),
          scrollbars: false,
        ),
      );
    }
    // 原版电脑端与安卓端在源加载失败时都会居中显示「加载失败 + 具体原因
    // + 重试」，不再把普通站点故障静默屏蔽；运行环境缺失额外给安装入口。
    final showFailure = _failed && widget.inlineContent == null;
    if (showFailure) {
      return LayoutBuilder(
        builder: (context, constraints) => _withPullRefresh(
          store,
          SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: homeFailureNotice(
                  error: _feedError,
                  mounted: _mount,
                  onInstall: () => _openNodeInstall(context),
                  onRetry: () => _retry(store),
                  onPickSite: () => showSourceSwitchDialog(
                    context,
                    initialTab: SourceSwitchTab.platform,
                  ),
                ),
              ),
            ),
          ),
          scrollbars: false,
        ),
      );
    }
    // 站点答了但一条推荐都没有：原版显示「这里空空如也」并引导换站点，
    // 即使有「继续观看」历史也以空态为主，不留下只有一栏历史的半页空白。
    // 挂载影片库沿用自己那句更具体的说明。
    final showEmpty = answered != null &&
        answered.isEmpty &&
        widget.inlineContent == null &&
        !_mount;
    if (showEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => _withPullRefresh(
          store,
          SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child: homeFailureNotice(
                error: null,
                mounted: false,
                onInstall: () => _openNodeInstall(context),
                onRetry: () => _retry(store),
                onPickSite: () => showSourceSwitchDialog(
                  context,
                  initialTab: SourceSwitchTab.platform,
                ),
              ),
            ),
          ),
          scrollbars: false,
        ),
      );
    }
    // The end-of-feed note replaces the page's old bottom breathing room
    // instead of stacking underneath it. Otherwise the 44px that used to sit
    // before the screen edge lands between the last poster row and the note.
    final showFooter =
        store.hasScriptHome && answered != null && answered.isNotEmpty;
    // One source of truth for the gap between sections. The end-of-feed note
    // is laid out as if it were just another section, so it uses this same
    // gap instead of a hand-picked number that drifts when sections change.
    const sectionGap = 35.0;

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) {
          _atTop = notification.metrics.pixels <= 1;
          // 离开顶部就算新一轮：向下滚过之后滚轮可以再次累计刷新手势。
          if (!_atTop) _wheelRefreshLocked = false;
        }
        if (notification is ScrollEndNotification &&
            notification.metrics.extentAfter < 200) {
          _loadMore(store);
        }
        return false;
      },
      child: _withPullRefresh(
        store,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_refreshError != null &&
                answered != null &&
                answered.isNotEmpty &&
                widget.inlineContent == null)
              _RefreshFailureBanner(
                message: _failureReason(_refreshError!),
                onRetry: () => _retry(store),
                onDismiss: () => setState(() => _refreshError = null),
              ),
            if (hero.isNotEmpty && store.settings.homeBannerEnabled)
              HeroBanner(
                items: hero,
                adaptiveColor: store.settings.adaptiveColor,
              ),
            // 1.1.9 puts the category row directly under the banner, not above
            // it. When a category is picked the normal rails give way to the
            // grid; the banner stays either way.
            if (widget.browseBar != null) widget.browseBar!,
            if (widget.inlineContent != null)
              widget.inlineContent!
            else if (!asked)
              HomeNotice(
                icon: CupertinoIcons.tray_2,
                title: '还没有资源',
                subtitle: '先到“资源”里添加一个 Emby 服务器或 TVBox 影视源。',
                onPrimaryAction: () =>
                    LcbNavScope.openOf(context, LcbPage.resources),
              )
            // 普通站点「源答了但没片单」已在上方居中显示「这里空空如也」；
            // 这里只处理挂载源（用户自己加的影片库），给它一句更具体的说明。
            else if (answered != null && answered.isEmpty && _mount)
              _EmptyCatalogue(siteName: _sourceNameOf(store)),
            LayoutBuilder(
              builder: (context, constraints) {
                final contentWidth = constraints.maxWidth;
                final phone = shellUsesBottomNav(contentWidth);
                final pad = LcbMetrics.pagePaddingFor(contentWidth);
                final railGap = phone ? 12.0 : LcbMetrics.posterGap;
                final landscapeWidth = LandscapeCard.widthFor(contentWidth);
                final landscapeHeight = landscapeWidth * 9 / 16;
                final posterWidth = HomePage.posterWidthFor(contentWidth);

                // The rails bleed all the way to the window edge: only the
                // section headers sit inside the 40px page gutter, the lists
                // carry that gutter as their own leading padding so the last
                // cover stays visible under the right edge.
                return Padding(
                  // 手机端轮播图自带底部渐变和指示点，紧接的 17+35 会叠成
                  // 52px 空白；把第一段的顶部间距收窄，桌面端保持原样。
                  padding: EdgeInsets.only(
                    top: phone ? 4 : 17,
                    // With the end-of-feed note showing, keep the bottom
                    // clearance below the note, not between the last rail
                    // and it. Other sources still need the old clearance.
                    bottom: showFooter ? 0 : 44,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 继续观看 only renders when there is watch history;
                      // the original hides the whole rail when it is empty.
                      if (continueWatching.isNotEmpty) ...[
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: pad),
                          child: SectionHeader(
                            title: '继续观看',
                            // 原版这一行通向「我的 → 历史」，不是一个死按钮。
                            onMore: () {
                              store.setMineTab(lcbMineTabHistory);
                              LcbNavScope.openOf(context, LcbPage.mine);
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        LcbRail(
                          height: landscapeHeight + 9 + 20 + 4 + 16,
                          artHeight: landscapeHeight,
                          cardWidth: landscapeWidth,
                          gap: railGap,
                          leading: pad,
                          itemCount: continueWatching.length,
                          itemBuilder: (_, i) {
                            final c = continueWatching[i];
                            return LandscapeCard(
                              item: c.media,
                              episodeLabel: c.episodeLabel,
                              positionLabel: c.positionLabel,
                              progress: c.progress,
                              width: landscapeWidth,
                              // 卡片上写的是第39集，点进去就该停在第39集；
                              // 以前一律落到第1集，和卡片自己说的对不上。
                              onTap: () => LcbDetailScope.openOf(
                                context,
                                c.media,
                                episodeIndex: c.episodeIndex,
                              ),
                            );
                          },
                        ),
                      ],
                      for (var si = 0; si < sections.length; si++) ...[
                        // 手机端第一段紧跟轮播图，不需要再留 35px 的分隔带；
                        // 后续片单之间仍按 35px 分节。
                        SizedBox(
                          height:
                              phone && si == 0 && continueWatching.isEmpty
                                  ? 8
                                  : sectionGap,
                        ),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: pad),
                          child: SectionHeader(
                            title: sections[si].title,
                            // 影院库（挂载）这类不是站点分类，没有 id 就不该
                            // 假装点得进去；直播分组虽然没有站点分类，频道
                            // 却已经随首页拿到了，可以把整组铺成网格。
                            onMore: sections[si].typeId != null
                                ? () => LcbGridScope.openOf(
                                    context,
                                    sections[si].title,
                                    sections[si].typeId,
                                  )
                                : store.hasLiveHome
                                ? () => LcbGridScope.openLocalOf(
                                    context,
                                    sections[si].title,
                                    sections[si].items,
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(height: 17),
                        Builder(builder: (_) {
                          // 直播分组用原版的横向台标卡，影视仍是 2:3 海报；
                          // 一个分组里全是直播或全是点播，按第一条判定即可。
                          final firstItem = sections[si].items.isEmpty
                              ? null
                              : sections[si].items.first;
                          final live = firstItem != null && isLiveCard(firstItem);
                          final artHeight = live
                              ? LiveCard.artHeightFor(posterWidth)
                              : posterWidth * 1.5;
                          return LcbRail(
                            height: live
                                ? liveRailHeight(posterWidth)
                                : posterWidth * 1.5 + 10 + 20,
                            artHeight: artHeight,
                            cardWidth: posterWidth,
                            gap: railGap,
                            leading: pad,
                            itemCount: sections[si].items.length,
                            itemBuilder: (_, i) {
                              final item = sections[si].items[i];
                              if (live) {
                                return LiveCard(
                                  item: item,
                                  width: posterWidth,
                                  // 直播没有详情页的意义（没有剧集/选集），
                                  // 点卡片直接起播；item 自带 playLines，
                                  // _playItem 不会再走一次详情补拉。
                                  onTap: () =>
                                      LcbPlayScope.playOf(context, item),
                                );
                              }
                              return PosterCard(
                                item: item,
                                width: posterWidth,
                                onTap: () =>
                                    LcbDetailScope.openOf(context, item),
                              );
                            },
                          );
                        }),
                      ],
                    ],
                  ),
                );
              },
            ),
            // Script sources load categories in batches on scroll. Centered so
            // it reads as the end of the feed rather than a stray row;
            // only script sources show it, and only once rails are on screen.
            if (showFooter)
              SizedBox(
                width: double.infinity,
                child: Padding(
                  // Same gap the sections use, so the note reads as one more
                  // section. The page's bottom clearance lives below it.
                  padding: const EdgeInsets.fromLTRB(0, sectionGap, 0, 44),
                  child: (_loadingMore || (_feedLoading && !_feedComplete))
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: LcbColors.primaryDim,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text('正在加载更多…',
                                style: TextStyle(
                                    fontSize: LcbType.body,
                                    color: LcbColors.textSecondary)),
                          ],
                        )
                      : _feedComplete
                          ? Text(
                              '已经到底了',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: LcbType.body,
                                  color: LcbColors.textTertiary),
                            )
                          : const SizedBox(height: 0),
                ),
              ),
          ],
        ),
        controller: _railScroll,
      ),
    );
  }
}

/// The line above cached rails when this round's refresh failed: the page keeps
/// showing what the source said last time, and says exactly that instead of
/// either pretending the fetch worked or throwing the page away.
/// Builds the home page's failure notice. Kept as a pure helper so the rule
/// that an unsupported architecture gets no install shortcut is testable
/// against the exact widget the page renders.
HomeNotice homeFailureNotice({
  required String? error,
  required bool mounted,
  required VoidCallback onInstall,
  required VoidCallback onRetry,
  required VoidCallback onPickSite,
}) {
  final nodeIssue = isNodeSetupError(error);
  final installable = canInstallNode(error);
  // 「站点没答上来」和「站点答了但没片单」是两件事，不能共用一句文案：
  // 前者的补救是重试/换网络，把它说成「这个站点没有推荐内容」会让人一直去
  // 换站点，把真正的故障藏起来。这里按有没有失败原因分成两类。
  final reason = (error ?? '').trim();
  final failed = reason.isNotEmpty;
  return HomeNotice(
    icon: failed
        ? CupertinoIcons.wifi_exclamationmark
        : CupertinoIcons.film,
    title: nodeIssue ? '猫源还不能工作' : (failed ? '加载失败' : '这里空空如也'),
    subtitle: nodeIssue
        ? (failed ? reason : '宿主请求超时，可能平台暂时不可用。')
        : failed
            ? _failureReason(reason)
            : SourceCatalogue.noContent,
    // An unsupported ABI has nothing to download. Keep only the plain
    // statement above: no path hint and no button that can never work.
    hint: installable
        ? '到「设置 → 第三方环境插件配置 → Node.js 运行环境」安装一次，猫源就能用了。'
        : null,
    onInstallNode: installable ? onInstall : null,
    // 原版失败态只给「重试」；空态才给「选择站点」。运行环境可安装时
    // 「重试」退成次级按钮，不支持的架构则连重试一起去掉。
    onRetry: nodeIssue
        ? (installable ? onRetry : null)
        : (failed ? onRetry : null),
    onPickSite: !nodeIssue && !failed && !mounted ? onPickSite : null,
  );
}

/// 数据层的失败串为了诊断带着「首页加载失败：」前缀，而页面的标题已经说了
/// 「加载失败」，正文只留原因本身，否则一句话里会出现两次「加载失败」。
String _failureReason(String error) {
  const prefix = '首页加载失败：';
  return error.startsWith(prefix) ? error.substring(prefix.length) : error;
}

/// 原版首页的空态/错误态：居中无卡片，灰图标 + 粗体标题 + 灰色原因 +
/// 主题色圆角矩形按钮。之前做成带边框的卡片会把原因压得不起眼、也与原版不符。
class HomeNotice extends StatelessWidget {
  const HomeNotice({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.hint,
    this.onRetry,
    this.onPickSite,
    this.onInstallNode,
    this.onPrimaryAction,
    this.primaryActionLabel = '去添加',
    this.pickSiteLabel = '选择站点',
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? hint;
  final VoidCallback? onRetry;
  final VoidCallback? onInstallNode;

  /// The filled call-to-action used by the no-source state, matching the
  /// original's 「去添加」 button. Kept separate from the quiet text buttons
  /// so only the actionable empty state shouts at the user.
  final VoidCallback? onPrimaryAction;
  final String primaryActionLabel;

  /// Opens the site chip's picker. This is the remedy the empty state names,
  /// so it sits right under the sentence instead of only in the header.
  final VoidCallback? onPickSite;
  final String pickSiteLabel;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 600;
    final actions = <Widget>[];
    if (onPrimaryAction != null) {
      actions.add(
        _NoticeAction(
          label: primaryActionLabel,
          onTap: onPrimaryAction!,
          primary: true,
        ),
      );
    } else if (onInstallNode != null) {
      actions.add(
        _NoticeAction(
          label: '去安装 Node.js',
          onTap: onInstallNode!,
          primary: true,
        ),
      );
    } else if (onRetry != null) {
      actions.add(
        _NoticeAction(label: '重试', onTap: onRetry!, primary: true),
      );
    }
    // 「重试」已有更重要的主动作（如安装运行环境）时退成次级按钮，
    // 避免同一排出现两个同样的主按钮。
    if (onRetry != null && (onPrimaryAction != null || onInstallNode != null)) {
      actions.add(
        _NoticeAction(label: '重试', onTap: onRetry!, primary: false),
      );
    }
    if (onPickSite != null) {
      actions.add(
        _NoticeAction(
          label: pickSiteLabel,
          onTap: onPickSite!,
          primary: actions.isEmpty,
        ),
      );
    }

    return Center(
      key: const ValueKey('home-notice-card'),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: phone ? 20 : 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: phone ? 52 : 48,
                color: LcbColors.textTertiary,
              ),
              SizedBox(height: phone ? 16 : 20),
              LText(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: LcbText.body,
                  fontSize: phone ? 20 : 22,
                  fontWeight: FontWeight.w700,
                  color: LcbColors.text,
                ),
              ),
              const SizedBox(height: 10),
              LText(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: LcbType.title,
                  height: 1.55,
                  color: LcbColors.textSecondary,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 14),
                LText(
                  hint!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: LcbType.bodyLarge,
                    height: 1.5,
                    color: LcbColors.textTertiary,
                  ),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 26),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 空态/错误态按钮：高 50、宽约 180，圆角矩形（r12），主题紫实心 + 白字；
/// 次级按钮用淡紫底承接，与弹框按钮体系一致。
class _NoticeAction extends StatelessWidget {
  const _NoticeAction({
    required this.label,
    required this.onTap,
    required this.primary,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final background =
        primary ? LcbColors.primaryDim : LcbColors.primaryContainer;
    final foreground = primary ? Colors.white : LcbColors.primaryDim;
    return SizedBox(
      height: 50,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          padding: const EdgeInsets.symmetric(horizontal: 28),
          minimumSize: const Size(180, 50),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ).copyWith(
          // 首页空态「去添加」是电视遥控进入添加源流程的第一步，焦点框不能省。
          shape: WidgetStateProperty.resolveWith((states) {
            final focused = states.contains(WidgetState.focused);
            return RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(LcbRadius.card),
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
            return null;
          }),
        ),
        child: LText(
          label,
          style: TextStyle(
            fontSize: LcbType.title,
            fontWeight: FontWeight.w700,
            color: foreground,
          ),
        ),
      ),
    );
  }
}

/// The hero's footprint while a source's first page is in flight, so the rails
/// below do not jump up and then get pushed back down.
class _HeroPlaceholder extends StatefulWidget {
  const _HeroPlaceholder({required this.wheelchair});

  /// 1.1.9「轮椅加载动画」：开时首页取片单显示旋转轮椅，关时用普通转圈。
  final bool wheelchair;

  @override
  State<_HeroPlaceholder> createState() => _HeroPlaceholderState();
}

class _HeroPlaceholderState extends State<_HeroPlaceholder>
    with SingleTickerProviderStateMixin {
  // 只在需要轮椅动画时创建。late 懒初始化会在 build 前就被 dispose 时
  // 于 dispose() 里首次创建 ticker，此时 element 已失效，hot restart 会抛
  // “Looking up a deactivated widget's ancestor is unsafe”。
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.wheelchair) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1100),
      )..repeat();
    }
  }

  @override
  void didUpdateWidget(_HeroPlaceholder old) {
    super.didUpdateWidget(old);
    if (widget.wheelchair == old.wheelchair) return;
    // 设置里中途切换轮椅动画：按需创建/回收，保持与当前开关一致。
    if (widget.wheelchair && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1100),
      )..repeat();
    } else if (!widget.wheelchair) {
      _controller?.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The page wraps this in a Center, so the footprint no longer needs to
    // impersonate the hero's height -- just one clearly visible spinner.
    const size = 56.0;
    return SizedBox(
      width: size,
      height: size,
      child: widget.wheelchair && _controller != null
          ? RotationTransition(
              turns: _controller!,
              child: Icon(
                Icons.accessible,
                size: size,
                color: LcbColors.primary,
              ),
            )
          : CircularProgressIndicator(
              strokeWidth: 3.2,
              color: LcbColors.primary,
            ),
    );
  }
}

/// Shown when the site answered but had nothing to put on the home screen.
///
/// Names the site instead of the whole source -- the site is what the user just
/// picked, and the sentence under it is the original's own advice: pick another
/// one. Nothing here suggests the app is broken when a single site is dry.
/// A mounted library the user added but that holds no videos yet. Spider and
/// script sources that answered with no rails stay silent like 1.1.9, so this
/// notice is mount-only and deliberately has no switch-site button.
class _EmptyCatalogue extends StatelessWidget {
  const _EmptyCatalogue({required this.siteName});

  final String siteName;

  @override
  Widget build(BuildContext context) {
    final name = siteName.isEmpty ? '这个平台' : siteName;
    return SizedBox(
      height: 260,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$name 的影片库里还没有内容',
              style: TextStyle(
                fontSize: LcbType.subtitle,
                color: LcbColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在服务器上添加电影或剧集后，重新选择一次这个源即可刷新',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                color: LcbColors.textSecondary.withValues(alpha: 0.75),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 刷新失败但上次片单仍在屏幕上时的轻量横幅：既保留可读内容，也让故障可见。
class _RefreshFailureBanner extends StatelessWidget {
  const _RefreshFailureBanner({
    required this.message,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final pad = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 12, pad, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.control),
        ),
        child: Row(
          children: [
            Icon(
              CupertinoIcons.wifi_exclamationmark,
              size: 18,
              color: LcbColors.sysRed,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LText(
                '加载失败：$message',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.body,
                  color: LcbColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ClickGestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRetry,
              child: LText(
                '重试',
                style: TextStyle(
                  fontSize: LcbType.body,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.primaryDim,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: '关闭提示',
              button: true,
              child: ClickGestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: Icon(
                  CupertinoIcons.xmark,
                  size: 16,
                  color: LcbColors.dialogQuiet,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 首页 TMDB 数据
// ---------------------------------------------------------------------------

/// 首页的 TMDB 推荐视图：真片单来自 TMDB（热门电影 / 热门剧集），点一张卡
/// 按片名去搜索播放资源，不进入没有播放线路的 TMDB 空详情。Key 未填或加载
/// 失败都如实说明，不拿假片单充数。
class _TmdbHomeView extends StatefulWidget {
  const _TmdbHomeView({
    super.key,
    required this.apiKey,
    required this.bannerEnabled,
    required this.adaptiveColor,
    this.onSearchTitle,
  });

  final String apiKey;
  final bool bannerEnabled;
  final bool adaptiveColor;
  final ValueChanged<String>? onSearchTitle;

  @override
  State<_TmdbHomeView> createState() => _TmdbHomeViewState();
}

class _TmdbHomeViewState extends State<_TmdbHomeView> {
  List<MediaItem> _movies = const [];
  List<MediaItem> _shows = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.apiKey.isEmpty) {
      setState(() {
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pages = await Future.wait([
        TmdbService.trending(widget.apiKey, kind: 'movie'),
        TmdbService.trending(widget.apiKey, kind: 'tv'),
      ]);
      if (!mounted) return;
      setState(() {
        _movies = pages[0];
        _shows = pages[1];
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'TMDB 推荐加载失败，请检查 Key、接口或网络';
      });
    }
  }

  void _search(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final cb = widget.onSearchTitle;
    if (cb != null) {
      cb(trimmed);
      return;
    }
    final scope = context
        .dependOnInheritedWidgetOfExactType<LcbSearchScope>();
    final search = scope?.notifier;
    if (search == null) return;
    search.open();
    search.text.text = trimmed;
    search.setQuery(trimmed);
    search.submit();
  }

  List<MediaItem> get _heroItems {
    final merged = <MediaItem>[..._movies.take(4), ..._shows.take(4)];
    return merged.take(6).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.apiKey.isEmpty) {
      return Center(
        child: HomeNotice(
          icon: CupertinoIcons.tray_2,
          title: '还没有配置 TMDB',
          subtitle: '请在 设置 › 账号管理 › TMDB 配置 API Key，首页就能显示 TMDB 推荐。',
          onPrimaryAction: () =>
              LcbNavScope.openOf(context, LcbPage.settings),
          primaryActionLabel: '去设置',
        ),
      );
    }
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.6),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: HomeNotice(
          icon: CupertinoIcons.exclamationmark_triangle,
          title: 'TMDB 推荐加载失败',
          subtitle: _error!,
          onRetry: _load,
        ),
      );
    }
    final movies = _movies;
    final shows = _shows;
    if (movies.isEmpty && shows.isEmpty) {
      return Center(
        child: HomeNotice(
          icon: CupertinoIcons.tray_2,
          title: 'TMDB 暂时没有推荐内容',
          subtitle: '稍后再试，或检查 TMDB 接口与网络。',
          onRetry: _load,
        ),
      );
    }
    final hero = _heroItems;
    final pad = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
    final posterWidth = HomePage.posterWidthFor(
      MediaQuery.sizeOf(context).width,
    );
    const railGap = LcbMetrics.posterGap;
    const sectionGap = 35.0;

    Widget rail(String title, List<MediaItem> items) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: SectionHeader(title: title),
          ),
          const SizedBox(height: 17),
          LcbRail(
            height: posterWidth * 1.5 + 10 + 20,
            artHeight: posterWidth * 1.5,
            cardWidth: posterWidth,
            gap: railGap,
            leading: pad,
            itemCount: items.length,
            itemBuilder: (_, i) {
              final item = items[i];
              return PosterCard(
                item: item,
                width: posterWidth,
                onTap: () => _search(item.title),
              );
            },
          ),
          const SizedBox(height: sectionGap),
        ],
      );
    }

    return LcbDetailScope(
      open: (item, {int? episodeIndex}) => _search(item.title),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: true),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hero.isNotEmpty && widget.bannerEnabled)
                HeroBanner(items: hero, adaptiveColor: widget.adaptiveColor),
              SizedBox(height: hero.isNotEmpty && widget.bannerEnabled ? 17 : 24),
              rail('TMDB 热门电影', movies),
              rail('TMDB 热门剧集', shows),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }
}
