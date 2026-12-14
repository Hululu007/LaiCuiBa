import 'dart:async';

import '../models/models.dart';
import 'source_catalogue.dart';
import 'source_host.dart';
import 'spider_client.dart';
import 'tvbox_source.dart';

/// Why a TVBox source produced no rails, in the user's words.
///
/// The blanket 「这个源这次没答上来」 covered two different problems: the 8s
/// budget expired (the source is slow or blocked -- retrying later or another
/// network helps) and the compat host refused or dropped the call (the
/// environment itself needs a look). Naming which one it was is the whole
/// point of the failure branch, so the reason is carried through instead of
/// being folded back into one sentence.
String tvboxHomeFailure(
  Object? error, {
  String siteName = '',
  Duration budget = TvBoxCatalogue.pageTimeout,
}) {
  final reason = switch (error) {
    TimeoutException() => '在 ${_budgetText(budget)}内没有响应',
    SourceHostException(:final message) => message,
    // An unparsed body, a crashed spider and a null answer stay unnamed: the
    // text would be noise, and 「没答上来」 is already accurate for them.
    _ => null,
  };
  if (reason == null) return '这个源这次没答上来';
  return siteName.isEmpty ? reason : '$siteName $reason';
}

String _budgetText(Duration budget) => budget.inSeconds >= 1
    ? '${budget.inSeconds} 秒'
    : '${budget.inMilliseconds} 毫秒';

/// Turns a TVBox source into the rails the home page draws.
///
/// The original asks the spider for its categories once, then fetches a
/// category only when the user opens it. Our home has no tabs, so it shows
/// rails from several categories at once -- but fetching all of them up front
/// made the first paint wait for every category in one serial JNI worker. This
/// class keeps the category list and a cursor: [load] takes the first few, and
/// [loadMore] takes the next batch when the page scrolls to the bottom. One
/// instance belongs to one source+site; the store keeps it so [loadMore]
/// continues where [load] left off.
class TvBoxCatalogue {
  TvBoxCatalogue(this.source, {this.siteName = ''});

  final TvBoxSource source;

  /// The site the rails came from, printed when there are none, so the page can
  /// say 「某某」的分类下没片单 instead of blaming the app.
  final String siteName;

  /// Rails shown, matching [SourceCatalogue.maxSections].
  static const maxSections = 20;

  /// Titles per rail, matching [SourceCatalogue.maxItemsPerSection].
  static const maxItemsPerSection = 24;

  /// Categories fetched for the first paint. Enough to fill a phone screen and
  /// give the hero carousel titles, without making the user wait for all of
  /// them the way the old up-front fan-out did.
  static const firstBatch = 5;

  /// Categories appended each time the page reaches the bottom.
  static const nextBatch = 4;

  /// A category call that stalls must not hold the page. Slightly longer than
  /// the 猫源 budget: a TVBox source typically parses an HTML page itself.
  static const pageTimeout = Duration(seconds: 8);

  static const _emptyPage = SpiderList(
    items: [],
    page: 1,
    pageCount: 1,
    total: 0,
  );

  List<SpiderClass>? _picked;
  int _cursor = 0;

  /// First error behind the categories of the round [load] is running: keeps
  /// 「没答上来」 from masquerading as 「分类下没有片单」 when the calls actually
  /// died (host refused, budget expired).
  Object? _pageFailure;

  /// True when [loadMore] still has categories left to fetch.
  bool get hasMore => _picked != null && _cursor < _picked!.length;

  /// First page: ask the source for its categories once, then fetch only the
  /// first [count] of them.
  Future<CatalogueFeed> load({int count = firstBatch}) async {
    // "No answer" and "answered with no categories" are different. A config
    // panel source (and any source whose category list is temporarily empty)
    // legitimately answers `class: []`; treating that as a failed refresh made
    // the home page flash 「这次没答上来 / 重试」 on every revisit even though
    // nothing was broken. Only a null answer or a host error is a failure.
    Object? failure;
    final home = await _guard<SpiderHome?>(
      () => source.homeFull(),
      null,
      onError: (error) => failure = error,
    );
    if (home == null) {
      return CatalogueFeed.failure(
        tvboxHomeFailure(failure, siteName: siteName),
        siteName: siteName,
      );
    }
    final classes = home.classes;
    if (classes.isEmpty) {
      return CatalogueFeed(
        sections: const [],
        siteName: siteName,
        note: '这个源没有返回分类',
      );
    }
    _picked = classes.take(maxSections).toList();
    _cursor = 0;
    final feed = await _takeNext(count);
    // An empty first batch is a real answer worth naming: without it the page
    // just looks blank and the user cannot tell the source from the app. When
    // the calls died rather than answered, say that instead -- 「分类下暂时没有
    // 片单」 would send the user looking for content that was never fetched.
    if (feed.sections.isEmpty && feed.error == null) {
      final failed = _pageFailure;
      return CatalogueFeed(
        sections: const [],
        siteName: siteName,
        error: failed != null
            ? tvboxHomeFailure(failed, siteName: siteName)
            : '$siteName 的前 ${_picked!.length} 个分类下暂时没有片单',
      );
    }
    return feed;
  }

  /// Append the next batch of categories. Returns only the newly fetched rails
  /// so the caller can append them; null means everything has been loaded.
  Future<CatalogueFeed?> loadMore({int count = nextBatch}) async {
    if (!hasMore) return null;
    return _takeNext(count);
  }

  Future<CatalogueFeed> _takeNext(int count) async {
    final picked = _picked!;
    final end = (_cursor + count).clamp(0, picked.length);
    final slice = picked.sublist(_cursor, end);
    _pageFailure = null;
    final pages = await Future.wait([
      for (final entry in slice)
        _guard(
          () => source.category(entry.typeId),
          _emptyPage,
          onError: (error) => _pageFailure ??= error,
        ),
    ]);
    _cursor = end;

    final sections = <HomeSection>[];
    for (var i = 0; i < slice.length; i++) {
      final items = pages[i].items
          .take(maxItemsPerSection)
          .toList(growable: false);
      if (items.isEmpty) continue;
      sections.add(
        HomeSection(
          title: slice[i].name,
          items: items,
          typeId: slice[i].typeId,
        ),
      );
    }
    return CatalogueFeed(sections: sections, siteName: siteName);
  }

  /// One dead category must not fail the page; a stall reads as "no data".
  /// [onError] is how the caller still learns what went wrong, so the page can
  /// name the failure instead of assuming the source had nothing to show.
  Future<T> _guard<T>(
    Future<T> Function() body,
    T fallback, {
    void Function(Object error)? onError,
  }) async {
    try {
      return await body().timeout(pageTimeout);
    } on Object catch (error) {
      onError?.call(error);
      return fallback;
    }
  }
}
