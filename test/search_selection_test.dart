import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/search_state.dart';
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/cms_source.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/spider_session.dart' show SpiderSearchSite;
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/search_sources_dialog.dart';

/// CMS 客户端替身：搜索返回一条带站点 key 的结果，用来判断哪些源真的被打到。
class _EchoCmsSource extends CmsSource {
  _EchoCmsSource(super.site, {this.delay = Duration.zero});

  final Duration delay;

  @override
  Future<SpiderList> search(
    String keyword, {
    String page = '1',
    bool strict = false,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return SpiderList(
      items: [
        MediaItem(id: '${site.key}-hit', title: keyword, siteKey: site.key),
      ],
      page: 1,
      pageCount: 1,
      total: 1,
    );
  }

  @override
  void close() {}
}

/// 搜索选源：默认当前源、取消全部保留当前源、选中的源真正决定真实搜索扇出。
void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppStore.seedSampleUserData = false;
  });

  Future<AppStore> storeWithTwoCmsSources() async {
    SharedPreferences.setMockInitialValues({'seeded': true});
    final store = await AppStore.load();
    store.cmsClientBuilder = (site) => _EchoCmsSource(
      site,
      delay: site.key == 'slow'
          ? const Duration(milliseconds: 40)
          : Duration.zero,
    );
    await store.addSource(
      const SourceInfo(
        id: 'src-a',
        type: 'tvbox',
        name: '源 A',
        url: 'https://example.invalid/a.json',
        sites: [
          SiteInfo(
            key: 'site-a',
            name: '甲站',
            type: 'cms',
            api: 'https://a.example/api.php/provide/vod',
          ),
        ],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'src-b',
        type: 'tvbox',
        name: '源 B',
        url: 'https://example.invalid/b.json',
        sites: [
          SiteInfo(
            key: 'slow',
            name: '乙站',
            type: 'cms',
            api: 'https://b.example/api.php/provide/vod',
          ),
        ],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'live-src',
        type: 'live',
        name: '直播源',
        url: 'https://example.invalid/live.m3u',
      ),
    );
    await store.selectSource('src-a');
    return store;
  }

  LcbSearch wireSearch(
    AppStore store, {
    void Function(Set<String>? selection)? onStream,
  }) {
    return LcbSearch(
      sourceIds: () =>
          store.searchableSources.map((source) => source.id).toList(),
      currentSourceId: () => store.currentSource?.id,
      sitesProvider: (selection) => store.sitesForSearch(
        selection,
        mode: store.settings.aggregateSearchMode,
      ),
      realSearchStream: (keyword, {strict = false, onProgress, selection}) {
        onStream?.call(selection);
        return store.searchRealStreamFor(
          selection,
          keyword,
          strict: strict,
          onProgress: onProgress,
        );
      },
      canReachSource: (selection) => store.canSearchRealFor(selection),
      unavailableReason: (selection) =>
          store.searchUnavailableReasonFor(selection),
    );
  }

  Future<void> waitIdle(LcbSearch search) async {
    for (var i = 0; i < 200 && search.loading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(search.loading, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  group('AppStore search fan-out by selection', () {
    test('explicit selection only asks the picked source', () async {
      final store = await storeWithTwoCmsSources();
      final groups = await store.searchRealStreamFor({
        'src-a',
      }, '尚公主')!.toList();
      expect(groups.map((group) => group.site), ['甲站']);
      expect(store.sourcesForSearch({'src-a'}).map((s) => s.id), ['src-a']);
    });

    test('two picked sources merge and accumulate progress', () async {
      final store = await storeWithTwoCmsSources();
      final progress = <String>[];
      final groups = await store
          .searchRealStreamFor(
            {'src-a', 'src-b'},
            '尚公主',
            onProgress: (done, total) => progress.add('$done/$total'),
          )!
          .toList()
          .timeout(const Duration(seconds: 2));
      expect(groups.map((group) => group.site).toSet(), {'甲站', '乙站'});
      expect(progress, contains('1/2'));
      expect(progress.last, '2/2');
    });

    test('null selection searches every searchable source', () async {
      final store = await storeWithTwoCmsSources();
      expect(store.sourcesForSearch(null).map((source) => source.id), [
        'src-a',
        'src-b',
      ]);
      final groups = await store.searchRealStreamFor(null, '尚公主')!.toList();
      expect(groups.map((group) => group.site).toSet(), {'甲站', '乙站'});
    });

    test(
      'aggregate mode widens an explicit selection within its family',
      () async {
        final store = await storeWithTwoCmsSources();
        expect(
          (await store.searchRealStreamFor({
            'src-a',
          }, '尚公主')!.toList()).map((group) => group.site),
          ['甲站'],
        );
        await store.updateSettings(
          store.settings.copyWith(aggregateSearchMode: 'tvbox'),
        );
        expect(store.sourcesForSearch({'src-a'}).map((source) => source.id), [
          'src-a',
          'src-b',
        ]);
        final groups = await store.searchRealStreamFor({
          'src-a',
        }, '尚公主')!.toList();
        expect(groups.map((group) => group.site).toSet(), {'甲站', '乙站'});
      },
    );

    test('a live source is never fanned out and says why', () async {
      final store = await storeWithTwoCmsSources();
      expect(store.sourcesForSearch({'live-src'}), isEmpty);
      expect(store.searchRealStreamFor({'live-src'}, '尚公主'), isNull);
      expect(
        store.searchUnavailableReasonFor({'live-src'}),
        SearchUnavailableReason.liveSource,
      );
    });

    test('unavailable reason follows the selection', () async {
      final store = await storeWithTwoCmsSources();
      await store.addSource(
        const SourceInfo(
          id: 'src-cat',
          type: 'cat',
          name: '猫源',
          url: 'https://example.invalid/index.js',
        ),
      );
      store.spider = null;
      expect(
        store.searchUnavailableReasonFor({'src-cat'}),
        SearchUnavailableReason.missingRuntime,
      );
      expect(store.canSearchRealFor({'src-cat'}), isFalse);
      // 同时选中一个能跑的 CMS 源时，整体仍可搜索。
      expect(
        store.searchUnavailableReasonFor({'src-cat', 'src-a'}),
        SearchUnavailableReason.none,
      );
      expect(store.canSearchRealFor({'src-cat', 'src-a'}), isTrue);
    });
  });

  group('LcbSearch source selection', () {
    test('open ticks only the current source', () async {
      final store = await storeWithTwoCmsSources();
      await store.selectSource('src-b');
      final search = wireSearch(store);
      search.open();
      expect(search.selection, {'src-b'});
      expect(search.isSourceSelected('src-b'), isTrue);
      expect(search.isSourceSelected('src-a'), isFalse);
      expect(search.allSourcesSelected(['src-a', 'src-b']), isFalse);
    });

    test(
      'a live current source falls back to the first searchable one',
      () async {
        final store = await storeWithTwoCmsSources();
        await store.selectSource('live-src');
        final search = wireSearch(store);
        search.open();
        expect(search.selection, {'src-a'});
      },
    );

    test('取消全部 keeps the current source as fallback', () async {
      final store = await storeWithTwoCmsSources();
      await store.selectSource('src-b');
      final search = wireSearch(store);
      search.open();
      search.selectAllSources();
      expect(search.selection, isNull);
      search.clearSources(const ['src-a', 'src-b']);
      expect(search.selection, {'src-b'});
    });

    test(
      'deselecting the last tick falls back to the current source',
      () async {
        final store = await storeWithTwoCmsSources();
        await store.selectSource('src-b');
        final search = wireSearch(store);
        search.open();
        search.deselectSources(const ['src-b'], const ['src-a', 'src-b']);
        expect(search.selection, {'src-b'});
      },
    );

    test('submit searches only the ticked source', () async {
      final store = await storeWithTwoCmsSources();
      await store.selectSource('src-b');
      final seen = <Set<String>?>[];
      final search = wireSearch(store, onStream: seen.add);
      search.open();
      search.setQuery('尚公主');
      search.submit();
      await waitIdle(search);
      expect(seen, [
        {'src-b'},
      ]);
      expect(search.outcome.sites.map((site) => site.site), ['乙站']);
      expect(search.outcome.hits.single.item.siteKey, 'slow');
    });

    test('ticking a second source widens the same query', () async {
      final store = await storeWithTwoCmsSources();
      final search = wireSearch(store);
      search.open();
      search.toggleSource('src-b', const ['src-a', 'src-b']);
      expect(search.selection, {'src-a', 'src-b'});
      search.setQuery('尚公主');
      search.submit();
      await waitIdle(search);
      expect(search.outcome.sites.map((site) => site.site).toSet(), {
        '甲站',
        '乙站',
      });
    });

    test(
      'closing the picker after changing the selection re-runs the query',
      () async {
        final store = await storeWithTwoCmsSources();
        final seen = <Set<String>?>[];
        final search = wireSearch(store, onStream: seen.add);
        addTearDown(search.dispose);
        search.open();
        search.setQuery('尚公主');
        search.submit();
        await waitIdle(search);
        expect(seen, [
          {'src-a'},
        ]);

        // 未改选择：关闭弹框不重搜。
        final before = search.selection;
        expect(search.resubmitIfSelectionChanged(before), isFalse);
        expect(seen, hasLength(1));

        // 改选后关闭：按新选择重跑，原站点胶囊回到「全部」。
        search.selectSite('甲站');
        search.toggleSource('src-b', const ['src-a', 'src-b']);
        expect(search.resubmitIfSelectionChanged(before), isTrue);
        await waitIdle(search);
        expect(seen, [
          {'src-a'},
          {'src-a', 'src-b'},
        ]);
        expect(search.site, isNull);
        expect(search.outcome.sites.map((site) => site.site).toSet(), {
          '甲站',
          '乙站',
        });
      },
    );

    test(
      'closing the picker before submitting does not start a search',
      () async {
        final store = await storeWithTwoCmsSources();
        final seen = <Set<String>?>[];
        final search = wireSearch(store, onStream: seen.add);
        addTearDown(search.dispose);
        search.open();
        search.setQuery('尚公主');
        final before = search.selection;
        search.toggleSource('src-b', const ['src-a', 'src-b']);
        expect(search.resubmitIfSelectionChanged(before), isFalse);
        expect(search.submitted, isFalse);
        expect(seen, isEmpty);
      },
    );

    test('全选与逐个勾满视为同一选择，不触发重搜', () async {
      final store = await storeWithTwoCmsSources();
      final seen = <Set<String>?>[];
      final search = wireSearch(store, onStream: seen.add);
      addTearDown(search.dispose);
      search.open();
      search.setQuery('尚公主');
      search.submit();
      await waitIdle(search);
      // 默认只勾 src-a，勾上 src-b 后显式集合等于全部可搜索源，与 null 等价。
      search.toggleSource('src-b', const ['src-a', 'src-b']);
      expect(search.selection, {'src-a', 'src-b'});
      expect(search.resubmitIfSelectionChanged(null), isFalse);
      expect(seen, hasLength(1));
    });
  });

  group('asTerminatingSearchStream contract', () {
    test('an error-only stream ends cleanly with no events', () async {
      // 只发 error 不发 done 的流：包装后必须正常收尾，否则搜索页会永远
      // 停在加载态。这条用例就是合并层终止契约的回归保护。
      final stream = AppStore.asTerminatingSearchStream(
        Stream<SpiderSearchSite>.error(Exception('dead spider')),
      );
      final events = <SpiderSearchSite>[];
      var closed = false;
      final completer = Completer<void>();
      stream.listen(
        events.add,
        onError: (Object _) {},
        onDone: () {
          closed = true;
          completer.complete();
        },
      );
      await completer.future.timeout(const Duration(seconds: 2));
      expect(events, isEmpty);
      expect(closed, isTrue);
    });

    test('an error mid-stream keeps earlier events and ends cleanly', () async {
      final controller = StreamController<SpiderSearchSite>();
      final stream = AppStore.asTerminatingSearchStream(controller.stream);
      final events = <SpiderSearchSite>[];
      var closed = false;
      final completer = Completer<void>();
      stream.listen(
        events.add,
        onError: (Object _) {},
        onDone: () {
          closed = true;
          completer.complete();
        },
      );
      const site = SpiderSearchSite(site: '甲站', items: []);
      controller.add(site);
      await Future<void>.delayed(Duration.zero);
      controller.addError(Exception('mid-stream'));
      // error 即终止：无需底层 close，包装流自己就把 done 补上了。
      await completer.future.timeout(const Duration(seconds: 2));
      expect(events, [site]);
      expect(closed, isTrue);
    });
  });

  testWidgets('defers the re-search until the picker sheet is dismissed', (
    tester,
  ) async {
    final store = await storeWithTwoCmsSources();
    final seen = <Set<String>?>[];
    final search = LcbSearch(
      sourceIds: () =>
          store.searchableSources.map((source) => source.id).toList(),
      currentSourceId: () => store.currentSource?.id,
      realSearchStream: (keyword, {strict = false, onProgress, selection}) {
        seen.add(selection);
        return const Stream<SpiderSearchSite>.empty();
      },
      canReachSource: (_) => true,
    );
    addTearDown(search.dispose);
    search.open();
    search.setQuery('尚公主');
    search.submit();
    expect(seen, [
      {'src-a'},
    ]);

    await tester.pumpWidget(
      StoreScope(
        store: store,
        child: LcbSearchScope(
          search: search,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showSearchSourcesSheet(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(searchSourcesSheetKey), findsOneWidget);

    // 勾选期间不重搜，只在关闭弹框后重跑一次。
    await tester.tap(find.text('源 B'));
    await tester.pump();
    expect(seen, hasLength(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(searchSourcesSheetKey), findsNothing);
    expect(seen, [
      {'src-a'},
      {'src-a', 'src-b'},
    ]);
  });
}
