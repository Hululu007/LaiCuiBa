import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../widgets/comments_dialog.dart';
import '../widgets/detail_action_dialogs.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/ai/title_clean_display.dart';
import '../../services/ratings.dart';
import '../../services/tmdb.dart' show TmdbDetail, TmdbService;
import '../widgets/media_badges.dart';
import '../widgets/pull_refresh.dart' show ExplicitPullRefresh;
import '../widgets/lcb_dialog_shell.dart' show LcbDialogShell;
import '../widgets/remote_dialog_scope.dart' show showRemoteDialog;
import '../widgets/poster_art.dart';
import '../widgets/shell_bottom_nav.dart';
import '../widgets/simple_markdown.dart';
import '../widgets/remote_focusable.dart';
import '../widgets/score_badge.dart';
import '../widgets/tmdb_video_preview.dart';

/// 详情页 — 影片详情（hero + 选集 + 演员阵容 + 分类）。
///
/// Structure and metrics come from the original 1.0.6 TVBox detail page at
/// 1920x1040: a full-bleed blurred backdrop 386 high carrying the 204x306
/// poster and the title block, then the episode grid, the cast rail and the
/// category chips on white. The page is pushed into the content column, so the
/// sidebar stays visible and the shell header swaps in a back arrow.
///
/// 换平台 / 下载 / 追更 / 评论 and the 选集 filters all have real dialogs or
/// honest empty states; 收藏 writes to `flutter.favorites`.
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.item,
    this.episodeIndex,
    this.onPlay,
    this.initialLine = 0,
    this.detailLoading = false,
    this.detailError,
    this.onRetryDetail,
    this.tmdbBackdrop,
    this.tmdbStills = const {},
    this.tmdbTrailerKey,
    this.videoPreview = false,
    this.stillCardsDefault = false,
  });

  final MediaItem item;

  /// Episode the user last watched, used for the 「继续」 button and the
  /// highlighted chip. Null for films and for titles with no history.
  final int? episodeIndex;

  /// Invoked with the episode index the user chose to play (null for films) and
  /// the selected play line. The shell resolves the URL and opens the player;
  /// keeping the resolution there lets it fall back to the source's `play`
  /// action when the detail carries no play URLs.
  final void Function(int? episodeIndex, int lineIndex)? onPlay;

  /// 上次实际能播的线路，由 Shell 从设置/历史解析后传入。
  final int initialLine;

  /// 轻量卡（收藏/历史）进详情时还要补拉一次剧集。这一跳可能很慢或失败，
  /// 用三态替代「海报下方一片空白」：加载中 / 失败可重试 / 确实无剧集。
  final bool detailLoading;
  final String? detailError;

  /// 强制刷新剧集：绕过详情缓存重新向源站拉取。返回的 Future 在刷新真正
  /// 结束时完结，下拉刷新的指示器据此等到数据落定再收回。
  final Future<void> Function()? onRetryDetail;

  /// TMDB 刮削出的横版剧照；为空时详情页背景仍用海报模糊铺底。
  final String? tmdbBackdrop;

  /// 一季分集剧照（episode_number → URL），来自 TMDB `still_path`。
  final Map<int, String> tmdbStills;

  /// TMDB 预告片的 YouTube key，有值时海报上按设置加载静音预览。
  final String? tmdbTrailerKey;

  /// 设置「视频预览优先」：先显示首张海报，再加载静音预览。
  final bool videoPreview;

  /// 设置「选集显示 TMDB 的分集剧照卡片」的默认态；详情页内还可手动切换。
  final bool stillCardsDefault;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  /// Page of the episode grid currently shown (0-based). Opens on the page that
  /// holds the resume episode, matching the original.
  late int _range = _rangeOf(widget.episodeIndex);

  /// Selected play line (线路) index. When the detail carries [MediaItem.playLines],
  /// the episode grid renders that line's episodes; 0 otherwise.
  late int _line = widget.initialLine;
  bool _lineChosen = false;
  bool _originalNames = false;
  bool _descending = false;
  late bool _stillCards = widget.stillCardsDefault && widget.tmdbStills.isNotEmpty;

  static const _rangeSize = 20;

  /// AI 整理后的集名（仅显示用），没开 AI 或没配置时为 null。
  List<String>? _aiEpisodes;
  bool _aiPrimed = false;

  /// 按片名补查到的豆瓣 / Trakt 评分，合并进 [item] 的评分排。
  List<MediaRating>? _extraRatings;
  bool _ratingsPrimed = false;

  /// 根滚动是否停在顶部，由 [_onRootScrollNotification] 维护；
  /// 滚轮触发的下拉刷新只认顶部。
  bool _atTop = true;

  /// 桌面端滚轮到顶后继续向上滚的累计距离：滚轮事件不会发出下拉刷新所需的
  /// OverscrollNotification，单独累计；一格滚轮约 120 像素，必须连续滚满约
  /// 3 格才算明确下拉，避免刚到顶时多滚一点就触发刷新。（对齐首页）
  static const double _kWheelRefreshDistance = 360;

  /// 两次滚轮事件相隔超过这个时长就当作新的手势，累计清零。
  static const Duration _kWheelRefreshWindow = Duration(milliseconds: 350);

  double _wheelRefreshAccum = 0;
  Duration _wheelRefreshLastAt = Duration.zero;

  /// 一次连续向上滚只刷新一次：触发后锁住，向下滚或离开顶部才解除。
  bool _wheelRefreshLocked = false;

  /// 根滚动通知：只记录「是否在顶部」，不拦截事件。
  bool _onRootScrollNotification(ScrollNotification notification) {
    if (notification.depth == 0) {
      _atTop = notification.metrics.extentBefore <= 0.5;
    }
    return false;
  }

  /// 桌面端滚轮没有 overscroll 通知：到顶后连续向上滚满三格触发一次强刷；
  /// 中途停顿、向下滚过或正在加载都要重新累计。（对齐首页行为）
  void _onWheelSignal(PointerSignalEvent event) {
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
        !widget.detailLoading &&
        widget.onRetryDetail != null) {
      _wheelRefreshAccum = 0;
      _wheelRefreshLocked = true;
      widget.onRetryDetail!();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_aiPrimed) {
      _aiPrimed = true;
      _primeAiTitles();
    }
    if (!_ratingsPrimed) {
      _ratingsPrimed = true;
      _primeRatings();
    }
  }

  Future<void> _primeRatings() async {
    if (!mounted) return;
    final s = StoreScope.of(context).settings;
    final clientId = (s.extra['traktClientId'] as String?)?.trim() ?? '';
    final mdblistKey = (s.extra['mdblistApiKey'] as String?)?.trim() ?? '';
    // Trakt/MDBList 都按 TMDB ID 精确定位；两者都没配时 lookup 用不到 ID，
    // 不必每次进详情都做一次 TMDB 匹配。preferTv 与 shell 刮削保持一致。
    TmdbDetail? detail;
    if ((clientId.isNotEmpty || mdblistKey.isNotEmpty) &&
        s.tmdbApiKey.trim().isNotEmpty) {
      final latest = widget.item.latest ?? '';
      final preferTv = widget.item.episodes.length > 1 ||
              latest.contains('集') ||
              latest.contains('更新')
          ? true
          : null;
      try {
        detail = await TmdbService.scrape(
          s.tmdbApiKey,
          title: widget.item.title,
          year: widget.item.year,
          preferTv: preferTv,
        );
      } on Object {
        // TMDB 匹配失败时仍补豆瓣，只是拿不到 MDBList 所需的 ID。
      }
    }
    final rated = await RatingsService.instance.lookup(
      widget.item.title,
      year: widget.item.year,
      originalTitle: detail?.originalTitle,
      traktClientId: clientId,
      mdblistApiKey: mdblistKey,
      tmdbId: detail?.id,
      tmdbKind: detail?.kind,
    );
    if (!mounted || rated.isEmpty) return;
    setState(() => _extraRatings = rated);
  }

  Future<void> _primeAiTitles() async {
    if (!mounted) return;
    final s = StoreScope.of(context).settings;
    final seed = '${item.siteKey}|${item.title}';
    final cached = TitleCleanDisplay.cachedEpisodes(seed);
    if (cached != null) {
      if (mounted) setState(() => _aiEpisodes = cached);
      return;
    }
    final changed = await TitleCleanDisplay.primeEpisodes(
      seed: seed,
      raw: episodes,
      s: s,
    );
    if (!mounted || !changed) return;
    setState(() => _aiEpisodes = TitleCleanDisplay.cachedEpisodes(seed));
  }

  int _rangeOf(int? index) =>
      index == null ? 0 : (index ~/ _rangeSize).clamp(0, 1 << 20);

  MediaItem get item => _extraRatings == null
      ? widget.item
      : widget.item.withRatings(_extraRatings!);

  /// Lines to choose from; empty when the record carries no play URLs, which is
  /// the state before the source's detail call lands.
  List<PlayLine> get lines => item.playLines;

  /// Episode labels for the selected line, falling back to [MediaItem.episodes]
  /// when the record carries no play URLs.
  List<String> get episodes {
    if (lines.isNotEmpty && _line < lines.length) {
      return [for (final e in lines[_line].episodes) e.label];
    }
    return item.episodes;
  }

  bool get _isFavorite =>
      StoreScope.of(context).favorites.any((e) => e.title == item.title);

  /// Label for the primary button: 「继续 第N集」 for series, 「播放」 for films.
  String get _resumeLabel {
    if (episodes.isEmpty) return '播放';
    // 单集电影的「集名」是整串网盘文件名，塞进按钮会溢出/截断成难看的串。
    // 按电影处理：有观看进度写「继续播放」，否则「播放」。
    if (episodes.length == 1) {
      return widget.episodeIndex != null ? '继续播放' : '播放';
    }
    final i = widget.episodeIndex;
    if (i != null && i < episodes.length) return '继续 ${episodes[i]}';
    return '继续 ${episodes.first}';
  }

  Future<void> _toggleFavorite() async {
    final store = StoreScope.of(context);
    final existing = store.favorites.where((e) => e.title == item.title);
    if (existing.isNotEmpty) {
      await store.toggleFavorite(existing.first);
      return;
    }
    final folderCounts = <String, int>{
      for (final folder in store.favoriteFolders)
        folder.id: store.favorites.where((e) => e.folderId == folder.id).length,
    };
    final pick = await showFavoriteFolderDialog(
      context,
      store.favoriteFolders,
      counts: folderCounts,
    );
    if (pick == null) return;
    var folderId = pick.folderId;
    if (pick.newFolderName != null) {
      await store.createFavoriteFolder(pick.newFolderName!);
      folderId = store.favoriteFolders.last.id;
    }
    await store.toggleFavorite(
      FavoriteEntry(
        key: '${store.currentSourceId ?? ''}|detail|${item.id}',
        sourceId: store.currentSourceId ?? '',
        title: item.title,
        poster: item.image ?? '',
        latest: item.latest ?? '',
        folderId: folderId,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Primary button: plays the resume episode for series, the film itself
  /// otherwise.
  void _onPlayPrimary() {
    final cb = widget.onPlay;
    if (cb == null) return;
    if (episodes.isEmpty) {
      cb(null, _line); // film
      return;
    }
    final i = widget.episodeIndex;
    cb(i != null && i < episodes.length ? i : 0, _line);
  }

  /// Episode chip: plays the selected episode (its index within the full list).
  void _onPlayEpisode(int index) => widget.onPlay?.call(index, _line);

  /// Line chip: switches the selected play line and re-opens the grid on its
  /// first page.
  void _onSelectLine(int line) {
    setState(() {
      _line = line;
      _lineChosen = true;
      _range = 0;
    });
  }

  @override
  void didUpdateWidget(covariant DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_lineChosen && widget.initialLine != oldWidget.initialLine) {
      setState(() => _line = widget.initialLine);
    }
    if (widget.stillCardsDefault != oldWidget.stillCardsDefault ||
        widget.tmdbStills.isNotEmpty != oldWidget.tmdbStills.isNotEmpty) {
      _stillCards = widget.stillCardsDefault && widget.tmdbStills.isNotEmpty;
    }
  }

  /// 第 [index] 集对应的 TMDB 剧照：先按集名里的数字找，找不到退回 index+1；
  /// 没有剧照返回 null，让该集继续显示文字 chip，不塞占位图。
  String? _stillForIndex(int index) {
    if (widget.tmdbStills.isEmpty || index < 0 || index >= episodes.length) {
      return null;
    }
    final match = RegExp(r'\d+').firstMatch(episodes[index]);
    final number = match == null ? null : int.tryParse(match.group(0)!);
    final url = (number == null ? null : widget.tmdbStills[number]) ??
        widget.tmdbStills[index + 1];
    return (url == null || url.isEmpty) ? null : url;
  }

  @override
  Widget build(BuildContext context) {
    final pad = LcbMetrics.pagePaddingFor(MediaQuery.sizeOf(context).width);
    final ranges = <int>[
      for (var i = 0; i < (episodes.length / _rangeSize).ceil(); i++)
        i * _rangeSize,
    ];
    final start = _range * _rangeSize;
    final ordered = [
      for (var i = 0; i < episodes.length; i++) i,
    ];
    if (_descending) ordered.sort((a, b) => b.compareTo(a));
    final pageIndices = ordered.skip(start).take(_rangeSize).toList();
    final cleanSettings = StoreScope.of(context).settings;
    // 选集区分电影/剧集/直播三类：电影版本名要显示原文且按内容宽度排版，
    // 剧集集号短标签适合等宽一排，直播线路名同剧集等宽。播放页选集面板
    // 本来就显示真实版本名，详情页必须和它一致。
    final kind = TitleCleanDisplay.kindOf(episodes, live: item.live);
    // badge 文案只认「多版本列表」（单集电影仍显示「正片/原片」），
    // 宽度策略才看 kind，两套判定不可混用。
    final versionList = TitleCleanDisplay.looksLikeVersionList(episodes);
    // Narrow phone chips show only a readable episode number; the full source
    // name lives in the long-press tooltip. Both are derived from the same raw
    // label so a tap still picks the exact same index.
    final pageItems = [
      for (final i in pageIndices)
        (
          badge: versionList
              ? episodes[i].trim()
              : TitleCleanDisplay.episodeBadge(
                  cleanSettings,
                  episodes[i],
                  index: i,
                  episodeCount: episodes.length,
                  originalNames: _originalNames,
                  aiItems: _aiEpisodes,
                ),
          tooltip: versionList
              ? episodes[i].trim()
              : TitleCleanDisplay.episodeForGrid(
                  cleanSettings,
                  episodes[i],
                  index: i,
                  episodeCount: episodes.length,
                  originalNames: _originalNames,
                  title: item.title,
                  aiItems: _aiEpisodes,
                ),
        ),
    ];
    final stillsByIndex = <int, String>{
      for (var i = 0; i < episodes.length; i++)
        if (_stillForIndex(i) != null) i: _stillForIndex(i)!,
    };
    final stillMode = _stillCards && stillsByIndex.isNotEmpty;

    // 下拉刷新对齐首页：明确下拉（触屏拖拽 / 鼠标按住拖动 / 滚轮到顶连续
    // 上滚三格）才触发强刷；短内容也允许拉起（AlwaysScrollable）。指示器
    // 只认根滚动（depth == 0），嵌套的横向筛选行不会误触发。
    Widget scroll = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: true,
        // Flutter 桌面端 dragDevices 默认不含鼠标；放开鼠标按住往下拖下拉。
        dragDevices: {
          ...ScrollConfiguration.of(context).dragDevices,
          PointerDeviceKind.mouse,
        },
      ),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Hero(
              item: item,
              backdrop: widget.tmdbBackdrop,
              trailerKey: widget.tmdbTrailerKey,
              videoPreview: widget.videoPreview,
              resumeLabel: _resumeLabel,
              favorite: _isFavorite,
              onFavorite: _toggleFavorite,
              onPlay: _onPlayPrimary,
              onPlatform: () => showPlatformDialog(context, item.title),
              onDownload: () {
                final store = StoreScope.of(context);
                final selected = lines.isEmpty ? null : lines[_line];
                showDownloadDialog(
                  context,
                  episodes,
                  line: selected,
                  // 脚本源的 detail url 只是 playerContent 的 id；交给下载工具
                  // 之前必须问源站换回真实地址，不能把 id 当链接复制。
                  resolveUrl: store.resolvesPlayUrl
                      ? (i) async {
                          final target = await store.playTargetReal(
                            item,
                            flag: selected?.name,
                            nid: i,
                          );
                          return target?.url ?? '';
                        }
                      : null,
                );
              },
              onFollow: () {
                final store = StoreScope.of(context);
                showFollowDialog(
                  context,
                  widget.item.title,
                  store: store,
                  tmdbApiKey: store.settings.tmdbApiKey,
                  item: widget.item,
                );
              },
              onComments: () => showCommentsDialog(
                context,
                title: widget.item.title,
                year: widget.item.year,
                posterUrl: widget.item.image,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 25, pad, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (episodes.isNotEmpty) ...[
                    _EpisodeHeader(
                      ranges: ranges,
                      selectedRange: _range,
                      onRange: (r) => setState(() => _range = r),
                      total: episodes.length,
                      lineNames: [for (final l in lines) l.name],
                      selectedLine: _line,
                      onSelectLine: _onSelectLine,
                      onPlatform: () => showPlatformDialog(context, item.title),
                      originalNames: _originalNames,
                      onOriginalNames: () =>
                          setState(() => _originalNames = !_originalNames),
                      descending: _descending,
                      onDescending: () =>
                          setState(() => _descending = !_descending),
                      onLocate: () => setState(
                        () => _range = _rangeOf(widget.episodeIndex),
                      ),
                      hasStills: stillsByIndex.isNotEmpty,
                      stillCards: stillMode,
                      onToggleStills: () =>
                          setState(() => _stillCards = !_stillCards),
                      // The real site the record came from; the original shows
                      // the same chip, only there it is `「直」荐片` because its
                      // home feed was drawn from that site.
                      siteLabel: StoreScope.of(context).siteNameOfKey(
                        item.siteKey,
                        fallback: item.sourceName ?? '全部站点',
                      ),
                    ),
                    // 桌面筛选与「选集」标题同行，10px 已够；手机端筛选独占
                    // 一行，离集数格太近会读成一整块，放宽到 18。
                    SizedBox(
                      height: shellUsesBottomNav(
                              MediaQuery.sizeOf(context).width)
                          ? 18
                          : 10,
                    ),
                    _EpisodeGrid(
                      labels: pageItems,
                      indices: pageIndices,
                      current: widget.episodeIndex,
                      offset: start,
                      kind: kind,
                      stillsByIndex: stillMode ? stillsByIndex : const {},
                      onEpisode: _onPlayEpisode,
                    ),
                  ] else
                    _DetailLoadState(
                      loading: widget.detailLoading,
                      error: widget.detailError,
                      onRetry: widget.onRetryDetail == null
                          ? null
                          : () => widget.onRetryDetail!(),
                    ),
                  if (item.actors.isNotEmpty) ...[
                    // 区块节奏统一：每个区块标题上方一律 32，标题到内容 16，
                    // 不再一段 26 一段 41 地各自为政。
                    const SizedBox(height: 32),
                    const _SectionTitle('演员阵容'),
                    const SizedBox(height: 16),
                    _CastRail(names: item.actors),
                  ],
                  if (item.categories.isNotEmpty) ...[
                    const SizedBox(height: 32),
                    const _SectionTitle('分类'),
                    const SizedBox(height: 16),
                    _CategoryRow(categories: item.categories),
                  ],
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (widget.onRetryDetail == null) return scroll;
    return Listener(
      // 桌面端鼠标滚轮没有 overscroll 通知：到顶后连续向上滚满三格触发。
      onPointerSignal: _onWheelSignal,
      child: ExplicitPullRefresh(
        onRefresh: () => widget.onRetryDetail!(),
        color: LcbColors.primaryDim,
        backgroundColor: LcbColors.surface,
        strokeWidth: 3,
        displacement: 48,
        notificationPredicate: (notification) => notification.depth == 0,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onRootScrollNotification,
          child: scroll,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hero
// ---------------------------------------------------------------------------

/// Full-bleed backdrop: the cover blown up and blurred, a bottom white fade,
/// then the poster and the title block on top. Height is fixed at 386, which is
/// poster 306 + 40 top and bottom air in the original.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.item,
    required this.backdrop,
    required this.trailerKey,
    required this.videoPreview,
    required this.resumeLabel,
    required this.favorite,
    required this.onFavorite,
    required this.onPlay,
    required this.onPlatform,
    required this.onDownload,
    required this.onFollow,
    required this.onComments,
  });

  final MediaItem item;
  final String? backdrop;
  final String? trailerKey;
  final bool videoPreview;
  final String resumeLabel;
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onPlay;
  final VoidCallback onPlatform;
  final VoidCallback onDownload;
  final VoidCallback onFollow;
  final VoidCallback onComments;

  @override
  Widget build(BuildContext context) {
    final overview = cleanOverview(item.overview);
    if (shellUsesBottomNav(MediaQuery.sizeOf(context).width)) {
      return _phoneHero(context);
    }
    // The hero was a fixed 386-high Stack with an OverflowBox-clipped copy
    // block. On a narrow window the six action pills overflowed their Row
    // (RenderFlex overflow — the yellow/black stripe in the screenshot), and
    // the clip hid the overflow rather than laying it out. Let the content
    // size the hero instead: the 204x306 poster with 35px top and 45px bottom
    // air still gives the original 386 at wide widths, while wrapped pills
    // grow the band and the Positioned.fill backdrop follows along.
    return Stack(
      children: [
        Positioned.fill(
          child: _Backdrop(image: backdrop ?? item.image, seed: item.posterSeed),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            LcbMetrics.pagePadding,
            35,
            LcbMetrics.pagePadding,
            45,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(LcbRadius.panel),
                child: SizedBox(
                  width: 204,
                  height: 306,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PosterArt(
                        key: const ValueKey('detail-poster'),
                        seed: item.posterSeed,
                        image: item.image,
                        // 直播台标是横条图，cover 会被裁切放大成巨块；和首页
                        // 轮播一致用 contain 完整居中。影视海报仍 cover。
                        fit: item.live == true ? BoxFit.contain : BoxFit.cover,
                        alignment: item.live == true
                            ? Alignment.center
                            : Alignment.topCenter,
                      ),
                      if (videoPreview &&
                          trailerKey != null &&
                          trailerKey!.isNotEmpty)
                        TmdbVideoPreview(videoKey: trailerKey!),
                      MediaBadgeRow(
                        item: item,
                        settings: StoreScope.of(context).settings,
                        location: MediaBadgeLocation.detail,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 32),
              // Copy block starts at y=92 (35 + 57) and x=276 (40 + 204 + 32),
              // matching the original's measured baseline at wide widths.
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 57),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: LcbType.hero,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 13),
                      _MetaChips(item: item),
                      if (overview != null && overview.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        // The synopsis column is far narrower than the band: the
                        // original wraps it at ~845 rather than at the window edge.
                        // 原版默认展示 3 行，放不下时给「展开 >>」弹完整说明。
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 845),
                          child: _OverviewText(
                            overview,
                            style: const TextStyle(
                              fontSize: LcbType.bodyLarge,
                              height: 1.62,
                              color: Color(0xFFE2E2E2),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      _ActionRow(
                        resumeLabel: resumeLabel,
                        favorite: favorite,
                        onFavorite: onFavorite,
                        onPlay: onPlay,
                        onPlatform: onPlatform,
                        onDownload: onDownload,
                        onFollow: onFollow,
                        onComments: onComments,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Phones cannot fit a 204px poster, a 32px gap and six pills side by side.
  /// Keep the cover and title together, then give the chips and actions the
  /// full card width instead of a crushed 90px column.
  Widget _phoneHero(BuildContext context) {
    final overview = cleanOverview(item.overview);
    return Stack(
      children: [
        Positioned.fill(
          child: _Backdrop(image: backdrop ?? item.image, seed: item.posterSeed),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            LcbMetrics.pagePaddingPhone,
            24,
            LcbMetrics.pagePaddingPhone,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(LcbRadius.card),
                    child: SizedBox(
                      width: 124,
                      height: 186,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          PosterArt(
                            key: const ValueKey('detail-poster'),
                            seed: item.posterSeed,
                            image: item.image,
                            // 直播封面与首页轮播一致：横条台标 contain 居中，
                            // 不被 cover 裁成放大半张脸的巨块。
                            fit: item.live == true ? BoxFit.contain : BoxFit.cover,
                            alignment: item.live == true
                                ? Alignment.center
                                : Alignment.topCenter,
                          ),
                          if (videoPreview &&
                              trailerKey != null &&
                              trailerKey!.isNotEmpty)
                            TmdbVideoPreview(videoKey: trailerKey!),
                          MediaBadgeRow(
                            item: item,
                            settings: StoreScope.of(context).settings,
                            location: MediaBadgeLocation.detail,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: LcbType.display,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            height: 1.18,
                          ),
                        ),
                        const SizedBox(height: 9),
                        _MetaChips(item: item),
                      ],
                    ),
                  ),
                ],
              ),
              if (overview != null && overview.isNotEmpty) ...[
                const SizedBox(height: 12),
                _OverviewText(
                  overview,
                  style: const TextStyle(
                    fontSize: LcbType.body,
                    height: 1.5,
                    color: Color(0xFFE2E2E2),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _ActionRow(
                resumeLabel: resumeLabel,
                favorite: favorite,
                onFavorite: onFavorite,
                onPlay: onPlay,
                onPlatform: onPlatform,
                onDownload: onDownload,
                onFollow: onFollow,
                onComments: onComments,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The blurred cover with the bottom fade to white.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.image, required this.seed});

  final String? image;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image != null && image!.isNotEmpty)
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
              child: PosterArt(
                seed: seed,
                image: image,
                fit: BoxFit.cover,
                plain: false,
              ),
            )
          else
            const ColoredBox(color: Color(0xFF2B2B2E)),
          // Slight darkening so white type keeps its contrast on bright covers.
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Color(0x9E000000), Color(0x6B000000)],
              ),
            ),
          ),
          // Bottom fade: the band dissolves into the page background.
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 120,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The meta row under the title: latest episode, year, region and genres.
class _MetaChips extends StatelessWidget {
  const _MetaChips({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final chips = <String>[
      if (item.latest != null && item.latest!.isNotEmpty) item.latest!,
      if (item.year != null) '${item.year}',
      if (item.area != null && item.area!.isNotEmpty) item.area!,
      ...item.categories,
    ];
    return Wrap(
      spacing: 8,
      // The phone hero stacks these pills into two rows. Without a run gap the
      // rounded borders touch (and read as one glued block), so keep the same
      // breathing room vertically as horizontally.
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // 原版把评分放在标签行最前：豆瓣与 TMDB 各自一枚徽章带自己的分数；
        // 只兼容旧缓存的单评分记录，无评分时不占位。
        if (item.ratings.isNotEmpty)
          RatingRow(ratings: item.ratings)
        else if (item.score != null)
          ScoreBadge(
            score: item.score!,
            label: (item.siteKey == 'tmdb' ||
                    item.tag == 'TMDB' ||
                    item.ratings.any((r) => r.source == MediaRating.sourceTmdb))
                ? 'TMDB'
                : '豆',
          ),
        for (final label in chips)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0x1AFFFFFF),
              borderRadius: BorderRadius.circular(LcbRadius.chip),
              border: Border.all(color: const Color(0x33FFFFFF)),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: LcbType.body,
                height: 1.3,
                color: Colors.white,
              ),
            ),
          ),
      ],
    );
  }
}

/// 继续 + the five secondary actions. Heights and gaps are measured from the
/// original: 42 tall, 13 apart, rounded rectangles (r12) rather than capsules.
/// Primary vs secondary is carried by fill weight, not by shape. Wraps onto
/// extra lines when the window is narrow instead of overflowing the hero band.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.resumeLabel,
    required this.favorite,
    required this.onFavorite,
    required this.onPlay,
    required this.onPlatform,
    required this.onDownload,
    required this.onFollow,
    required this.onComments,
  });

  final String resumeLabel;
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onPlay;
  final VoidCallback onPlatform;
  final VoidCallback onDownload;
  final VoidCallback onFollow;
  final VoidCallback onComments;

  @override
  Widget build(BuildContext context) {
    final buttons = <Widget>[
      _ActionButton(
        label: resumeLabel,
        icon: CupertinoIcons.play_fill,
        primary: true,
        onTap: onPlay,
      ),
      _ActionButton(
        label: '换平台',
        icon: CupertinoIcons.search,
        onTap: onPlatform,
      ),
      _ActionButton(
        label: '下载',
        icon: CupertinoIcons.arrow_down_to_line,
        onTap: onDownload,
      ),
      _ActionButton(
        label: '收藏',
        icon: favorite ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
        onTap: onFavorite,
      ),
      _ActionButton(
        label: '追更',
        icon: CupertinoIcons.calendar,
        onTap: onFollow,
      ),
      _ActionButton(
        label: '评论',
        icon: CupertinoIcons.chat_bubble_2,
        onTap: onComments,
      ),
    ];
    // 手机窄屏放不下六个动作：固定一行左右滑动，不再折成三行把 hero 撑高。
    // 桌面端宽度充裕，保持原 Wrap 布局不变。
    if (shellUsesBottomNav(MediaQuery.sizeOf(context).width)) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (i, button) in buttons.indexed) ...[
              if (i > 0) const SizedBox(width: 13),
              button,
            ],
          ],
        ),
      );
    }
    return Wrap(spacing: 13, runSpacing: 13, children: buttons);
  }
}

class _ActionButton extends StatefulWidget {
  const _ActionButton({
    required this.label,
    required this.icon,
    this.primary = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback? onTap;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final primary = widget.primary;
    final bg = primary
        ? (_hover ? LcbColors.primary : LcbColors.primaryDim)
        : (_hover ? const Color(0x33FFFFFF) : const Color(0x14FFFFFF));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        onTap: widget.onTap ?? () {},
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(LcbRadius.card),
            border: Border.all(
              color: primary ? Colors.transparent : const Color(0x2EFFFFFF),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: Colors.white),
              const SizedBox(width: 9),
              // TVBox 卡片的集名可能是整串文件名（「继续 [1.52GB]（2026）…」）。
              // Flexible + 省略号让长文字在按钮内收住，短标签仍按内容宽贴合。
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: LcbType.title,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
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
// Sections
// ---------------------------------------------------------------------------

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: LcbType.display,
        fontWeight: FontWeight.w700,
        color: LcbColors.text,
        height: 1.2,
      ),
    );
  }
}

/// 选集 header: the title on the left, the (inert) source/episode filters and
/// the total on the right, then the 1-20 / 21-40 range pills.
class _EpisodeHeader extends StatelessWidget {
  const _EpisodeHeader({
    required this.ranges,
    required this.selectedRange,
    required this.onRange,
    required this.total,
    required this.siteLabel,
    required this.lineNames,
    required this.selectedLine,
    required this.onSelectLine,
    required this.onPlatform,
    required this.originalNames,
    required this.onOriginalNames,
    required this.descending,
    required this.onDescending,
    required this.onLocate,
    this.hasStills = false,
    this.stillCards = false,
    this.onToggleStills,
  });

  final List<int> ranges;
  final int selectedRange;
  final ValueChanged<int> onRange;
  final int total;

  /// Name of the site this record came from, shown on the first filter chip.
  final String siteLabel;

  /// Names of the play lines (线路) the detail payload carried. Empty when the
  /// record has no play URLs, in which case the line chip stays inert.
  final List<String> lineNames;

  /// Index of the currently selected line in [lineNames].
  final int selectedLine;

  /// Invoked with the newly selected line index.
  final ValueChanged<int> onSelectLine;

  final VoidCallback onPlatform;
  final bool originalNames;
  final VoidCallback onOriginalNames;
  final bool descending;
  final VoidCallback onDescending;
  final VoidCallback onLocate;

  /// 有 TMDB 分集剧照时才出现「剧照卡片 / 分集」切换。
  final bool hasStills;
  final bool stillCards;
  final VoidCallback? onToggleStills;

  static const _pageSize = 20;

  @override
  Widget build(BuildContext context) {
    if (shellUsesBottomNav(MediaQuery.sizeOf(context).width)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const _SectionTitle('选集'),
              // 计数推到行尾：标题在左、总数在右，与筛选行拉开层次。
              const Spacer(),
              Text(
                '共 $total 集',
                style: TextStyle(
                  fontSize: LcbType.body,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 手机端筛选项固定成一行：内容超出屏宽时左右滑动查看，不再换行
          // 把选集区向下撑开。chip 都是 MainAxisSize.min 按内容收缩，在
          // 无界宽度的横向 Row 里仍是紧凑胶囊。
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterChip(
                  label: siteLabel,
                  icon: CupertinoIcons.layers,
                  caret: true,
                  onTap: onPlatform,
                ),
                const SizedBox(width: 8),
                _LineChip(
                  lineNames: lineNames,
                  selectedLine: selectedLine,
                  onSelectLine: onSelectLine,
                ),
                if (hasStills) ...[
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: stillCards ? '分集' : '剧照卡片',
                    icon: CupertinoIcons.photo_on_rectangle,
                    onTap: onToggleStills ?? () {},
                  ),
                ],
                // 手机端窄屏：切换/定位钮只留图标（状态用图标着色表达）。
                const SizedBox(width: 8),
                _FilterChip(
                  label: originalNames ? '整理后' : '原集名',
                  icon: CupertinoIcons.sparkles,
                  iconOnly: true,
                  active: originalNames,
                  onTap: onOriginalNames,
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: descending ? '倒序' : '正序',
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  iconOnly: true,
                  active: descending,
                  onTap: onDescending,
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: '定位',
                  icon: CupertinoIcons.scope,
                  iconOnly: true,
                  onTap: onLocate,
                ),
              ],
            ),
          ),
          if (ranges.length > 1) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                // Two page pills share the card width on phones. A fixed 92px
                // left too much empty space after the compact filter row.
                const gap = 10.0;
                final pillWidth = (constraints.maxWidth - gap) / 2;
                return Wrap(
                  spacing: gap,
                  runSpacing: 8,
                  children: [
                    for (final (i, start) in ranges.indexed)
                      _RangePill(
                        label: descending
                            ? '${(total - i * _pageSize).clamp(0, total)}-'
                                '${((total - (i + 1) * _pageSize).clamp(0, total)) + 1}'
                            : '${start + 1}-${(start + _pageSize).clamp(0, total)}',
                        selected: i == selectedRange,
                        width: pillWidth,
                        onTap: () => onRange(i),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题与第一行筛选键同高居中；筛选项换行时标题仍贴在首行。
            const SizedBox(
              height: 32,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _SectionTitle('选集'),
              ),
            ),
            const SizedBox(width: 12),
            // 筛选项不再死挤一行：桌面窄窗口、长站点名/线路名或大字号下自动
            // 换行，「共 N 集」与刷新钮跟着最后一行靠右，避免 Row 横向溢出。
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 8,
                children: [
                  _FilterChip(
                    label: siteLabel,
                    icon: CupertinoIcons.layers,
                    caret: true,
                    onTap: onPlatform,
                  ),
                  _LineChip(
                    lineNames: lineNames,
                    selectedLine: selectedLine,
                    onSelectLine: onSelectLine,
                  ),
                  if (hasStills)
                    _FilterChip(
                      label: stillCards ? '分集' : '剧照卡片',
                      icon: CupertinoIcons.photo_on_rectangle,
                      onTap: onToggleStills ?? () {},
                    ),
                  // 同上：按钮文字是「切到哪一边」，不靠选中底色表达状态。
                  _FilterChip(
                    label: originalNames ? '整理后' : '原集名',
                    icon: CupertinoIcons.sparkles,
                    onTap: onOriginalNames,
                  ),
                  _FilterChip(
                    label: descending ? '倒序' : '正序',
                    icon: CupertinoIcons.arrow_up_arrow_down,
                    onTap: onDescending,
                  ),
                  _FilterChip(
                    label: '定位',
                    icon: CupertinoIcons.scope,
                    onTap: onLocate,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 11),
                    child: Text(
                      '共 $total 集',
                      style: TextStyle(
                        fontSize: LcbType.body,
                        fontWeight: FontWeight.w600,
                        color: LcbColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (ranges.length > 1) ...[
          const SizedBox(height: 13),
          Row(
            children: [
              for (final (i, start) in ranges.indexed) ...[
                if (i > 0) const SizedBox(width: 14),
                _RangePill(
                  label: descending
                      ? '${(total - i * _pageSize).clamp(0, total)}-'
                          '${((total - (i + 1) * _pageSize).clamp(0, total)) + 1}'
                      : '${start + 1}-${(start + _pageSize).clamp(0, total)}',
                  selected: i == selectedRange,
                  onTap: () => onRange(i),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _RangePill extends StatelessWidget {
  const _RangePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.width,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Phones pass half the card width so two page pills fill one row. Desktop
  /// keeps the content-sized pill from the original layout.
  final double? width;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ClickGestureDetector(
        onTap: onTap,
        child: Container(
          height: 36,
          width: width,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? LcbColors.episodeAccent : LcbColors.searchFill,
            // 原版分页页签是胶囊，和圆角矩形的集号 chip 区分开。
            borderRadius: LcbRadius.pill(36),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: LcbType.body,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? Colors.white : LcbColors.text,
            ),
          ),
        ),
      ),
    );
  }
}

/// 剧集未就绪时的说明区。电视盒子/jar 源补拉这一跳可能很慢或失败，
/// 没有它就只剩海报下方一片空白，用户分不清加载中、失败还是真没剧集。
class _DetailLoadState extends StatelessWidget {
  const _DetailLoadState({
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final dim = LcbColors.textSecondary;
    return SizedBox(
      height: 240,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading) ...[
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: dim.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '正在获取剧集…',
                style: TextStyle(fontSize: LcbType.title, color: dim),
              ),
            ] else ...[
              Icon(
                CupertinoIcons.exclamationmark_triangle,
                size: 28,
                color: dim.withValues(alpha: 0.45),
              ),
              const SizedBox(height: 16),
              Text(
                error ?? '这个平台没有提供剧集列表',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: LcbType.title, color: dim),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 14),
                TextButton(
                  onPressed: onRetry,
                  child: const Text('重试'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// 选集网格，按内容类型分三种宽度策略：
/// - 剧集/直播：chip 是短标签（`第N集` / `线路1`），手机上固定等宽一排 4 个，
///   桌面按文字自适应；
/// - 电影：版本名长短不一（`BD国英双语双字` / `原声版`），一律按文字实测宽度，
///   绝不套用等宽槽，否则长名会被截成 `BD国英…`。
class _EpisodeGrid extends StatelessWidget {
  const _EpisodeGrid({
    required this.labels,
    required this.current,
    required this.offset,
    required this.kind,
    required this.onEpisode,
    this.indices,
    this.stillsByIndex = const {},
  });

  /// The short number shown on the chip plus the full name for long-press.
  final List<({String badge, String tooltip})> labels;
  final List<int>? indices;
  final int? current;
  final EpisodeKind kind;

  /// Index of [labels]' first entry within the full episode list.
  final int offset;

  /// 非空时，有剧照的集改画 16:9 剧照卡片；没有剧照的集仍画文字 chip。
  final Map<int, String> stillsByIndex;

  /// Invoked with the absolute episode index (offset + i) on tap.
  final ValueChanged<int> onEpisode;

  static const _gap = 9.0;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        // 电影版本名按内容宽度，传给 chip 的 width 留空走实测自适应；
        // 剧集/直播在手机上用等宽槽，让短集号整齐排成一排。
        final uniform = kind != EpisodeKind.film &&
            shellUsesBottomNav(constraints.maxWidth);
        final chipWidth = uniform ? (constraints.maxWidth - _gap * 3) / 4 : null;
        // 电影版本名按整行可用宽度放宽上限，长名不必挤在 180px 里。
        final maxWidth = kind == EpisodeKind.film ? constraints.maxWidth : null;
        final cards = <Widget>[];
        final phone = shellUsesBottomNav(constraints.maxWidth);
        final stillWidth = phone
            ? (constraints.maxWidth - _gap) / 2
            : 196.0;
        final stillHeight = stillWidth * 9 / 16;
        for (var i = 0; i < labels.length; i++) {
          final label = labels[i];
          final abs = indices?[i] ?? i + offset;
          final still = stillsByIndex[abs];
          if (still != null) {
            cards.add(
              _EpisodeStillCard(
                key: ValueKey('episode-still-$abs'),
                label: label.badge,
                tooltip: label.tooltip,
                image: still,
                width: stillWidth,
                height: stillHeight,
                selected: current != null && current == abs,
                onTap: () => onEpisode(abs),
              ),
            );
            continue;
          }
          cards.add(
            _EpisodeChip(
              key: ValueKey('episode-chip-$abs'),
              label: label.badge,
              tooltip: label.tooltip,
              width: chipWidth,
              maxWidth: maxWidth,
              selected: current != null && current == abs,
              onTap: () => onEpisode(abs),
            ),
          );
        }
        return Wrap(spacing: _gap, runSpacing: 10, children: cards);
      },
    );
  }
}

/// TMDB 分集剧照卡片：16:9 横图，底部压一层渐变放集号。
class _EpisodeStillCard extends StatefulWidget {
  const _EpisodeStillCard({
    super.key,
    required this.label,
    required this.tooltip,
    required this.image,
    required this.width,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final String image;
  final double width;
  final double height;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_EpisodeStillCard> createState() => _EpisodeStillCardState();
}

class _EpisodeStillCardState extends State<_EpisodeStillCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        onTap: widget.onTap,
        child: Tooltip(
          message: widget.tooltip,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: const Color(0xFF232327),
              borderRadius: BorderRadius.circular(LcbRadius.card),
              border: Border.all(
                color: selected
                    ? LcbColors.episodeAccent
                    : (_hover ? Colors.white24 : Colors.transparent),
                width: selected ? 2 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PosterArt(
                  seed: widget.label.hashCode,
                  image: widget.image,
                  fit: BoxFit.cover,
                  plain: false,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xCC000000)],
                      stops: [0.5, 1.0],
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: LcbType.body,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EpisodeChip extends StatefulWidget {
  const _EpisodeChip({
    super.key,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.width,
    this.maxWidth,
  });

  /// Short episode number rendered on the chip.
  final String label;
  /// Full source name revealed on long press.
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  /// Phones pin four chips per row; desktop keeps the measured content width.
  final double? width;

  /// Upper bound for content-measured chips. Film version names may use the
  /// full row width instead of the default 180px cap.
  final double? maxWidth;

  @override
  State<_EpisodeChip> createState() => _EpisodeChipState();
}

class _EpisodeChipState extends State<_EpisodeChip> {
  bool _hover = false;

  /// Short names keep the old 92px chip; long source names grow up to 180px
  /// so they stay on one line instead of wrapping into a squashed two-liner.
  static const _minWidth = 92.0;
  static const _maxWidth = 180.0;
  static const _horizontalPadding = 10.0;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final bg = selected
        ? LcbColors.episodePillSelected
        : (_hover ? LcbColors.hoverPill : LcbColors.episodePill);
    final style = TextStyle(
      fontSize: LcbType.body,
      fontWeight: FontWeight.w600,
      color: selected ? LcbColors.episodeAccent : LcbColors.text,
    );

    final painter = TextPainter(
      text: TextSpan(text: widget.label, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    // 中文字体在真机上比测量字体略宽，裸 painter.width 刚好卡边时仍会截字；
    // 多给 8px 容错保证单行装得下完整版本名。电影上限用整行可用宽度，
    // 剧集/桌面仍收在默认 180px。
    const fitSlack = 8.0;
    final cap = widget.maxWidth ?? _maxWidth;
    final width = widget.width ??
        (painter.width + 2 * _horizontalPadding + fitSlack)
            .clamp(_minWidth, cap)
            .toDouble();
    painter.dispose();

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: width,
          height: 44,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(LcbRadius.card),
          ),
          child: Tooltip(
            message: widget.tooltip,
            child: Text(
              TitleCleanDisplay.ellipsizeMiddle(
                widget.label,
                maxWidth: width - 2 * _horizontalPadding,
                style: style,
                direction: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}

/// 演员阵容：原版是单行横向滑动的一条 rail（72px 圆盘 + 名字居中在下，
/// 固定高度 98），长名单不换行，避免把详情页向下撑开好几行。
class _CastRail extends StatefulWidget {
  const _CastRail({required this.names});

  final List<String> names;

  @override
  State<_CastRail> createState() => _CastRailState();
}

class _CastRailState extends State<_CastRail> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 桌面端鼠标滚轮只带纵向 delta，横向 rail 自己把它映射成横滑；横向滚轮
  /// 和触控板交给 Scrollable 默认处理，避免双倍滚动。
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0 || event.scrollDelta.dx != 0) return;
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final target = (pos.pixels + dy).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (target != pos.pixels) _controller.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final config = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: config.copyWith(
        dragDevices: {...config.dragDevices, PointerDeviceKind.mouse},
      ),
      child: Listener(
        onPointerSignal: _onPointerSignal,
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < widget.names.length; i++)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 18),
                  child: _CastAvatar(name: widget.names[i]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CastAvatar extends StatelessWidget {
  const _CastAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 72,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: LcbColors.card,
              shape: BoxShape.circle,
            ),
            child: Icon(
              CupertinoIcons.person,
              size: 30,
              color: LcbColors.castAvatarIcon,
            ),
          ),
          const SizedBox(height: 10),
          // Fixed 16px line box keeps the rail at 98 tall, matching the
          // original's measured baseline.
          SizedBox(
            height: 16,
            child: Center(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.body,
                  height: 1.0,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.text,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 影视说明：默认最多 3 行（对齐原版），3 行放不下时末尾出现「展开 >>」
/// 文字按钮，点击弹出完整说明弹框。截断判断与渲染共用同一套 span 结构
/// （simpleMarkdownOverflows），保证「有按钮 ⇔ 真截断」。弹框内文案换用
/// 主题前景色——说明区是深色 hero 背景，样式里的浅灰在白卡弹框里看不见。
class _OverviewText extends StatelessWidget {
  const _OverviewText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  void _showFull(BuildContext context) {
    showRemoteDialog<void>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (_) => LcbDialogShell(
        title: '简介',
        flexibleChild: true,
        // 手机窄屏撑满可用宽度；固定 558 会横向溢出屏幕。
        expand: true,
        bottomPadding: 24,
        child: Padding(
          padding: const EdgeInsets.only(top: LcbDialogShell.titleGap),
          child: SingleChildScrollView(
            child: SimpleMarkdownText(
              text,
              style: TextStyle(
                fontSize: style.fontSize ?? LcbType.bodyLarge,
                height: 1.62,
                color: LcbColors.text,
              ),
              // 关键：ellipsis 在 maxLines 为 null 时会被 TextPainter 当成
              // 单行截断（「展开」后只剩一行就是它）。放开行数必须同时
              // 换掉默认的 ellipsis。
              overflow: TextOverflow.visible,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final truncated = simpleMarkdownOverflows(
          text,
          style,
          3,
          constraints.maxWidth,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SimpleMarkdownText(text, maxLines: 3, style: style),
            if (truncated) ...[
              const SizedBox(height: 2),
              // hero 是常暗背景，强调色固定用深色主题的紫（浅色主题的
              // primary 在暗底上偏闷），与简介正文 #E2E2E2 同为硬编码。
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: ClickGestureDetector(
                  onTap: () => _showFull(context),
                  child: Text(
                    '展开 >>',
                    style: TextStyle(
                      fontSize: style.fontSize ?? LcbType.bodyLarge,
                      height: 1.5,
                      color: const Color(0xFF9B8AFF),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.categories});

  final List<String> categories;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        for (final c in categories)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: LcbColors.categoryChip,
              borderRadius: BorderRadius.circular(LcbRadius.control),
              border: Border.all(color: LcbColors.controlBorder),
            ),
            child: Text(
              c,
              style: TextStyle(
                fontSize: LcbType.title,
                height: 1.3,
                color: LcbColors.text,
              ),
            ),
          ),
      ],
    );
  }
}

/// The line (线路) chip in the 选集 filter row. When the detail carries play
/// lines it shows the current line's name and opens a menu to switch; without
/// lines (no detail yet) it renders the original's literal `LZ线路` and stays
/// inert, since there is nothing to switch between.
class _LineChip extends StatefulWidget {
  const _LineChip({
    required this.lineNames,
    required this.selectedLine,
    required this.onSelectLine,
  });

  final List<String> lineNames;
  final int selectedLine;
  final ValueChanged<int> onSelectLine;

  @override
  State<_LineChip> createState() => _LineChipState();
}

class _LineChipState extends State<_LineChip> {
  bool _hover = false;

  String get _label {
    final names = widget.lineNames;
    if (names.isEmpty) return 'LZ线路';
    final i = widget.selectedLine;
    return (i >= 0 && i < names.length) ? names[i] : names.first;
  }

  @override
  Widget build(BuildContext context) {
    final names = widget.lineNames;
    if (names.length < 2) {
      // One line (or none): no menu, just the label. Keep the caret for the
      // no-line case so the empty state still reads like the original.
      return _chip(onTap: null);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        onTap: () => _showMenu(context),
        child: _chip(onTap: () => _showMenu(context)),
      ),
    );
  }

  Widget _chip({VoidCallback? onTap}) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _hover ? LcbColors.hoverFill : LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.control),
      ),
      child: Row(
        // Sized by its contents, even when Wrap offers the full card width.
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            CupertinoIcons.play_circle,
            size: 13,
            color: LcbColors.primaryDim,
          ),
          const SizedBox(width: 5),
          Text(
            _label,
            style: TextStyle(
              fontSize: LcbType.body,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            ),
          ),
          const SizedBox(width: 3),
          Icon(
            CupertinoIcons.chevron_compact_down,
            size: 12,
            color: LcbColors.textSecondary,
          ),
        ],
      ),
    );
  }

  Future<void> _showMenu(BuildContext context) async {
    final names = widget.lineNames;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(topLeft.dx, topLeft.dy, box.size.width, box.size.height),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<int>(
      context: context,
      position: position,
      color: LcbColors.dialogSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(LcbRadius.card)),
      items: [
        for (final (i, name) in names.indexed)
          PopupMenuItem<int>(
            value: i,
            child: Text(
              name,
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                fontWeight:
                    i == widget.selectedLine ? FontWeight.w600 : FontWeight.w400,
                color: i == widget.selectedLine
                    ? LcbColors.primaryDim
                    : LcbColors.text,
              ),
            ),
          ),
      ],
    );
    if (selected != null && selected != widget.selectedLine) {
      widget.onSelectLine(selected);
    }
  }
}

/// A grey pill used by the 选集 filter row. Inert in Phase 1 — the values come
/// from the source's play-URL flags.
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.icon,
    this.caret = false,
    this.iconOnly = false,
    this.active,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool caret;

  /// 手机端窄屏模式：隐藏文字只留图标，标签交给 [Semantics] 供读屏。
  final bool iconOnly;

  /// 切换钮（原集名/正序）的状态原来写在文字里，iconOnly 后改用图标
  /// 着色表达：激活为主题紫，非激活为灰。null 表示无状态、恒用灰色。
  final bool? active;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final iconColor = active == null
        ? LcbColors.primaryDim
        : (active! ? LcbColors.primary : LcbColors.primaryDim);
    final chip = Container(
      height: 32,
      padding: iconOnly
          ? null
          : const EdgeInsets.symmetric(horizontal: 10),
      width: iconOnly ? 32 : null,
      alignment: iconOnly ? Alignment.center : null,
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.control),
      ),
      child: Row(
        // Without this, Wrap's bounded maxWidth makes every filter a full
        //-width bar on phones instead of a compact pill.
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor),
          if (!iconOnly) ...[
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: LcbType.body,
                fontWeight: FontWeight.w600,
                color: LcbColors.text,
              ),
            ),
          ],
          if (caret) ...[
            const SizedBox(width: 3),
            Icon(
              CupertinoIcons.chevron_compact_down,
              size: 12,
              color: LcbColors.textSecondary,
            ),
          ],
        ],
      ),
    );
    if (!iconOnly) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: ClickGestureDetector(
          onTap: onTap ?? () {},
          child: chip,
        ),
      );
    }
    return Semantics(
      label: label,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: ClickGestureDetector(
          onTap: onTap ?? () {},
          child: chip,
        ),
      ),
    );
  }
}
