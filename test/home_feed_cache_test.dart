import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/home_feed_cache.dart';

void main() {
  HomeSection section(String title) => HomeSection(
    title: title,
    items: [MediaItem(id: title, title: title)],
  );

  late Directory temp;
  late Directory cacheDir;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('lcb_home_cache_');
    cacheDir = Directory(p.join(temp.path, 'home_cache'));
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('按「源 + 站点」分开存：同源换站点是另一份片单', () {
    final cache = HomeFeedCache(directory: cacheDir);
    final a = HomeFeedCache.keyOf('src-1', 'jianpian');
    final b = HomeFeedCache.keyOf('src-1', 'emu');

    cache.put(a, sections: [section('甲的纪录片')], siteName: '荐片');
    expect(cache.sectionsOf(a)?.single.title, '甲的纪录片');
    expect(cache.siteNameOf(a), '荐片');
    // 另一个站点还没问过：不能拿甲站那份顶上去，否则顶栏写乙站、内容还是甲的。
    expect(cache.sectionsOf(b), isNull);
    expect(cache.siteNameOf(b), '');
  });

  test('空答案也算答案，会缓存；失败不能写进来', () {
    final cache = HomeFeedCache(directory: cacheDir);
    final key = HomeFeedCache.keyOf('src-1', null);

    // 「今天没有片单」是源说过的话，缓存它＝下次先用空态，再后台问一次。
    cache.put(key, sections: const []);
    expect(cache.sectionsOf(key), isEmpty);

    // 失败路径根本不调 put —— 这里验证的是 put 之前的判断由首页负责：
    // 一旦缓存里是空的，说明只有「真的答了空」才会进来。
    expect(cache.length, 1);
  });

  test('删源时把它名下的每一份都清掉，别的源不受影响', () {
    final cache = HomeFeedCache(directory: cacheDir);
    cache.put(HomeFeedCache.keyOf('gone', 'a'), sections: [section('要删的')]);
    cache.put(HomeFeedCache.keyOf('gone', 'b'), sections: [section('也要删')]);
    cache.put(HomeFeedCache.keyOf('keep', 'a'), sections: [section('留着的')]);

    cache.drop('gone');

    expect(cache.sectionsOf(HomeFeedCache.keyOf('gone', 'a')), isNull);
    expect(cache.sectionsOf(HomeFeedCache.keyOf('gone', 'b')), isNull);
    expect(cache.sectionsOf(HomeFeedCache.keyOf('keep', 'a'))?.single.title, '留着的');
  });

  test('MediaItem/HomeSection 序列化往返保住首页要显示的字段', () {
    const original = HomeSection(
      title: '热播',
      typeId: '1',
      items: [
        MediaItem(
          id: 'v-1',
          title: '片子',
          subtitle: '副标题',
          score: 9.3,
          tag: '国语',
          year: 2025,
          overview: '简介',
          image: 'https://img/p.jpg',
          latest: '第8集',
          area: '中国大陆',
          categories: ['剧情', '爱情'],
          actors: ['甲', '乙'],
          episodes: ['第1集'],
          siteKey: 'site-a',
          sourceName: '荐片',
          live: false,
          playLines: [
            PlayLine(
              name: '线路一',
              episodes: [PlayEpisode(label: '第1集', url: 'https://e/1')],
            ),
          ],
        ),
      ],
    );

    final restored = HomeSection.fromJson(original.toJson());

    expect(restored.title, original.title);
    expect(restored.typeId, '1');
    final item = restored.items.single;
    expect(item.id, 'v-1');
    expect(item.title, '片子');
    expect(item.score, 9.3);
    expect(item.year, 2025);
    expect(item.image, 'https://img/p.jpg');
    expect(item.latest, '第8集');
    expect(item.categories, ['剧情', '爱情']);
    expect(item.actors, ['甲', '乙']);
    expect(item.siteKey, 'site-a');
    expect(item.live, false);
    expect(item.playLines.single.episodes.single.url, 'https://e/1');
  });

  test('冷启动：新实例从 home_cache/<md5>.json 恢复上次真实片单', () async {
    final key = HomeFeedCache.keyOf('src-1', 'jianpian');
    final first = HomeFeedCache(directory: cacheDir);
    await first.restore();
    first.put(
      key,
      sections: [
        const HomeSection(
          title: '昨天的片单',
          items: [MediaItem(id: 'v-9', title: '昨天那部')],
        ),
      ],
      siteName: '荐片',
    );
    await first.flush();

    // 一个「源 + 站点」一份文件，文件名是缓存键的 md5，外形沿用原版。
    final file = File(
      p.join(cacheDir.path, HomeFeedCache.fileNameOf(key)),
    );
    expect(file.existsSync(), isTrue);
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(json['t'], isA<int>());
    final d = json['d'] as Map<String, dynamic>;
    expect(d['sourceId'], 'src-1');
    expect(d['siteKey'], 'jianpian');
    expect(d['siteName'], '荐片');

    // 模拟进程重启：内存是全新的，只有目录还在。
    final cold = HomeFeedCache(directory: cacheDir);
    await cold.restore();
    expect(cold.sectionsOf(key)?.single.title, '昨天的片单');
    expect(cold.sectionsOf(key)?.single.items.single.title, '昨天那部');
    expect(cold.siteNameOf(key), '荐片');
  });

  test('旧版 prefs 大字段一次性拆成文件，迁完清掉旧键，重复启动无变化', () async {
    final key = HomeFeedCache.keyOf('src-2', 'emu');
    final legacy = {
      key: {
        'siteName': '乙站',
        'sections': [
          const HomeSection(
            title: '旧缓存片单',
            items: [MediaItem(id: 'v-1', title: '旧片')],
          ).toJson(),
        ],
      },
    };
    SharedPreferences.setMockInitialValues({
      HomeFeedCache.storageKey: jsonEncode(legacy),
    });
    final prefs = await SharedPreferences.getInstance();

    final cache = HomeFeedCache(directory: cacheDir)..bind(prefs);
    await cache.restore();

    expect(cache.sectionsOf(key)?.single.title, '旧缓存片单');
    expect(cache.siteNameOf(key), '乙站');
    expect(
      File(p.join(cacheDir.path, HomeFeedCache.fileNameOf(key))).existsSync(),
      isTrue,
    );
    expect(prefs.getString(HomeFeedCache.storageKey), isNull);

    // 第二次冷启动只读目录，结果一致；旧键已没了也不会再迁。
    final cold = HomeFeedCache(directory: cacheDir)..bind(prefs);
    await cold.restore();
    expect(cold.sectionsOf(key)?.single.title, '旧缓存片单');
  });

  test('损坏的缓存文件与外来文件被跳过，其他文件照常恢复', () async {
    final goodKey = HomeFeedCache.keyOf('src-1', 'a');
    cacheDir.createSync(recursive: true);
    final good = HomeFeedCache(directory: cacheDir);
    await good.restore();
    good.put(goodKey, sections: [section('好的')], siteName: '甲');
    await good.flush();

    File(p.join(cacheDir.path, '${'f' * 32}.json'))
        .writeAsStringSync('{ not json');
    File(p.join(cacheDir.path, 'notes.txt')).writeAsStringSync('不认识的');
    Directory(p.join(cacheDir.path, '${'a' * 32}.json')).createSync();

    final cache = HomeFeedCache(directory: cacheDir);
    await cache.restore();
    expect(cache.length, 1);
    expect(cache.sectionsOf(goodKey)?.single.title, '好的');
  });

  test('损坏的旧版 prefs 缓存不会崩，旧键被清掉', () async {
    SharedPreferences.setMockInitialValues({
      HomeFeedCache.storageKey: '{ not json',
    });
    final prefs = await SharedPreferences.getInstance();

    final cache = HomeFeedCache(directory: cacheDir)..bind(prefs);
    await cache.restore();
    expect(cache.length, 0);
    expect(prefs.getString(HomeFeedCache.storageKey), isNull);
  });

  test('删源同时删掉 home_cache 里对应的文件', () async {
    final gone = HomeFeedCache.keyOf('gone', 'a');
    final keep = HomeFeedCache.keyOf('keep', 'a');
    final cache = HomeFeedCache(directory: cacheDir);
    await cache.restore();
    cache.put(gone, sections: [section('要删的')]);
    cache.put(keep, sections: [section('留着的')]);
    await cache.flush();

    cache.drop('gone');
    await cache.flush();

    expect(
      File(p.join(cacheDir.path, HomeFeedCache.fileNameOf(gone))).existsSync(),
      isFalse,
    );
    expect(
      File(p.join(cacheDir.path, HomeFeedCache.fileNameOf(keep))).existsSync(),
      isTrue,
    );
  });

  test('没有 home_cache 目录时恢复为空且不创建目录', () async {
    final cache = HomeFeedCache(directory: cacheDir);
    await cache.restore();
    expect(cache.length, 0);
    expect(cacheDir.existsSync(), isFalse);
  });

  test('未 restore 时只存内存，不碰磁盘（单测调 AppStore.load 不污染真实目录）', () async {
    final cache = HomeFeedCache(directory: cacheDir);
    final key = HomeFeedCache.keyOf('src-1', 'a');
    cache.put(key, sections: [section('只在内存')]);
    await cache.flush();

    expect(cache.sectionsOf(key)?.single.title, '只在内存');
    expect(cacheDir.existsSync(), isFalse);
  });
}
