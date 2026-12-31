import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/search_state.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/cms_source.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/store.dart';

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
  });
}
