import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';

/// 聚合搜索：选中一个资源时，把同类型的其它资源也纳入搜索扇出。
/// 资源页自己的计数走 sitesForSelection，不能跟着变。
void main() {
  Future<AppStore> storeWithSources() async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'agg-a',
        type: 'tvbox',
        name: '同类型 A',
        url: '',
        sites: [SiteInfo(key: 'a', name: '站点 A')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'agg-b',
        type: 'tvbox',
        name: '同类型 B',
        url: '',
        sites: [SiteInfo(key: 'b', name: '站点 B')],
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'agg-live',
        type: 'live',
        name: '直播源',
        url: '',
        sites: [SiteInfo(key: 'c', name: '站点 C')],
      ),
    );
    return store;
  }

  test('off keeps the selection as-is', () async {
    final store = await storeWithSources();
    final names = store
        .sitesForSearch({'agg-a'}, aggregate: false)
        .map((s) => s.name)
        .toList();
    expect(names, ['站点 A']);
  });

  test('on widens to every source of the same type, not other types', () async {
    final store = await storeWithSources();
    final names = store
        .sitesForSearch({'agg-a'}, aggregate: true)
        .map((s) => s.name)
        .toList();
    expect(names, contains('站点 A'));
    expect(names, contains('站点 B'));
    // 种子豆儿猫源现在是 cat 身份，和 tvbox 不是同一类型，不该被聚合进来。
    expect(names, isNot(contains('「盘」多多')));
    expect(names, isNot(contains('站点 C'))); // live source stays out
  });

  test('all-sources selection is already aggregate', () async {
    final store = await storeWithSources();
    final names = store
        .sitesForSearch(null, aggregate: true)
        .map((s) => s.name)
        .toList();
    expect(names, contains('站点 A'));
    expect(names, contains('站点 C'));
  });

  test('aggregation never changes what the resource page counts', () async {
    final store = await storeWithSources();
    final before = store.sitesForSelection({'agg-a'}).map((s) => s.name).toList();
    store.sitesForSearch({'agg-a'}, aggregate: true);
    expect(store.sitesForSelection({'agg-a'}).map((s) => s.name).toList(), before);
    expect(before, ['站点 A']);
  });
}
