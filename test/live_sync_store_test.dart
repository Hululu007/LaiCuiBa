import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/site_parser.dart';
import 'package:lai_cui_ba/services/store.dart';

List<SourceInfo> liveCards(AppStore store) =>
    store.sources.where((s) => s.id.startsWith('parent_live_')).toList();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('syncLiveSources creates one card per playlist', () async {
    final store = await AppStore.load();
    final n = await store.syncLiveSources('parent', '饭太硬', const [
      LiveEntry(name: '综合', url: 'http://a/x'),
      LiveEntry(name: '虎牙一起看', url: 'http://b/y'),
    ]);
    expect(n, 2);
    expect(liveCards(store).length, 2);
    expect(liveCards(store).map((s) => s.name).toList(), [
      '综合',
      '虎牙一起看',
    ]);
    expect(liveCards(store).every((s) => s.groupName == '饭太硬 直播'), isTrue);
  });

  test('re-checking the same config does not duplicate cards', () async {
    final store = await AppStore.load();
    const lives = [
      LiveEntry(name: '综合', url: 'http://a/x'),
      LiveEntry(name: 'YY轮播', url: 'http://b/y'),
    ];
    await store.syncLiveSources('parent', '饭太硬', lives);
    await store.syncLiveSources('parent', '饭太硬', lives);
    expect(liveCards(store).length, 2);
  });

  test('an address change updates the existing card in place', () async {
    final store = await AppStore.load();
    await store.syncLiveSources('parent', '饭太硬', const [
      LiveEntry(name: '综合', url: 'http://old/x'),
    ]);
    final before = liveCards(store).single;
    await store.syncLiveSources('parent', '饭太硬', const [
      LiveEntry(name: '综合', url: 'http://new/x'),
    ]);
    final after = liveCards(store).single;
    expect(liveCards(store).length, 1);
    expect(after.id, before.id);
    expect(after.url, 'http://new/x');
  });

  test('the config is the source of truth after a card is removed', () async {
    final store = await AppStore.load();
    await store.syncLiveSources('parent', '饭太硬', const [
      LiveEntry(name: '综合', url: 'http://a/x'),
      LiveEntry(name: 'YY轮播', url: 'http://b/y'),
    ]);
    // A removed card comes back on the next check while the config still
    // declares it -- same as the original re-reading its subscription.
    await store.removeSource('parent_live_0');
    await store.syncLiveSources('parent', '饭太硬', const [
      LiveEntry(name: '综合', url: 'http://a/x'),
    ]);
    expect(store.sources.any((s) => s.id == 'parent_live_0'), isTrue);
  });
}
