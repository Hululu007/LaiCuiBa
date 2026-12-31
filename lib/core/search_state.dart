import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';

import '../models/models.dart';
import '../services/demo_data.dart';
import '../services/search.dart';
import '../services/spider_session.dart';

/// Why a committed query cannot reach a source. Kept separate from the boolean
/// [LcbSearch.canSearch] because "search is unavailable" has more than one
/// cause, and blaming the missing runtime for an IPTV list (which never had a
/// keyword search) sends the user looking for a component that is not broken.
enum SearchUnavailableReason {
  /// The active source is an IPTV / live list. Channels have no keyword search
  /// by design; this is not a missing component.
  liveSource,

  /// The active source needs a host runtime (cat/spider or a script host) that
  /// is not wired up. This is the only case the original "missing runtime"
  /// wording actually describes.
  missingRuntime,

  /// A VOD source is selected but has nothing searchable: no configured site,
  /// a mount that is not logged in, a CMS source with no site, etc.
  noSites,

  /// Search can run; exposed so callers need no null special case.
  none,
}

/// User-facing copy for each [SearchUnavailableReason], so the decision and
/// the wording stay together and the page cannot pair the wrong text with a
/// reason.
extension SearchUnavailableText on SearchUnavailableReason {
  String get title => switch (this) {
    SearchUnavailableReason.liveSource => '直播源不支持搜索',
    _ => '暂时无法搜索',
  };

  String get subtitle => switch (this) {
    SearchUnavailableReason.liveSource =>
      '当前选中的是 IPTV 直播源，直播频道不支持按片名搜索。请切换到影视资源后再搜索。',
    SearchUnavailableReason.noSites =>
      '当前资源没有可搜索的平台，请先在资源管理里配置，或换一个资源再搜索。',
    // Original wording, kept for the one case it really describes.
    _ => '本机缺少猫源运行时，搜索需要它把关键词发到站点。',
  };
}

/// State behind the 搜索 mode: whether it is open, what has been typed, whether
/// the query has been committed, and the 严格 toggle.
///
/// The header field and the page body share this one object, which is why it is
/// exposed through [LcbSearchScope] rather than passed down: the field lives in
/// the shell's header while the results live in the content column.
///
/// Search is async: a committed query goes to the real spider (when a runtime is
/// wired) and each site's hits are appended as they arrive. Nothing is filled in
/// from the bundled fixtures unless [lcbDemoCatalogue] is on, so an empty result
/// means the sites said nothing -- not that the page had a placeholder to spare.
/// 搜索 fan-out 的流工厂；[onProgress] 回报「已响应 / 总站点数」，
/// 供搜索加载期展示还有多少个站点未响应。`selection` 是用户在「搜索哪些
/// 资源」里勾中的源 id 集合，null 表示全部可搜索源。
typedef LcbSearchStream = Stream<SpiderSearchSite>? Function(
  String keyword, {
  bool strict,
  void Function(int done, int total)? onProgress,
  Set<String>? selection,
});

class LcbSearch extends ChangeNotifier {
  LcbSearch({
    this.sitesProvider,
    this.realSearchStream,
    this.canReachSource,
    this.unavailableReason,
    this.onRecordHistory,
    this.sourceIds,
    this.currentSourceId,
  });

  /// Every source that can take part in a search, in picker order. Used to
  /// pick the default selection (当前源) when the page opens and the fallback
  /// when 取消全部 empties the selection. Null keeps the legacy "all" default
  /// for standalone callers that have no store.
  final Iterable<String> Function()? sourceIds;

  /// The active source id. 搜索 opens with it ticked, and 取消全部 keeps it as
  /// the fallback source instead of always keeping the first one.
  final String? Function()? currentSourceId;

  /// Answers "can the picked sources reach a site right now". The store's
  /// answer moves when the active source or the selection changes, so it is a
  /// callback taking the current selection rather than a value read once.
  final bool Function(Set<String>? selection)? canReachSource;

  /// Why the picked sources cannot reach a site. Injected alongside
  /// [canReachSource] so the page can name the real cause (IPTV list, missing
  /// runtime, empty source) instead of always blaming the cat runtime.
  final SearchUnavailableReason Function(Set<String>? selection)?
      unavailableReason;

  /// Records a committed query into the search-history list shown when the
  /// field is empty. Injected so the history stays owned by the store, and so
  /// tests can assert a submit records the keyword without SharedPreferences.
  final void Function(String keyword)? onRecordHistory;

  /// Resolves "which sites should this fan out to" from the current selection.
  ///
  /// Injected rather than read from a global so the source list stays owned by
  /// the store: deleting a source, silencing one of its sites, or adding a
  /// freshly pasted config all change what the next search sees, with no
  /// rebuild plumbing in between.
  final List<SiteInfo> Function(Set<String>? selection)? sitesProvider;

  /// Reaches the real spider as a stream that emits one site's hits at a time,
  /// in completion order, so the page can show each site's results as they
  /// arrive instead of waiting for the slowest site. Null when no runtime is
  /// wired, in which case nothing can answer and the page says so. Injected so
  /// the store owns the session.
  final LcbSearchStream? realSearchStream;

  final TextEditingController text = TextEditingController();
  final FocusNode focus = FocusNode();

  bool _open = false;
  String _query = '';
  bool _strict = true;
  bool _submitted = false;
  bool _loading = false;
  String? _site;
  int _searchTotal = 0;
  int _searchDone = 0;

  /// 本次搜索 fan-out 的站点总数；0 表示底层还没给出总数。
  int get searchTotal => _searchTotal;

  /// 已响应的站点数（含无结果或失败的站点）。
  int get searchDone => _searchDone;

  /// 仍在等待响应的站点数；加载期在平台胶囊行右侧显示「还有 N 个站点」。
  int get searchPending =>
      _searchTotal > _searchDone ? _searchTotal - _searchDone : 0;

  /// 结果默认用海报宫格（原版截图），顶栏田字按钮可在宫格与列表之间切换。
  bool _grid = true;
  SearchOutcome _outcome = const SearchOutcome(hits: [], sites: []);

  /// Guards against a stale response overwriting a newer query: each submit
  /// bumps the generation and only the matching response is kept.
  int _generation = 0;

  bool _disposed = false;

  /// The active stream subscription, cancelled when a newer submit supersedes
  /// it or the controller is disposed.
  StreamSubscription<SpiderSearchSite>? _searchSub;

  bool get isOpen => _open;
  String get query => _query;
  bool get strict => _strict;
  bool get submitted => _submitted;
  bool get loading => _loading;

  /// Whether results render as a poster grid (true) or the compact list (false).
  bool get grid => _grid;

  /// Non-null when one site's chip is selected; null means 全部.
  String? get site => _site;

  /// Which sources the fan-out should hit. Null means "all searchable
  /// sources" (the state 全选 produces); otherwise the ticked ids. [open]
  /// starts with only the current source ticked, and 取消全部 keeps it as the
  /// fallback instead of emptying the set.
  Set<String>? _sources;

  Set<String>? get selection => _sources;

  bool isSourceSelected(String id) => _sources?.contains(id) ?? true;

  /// Whether every source is ticked. Drives the mutually exclusive pill label:
  /// 取消全部 when all are on, 选择全部 when only some are.
  bool allSourcesSelected(Iterable<String> all) =>
      _sources == null || _sources!.containsAll(all);

  /// True while the search fan-out still has something to hit. User edits never
  /// empty the selection: 取消全部 keeps the first source and the last
  /// remaining tick cannot be removed (1.1.9: 至少要搜索一个资源，保留了).
  bool get anySource => _sources == null || _sources!.isNotEmpty;

  /// Whether a query can reach a source at all. False when the app is running
  /// without the cat host, where "no results" would be a lie: the search never
  /// left the machine.
  bool get canSearch =>
      canReachSource?.call(_sources) ?? realSearchStream != null;

  /// The reason to show when [canSearch] is false. Falls back to the original
  /// "missing runtime" wording when no store callback is injected, which keeps
  /// standalone callers (and tests) honest without a second decision tree.
  SearchUnavailableReason get searchUnavailableReason {
    if (canSearch) return SearchUnavailableReason.none;
    return unavailableReason?.call(_sources) ??
        SearchUnavailableReason.missingRuntime;
  }

  /// Results for the committed query. Replaced in place once the real search
  /// lands; empty until the first commit.
  SearchOutcome get outcome => _outcome;

  /// Suggestions shown while typing, before the query is committed.
  List<String> get suggestions => _submitted ? const [] : suggestionsFor(_query);

  /// The chips plus the rows, after the site filter is applied.
  List<SearchHit> get visibleHits {
    final all = outcome.hits;
    if (_site == null) return all;
    return all.where((hit) => hit.site == _site).toList(growable: false);
  }

  int get visibleTotal => visibleHits.length;

  void open() {
    if (_open) return;
    _open = true;
    _query = '';
    _strict = true;
    _submitted = false;
    _loading = false;
    _site = null;
    _searchTotal = 0;
    _searchDone = 0;
    _sources = _defaultSelection();
    _outcome = const SearchOutcome(hits: [], sites: []);
    text.clear();
    notifyListeners();
  }

  /// 进入搜索页默认只勾当前源；当前源是直播等不可搜索源（或没有当前源）时
  /// 落到第一个可搜索源。拿不到源列表的独立调用方保持旧的「全部」语义。
  Set<String>? _defaultSelection() {
    final ids = sourceIds?.call().toList(growable: false);
    if (ids == null || ids.isEmpty) return null;
    final current = currentSourceId?.call();
    final pick = current != null && ids.contains(current) ? current : ids.first;
    return <String>{pick};
  }

  /// 清空选择时留下的兜底源：当前源在列表里就留当前源，否则留第一个。
  String _fallbackSource(List<String> all) {
    final current = currentSourceId?.call();
    if (current != null && all.contains(current)) return current;
    return all.first;
  }

  void close() {
    if (!_open) return;
    _open = false;
    _query = '';
    _strict = true;
    _submitted = false;
    _loading = false;
    _site = null;
    _searchTotal = 0;
    _searchDone = 0;
    _outcome = const SearchOutcome(hits: [], sites: []);
    _cancelSearch();
    text.clear();
    focus.unfocus();
    notifyListeners();
  }

  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    _submitted = false;
    _loading = false;
    _site = null;
    _searchTotal = 0;
    _searchDone = 0;
    _outcome = const SearchOutcome(hits: [], sites: []);
    _cancelSearch();
    notifyListeners();
  }

  /// Cancels any in-flight streamed search, marking it superseded.
  void _cancelSearch() {
    _searchSub?.cancel();
    _searchSub = null;
  }

  /// Commits the current query, which is what Enter and a suggestion tap do.
  ///
  /// The page shows the loading state until the first site responds, then
  /// appends each following site's hits (谁先响应谁先显示). Nothing is shown in
  /// the meantime: a fixture row has no episode data, so a user tapping one
  /// before the real results land would open an empty detail page -- and would
  /// have no way to tell it was never a real answer. When no runtime is wired
  /// the query cannot leave the machine, and the page reports that instead of an
  /// empty result set.
  void submit() {
    if (_query.trim().isEmpty) return;
    _submitted = true;
    focus.unfocus();
    // 1.1.9 records every committed keyword so the empty field can show the
    // 「搜索历史」chips. The store de-dupes and reorders, so re-submits (e.g.
    // toggling 严格) simply float the same word back to the front.
    onRecordHistory?.call(_query);

    final gen = ++_generation;
    // Cancel any in-flight search from a previous submit.
    _cancelSearch();
    final streamFn = realSearchStream;
    if (streamFn == null) {
      _outcome = _offlineOutcome(_query);
      _loading = false;
      notifyListeners();
      return;
    }
    // Clear the previous answer so a slow fan-out cannot leave stale rows from
    // an older query on screen while the new one is in flight.
    _outcome = const SearchOutcome(hits: [], sites: []);
    _loading = true;
    _searchTotal = 0;
    _searchDone = 0;
    notifyListeners();

    final groups = <SpiderSearchSite>[];
    var gotAny = false;
    final stream = streamFn(
      _query,
      strict: _strict,
      selection: _sources,
      onProgress: (done, total) {
        if (gen != _generation || !_submitted) return;
        _searchDone = done;
        _searchTotal = total;
        notifyListeners();
      },
    );
    if (stream == null) {
      _outcome = _offlineOutcome(_query);
      _loading = false;
      notifyListeners();
      return;
    }
    _searchSub = stream.listen(
      (group) {
        if (gen != _generation || !_submitted) return;
        gotAny = true;
        groups.add(group);
        _outcome = _fromSpiderGroups(groups);
        // 首站响应后立刻显示结果，但 fan-out 未结束前仍保持 loading，
        // 让胶囊行能继续展示「还有 N 个站点」的真实进度。
        notifyListeners();
      },
      onError: (Object _) {
        _finish(gen, groups, gotAny);
      },
      onDone: () {
        _finish(gen, groups, gotAny);
      },
      cancelOnError: true,
    );
  }

  /// Wraps up a streamed search: clear loading. Nothing landed means the sites
  /// found nothing, which the outcome already says.
  void _finish(int gen, List<SpiderSearchSite> groups, bool gotAny) {
    if (gen != _generation || !_submitted) return;
    _loading = false;
    _searchDone = _searchTotal;
    if (!gotAny) {
      _outcome = _offlineOutcome(_query);
    }
    notifyListeners();
  }

  void pickSuggestion(String suggestion) {
    text.text = suggestion;
    text.selection = TextSelection.collapsed(offset: suggestion.length);
    _query = suggestion;
    _submitted = true;
    _site = null;
    focus.unfocus();
    submit();
  }

  void toggleStrict() {
    _strict = !_strict;
    // The result set is cached now, so flipping the toggle must re-run the
    // query (exact-match changes which titles come back).
    if (_submitted && _query.trim().isNotEmpty) {
      submit();
      return;
    }
    notifyListeners();
  }

  void selectSite(String? site) {
    if (site == _site) return;
    _site = site;
    notifyListeners();
  }

  /// 顶栏田字按钮：在海报宫格与紧凑列表之间切换结果视图。
  void toggleGrid() {
    _grid = !_grid;
    notifyListeners();
  }

  /// Adds or removes one source from the fan-out, but never removes the last
  /// one: search needs at least one source to hit.
  ///
  /// [all] is passed in rather than held here because the source list lives in
  /// the store and can change while the page is open.
  void toggleSource(String id, Iterable<String> all) {
    final next = _sources == null ? all.toSet() : Set<String>.from(_sources!);
    if (next.contains(id)) {
      if (next.length == 1) return;
      next.remove(id);
    } else {
      next.add(id);
    }
    _sources = next;
    notifyListeners();
  }

  /// 取消全部 -- search must keep one source, so this leaves the current
  /// source ticked (falling back to the first when it is not in the list)
  /// instead of emptying the selection. The pill then flips to 选择全部,
  /// which calls [selectAllSources] to restore all of them.
  void clearSources(Iterable<String> all) {
    final ids = all.toList(growable: false);
    _sources = ids.isEmpty ? <String>{} : <String>{_fallbackSource(ids)};
    notifyListeners();
  }

  void selectAllSources() {
    _sources = null;
    notifyListeners();
  }

  /// Ticks every source in [ids] (e.g. the sources currently shown by a tab or
  /// a search filter), collapsing back to the "all" state when every source is
  /// on. [all] is the full searchable list, owned by the store.
  void selectSources(Iterable<String> ids, Iterable<String> all) {
    if (all.isEmpty) return;
    final next = _sources == null ? all.toSet() : Set<String>.from(_sources!);
    next.addAll(ids);
    _sources = next.length >= all.length ? null : next;
    notifyListeners();
  }

  /// Removes every source in [ids] from the fan-out, but never leaves zero:
  /// search needs at least one source to hit, so emptying the set falls back
  /// to the current source (or the first one).
  void deselectSources(Iterable<String> ids, Iterable<String> all) {
    final allIds = all.toList(growable: false);
    if (allIds.isEmpty) return;
    final next = _sources == null
        ? allIds.toSet()
        : Set<String>.from(_sources!);
    next.removeAll(ids);
    if (next.isEmpty) next.add(_fallbackSource(allIds));
    _sources = next.length >= allIds.length ? null : next;
    notifyListeners();
  }

  void clearQuery() {
    text.clear();
    setQuery('');
  }

  /// 选源弹框关闭后调用：选择相对 [previous] 真的变了、且当前已提交过搜索时，
  /// 按新选择自动重跑（对齐原版「勾选后关闭弹框自动重搜」），返回是否触发。
  ///
  /// 还没提交查询时不触发：页面显示的是空态或建议列表，没有结果可刷新，此时
  /// 改选源由用户下一次提交生效。站点胶囊一并回到「全部」——换源后原先选中的
  /// 站点可能已不在结果里。
  bool resubmitIfSelectionChanged(Set<String>? previous) {
    if (_disposed || !_open || !_submitted || _query.trim().isEmpty) {
      return false;
    }
    if (setEquals(
      _effectiveSelection(previous),
      _effectiveSelection(_sources),
    )) {
      return false;
    }
    _site = null;
    submit();
    return true;
  }

  /// null 表示「全部可搜索源」；把它与显式集合都折算成同一批源 id 再比较，
  /// 避免「全选」的 null 与逐个勾满的集合被当成不同选择。
  Set<String>? _effectiveSelection(Set<String>? selection) {
    final ids = sourceIds?.call().toSet();
    if (ids == null) return selection;
    return selection == null ? ids : selection.where(ids.contains).toSet();
  }

  /// The offline answer: the fixture catalogue when it is enabled, nothing
  /// otherwise. Synchronous so a build with [lcbDemoCatalogue] on can still
  /// answer without a runtime.
  SearchOutcome _offlineOutcome(String query) => _submitted && anySource
      ? searchCatalogue(
          query,
          strict: _strict,
          sites: sitesProvider?.call(_sources) ?? const [],
          demo: lcbDemoCatalogue,
        )
      : const SearchOutcome(hits: [], sites: []);

  /// Maps a set of spider search groups onto the same shape the page renders.
  /// Takes the accumulated groups so each newly-arrived site simply appends.
  SearchOutcome _fromSpiderGroups(List<SpiderSearchSite> groups) {
    final hits = <SearchHit>[];
    final summaries = <SearchSiteSummary>[];
    for (final group in groups) {
      // A site that answered with no matches must not surface as a `站点 0`
      // chip. Filtering here covers every upstream path (spider, CMS, script,
      // local library) in one place; those paths legitimately emit empty
      // groups to distinguish "searched, nothing found" from "never searched".
      if (group.items.isEmpty) continue;
      summaries.add(
        SearchSiteSummary(site: group.site, count: group.items.length),
      );
      for (final item in group.items) {
        hits.add(
          SearchHit(
            item: item,
            site: group.site,
            remarks: item.latest?.isNotEmpty == true ? item.latest! : '完结',
          ),
        );
      }
    }
    return SearchOutcome(hits: hits, sites: summaries);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelSearch();
    text.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// Makes [LcbSearch] reachable from the header and the content column.
class LcbSearchScope extends InheritedNotifier<LcbSearch> {
  const LcbSearchScope({
    super.key,
    required LcbSearch search,
    required super.child,
  }) : super(notifier: search);

  static LcbSearch of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LcbSearchScope>();
    assert(scope != null, 'LcbSearchScope missing above this widget');
    return scope!.notifier!;
  }
}
