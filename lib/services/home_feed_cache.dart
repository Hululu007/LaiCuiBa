import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'local_script_store.dart' show appDataDirectory;

/// 首页片单的本地缓存，按「源 + 站点」分开存。
///
/// 首页是唯一一个会因为「切走再切回来」而重跑一次源的页面：猫源一回合要走
/// node 子进程，脚本源要跑 Python，慢的时候回到首页就是一片白。原版为此留了
/// `services/home_cache.dart`——先用上次那份把页面铺满，再在后台重取一次。
///
/// 只存源真的答上来的那份（包括「今天没有片单」这种空答案）。失败不缓存，
/// 所以缓存里出现的每一行都是源说过的话，不是占位数据。
///
/// 落盘布局跟原版一致：`<数据根>/home_cache/<md5(源|站点)>.json`，一份
/// 「源 + 站点」一个文件，文件外形沿用原版的 `{"t": 毫秒时间戳, "d": {...}}`。
/// 旧版把所有片单塞在 SharedPreferences 的 `homeFeedCache` 一个字符串里，
/// [restore] 会把它拆成文件后删掉旧键。冷启动由启动入口等待 [restore]，首页
/// 第一帧就能看见真实片单，而不必等一轮 JNI + 网络（jar 源这一轮最长
/// 20 个分类 × 8s）。
class HomeFeedCache {
  HomeFeedCache({Directory? directory}) : _dirOverride = directory;

  /// 旧版 SharedPreferences 键，只在 [restore] 迁移时读取，不再是落盘位置。
  static const storageKey = 'homeFeedCache';

  /// 首页片单缓存目录名（数据根下），对齐原版。
  static const folderName = 'home_cache';

  /// 原版文件名：32 位小写十六进制 + `.json`。
  static final RegExp _cacheFile = RegExp(r'^[0-9a-f]{32}\.json$');

  final Directory? _dirOverride;
  final Map<String, _CachedFeed> _feeds = {};
  SharedPreferences? _prefs;
  bool _attached = false;
  Future<void> _writes = Future.value();

  /// 记下 prefs 引用，[restore] 迁移旧版大字段时用。真正的读取在 [restore]：
  /// 它要读目录，由启动入口显式等待；`AppStore.load()` 被大量单测调用，
  /// 不能在那里碰磁盘。
  void bind(SharedPreferences prefs) {
    _prefs = prefs;
  }

  Directory get _directory =>
      _dirOverride ?? Directory(p.join(appDataDirectory().path, folderName));

  /// 「源 + 站点」对应的缓存文件名。用缓存键的 md5 而不是直接拿键拼，既避开
  /// 键里的 `|` 与站点名里的非法文件名字符，也和原版全十六进制命名一致。
  static String fileNameOf(String key) =>
      '${md5.convert(utf8.encode(key))}.json';

  /// 从 [directory]（默认 `<数据根>/home_cache`）恢复上次的片单，并把旧版
  /// prefs 里的 `homeFeedCache` 一次性拆成文件。单个文件损坏或目录读不动都
  /// 只当没有，不能让启动失败。
  Future<void> restore({Directory? directory}) async {
    final dir = directory ?? _directory;
    await _loadDirectory(dir);
    final prefs = _prefs;
    if (prefs != null) await _migrateLegacyPrefs(prefs, dir);
    _attached = true;
  }

  Future<void> _loadDirectory(Directory dir) async {
    List<FileSystemEntity> entries;
    try {
      if (!await dir.exists()) return;
      entries = await dir.list().toList();
    } on Object {
      return;
    }
    for (final entry in entries) {
      if (entry is! File) continue;
      if (!_cacheFile.hasMatch(p.basename(entry.path))) continue;
      try {
        final decoded = jsonDecode(await entry.readAsString());
        if (decoded is! Map) continue;
        final d = decoded['d'];
        if (d is! Map) continue;
        final sourceId = d['sourceId'];
        if (sourceId is! String || sourceId.isEmpty) continue;
        final siteKey = d['siteKey'] is String ? d['siteKey'] as String : '';
        final sections = (d['sections'] as List?)
                ?.map(
                  (e) =>
                      HomeSection.fromJson((e as Map).cast<String, dynamic>()),
                )
                .toList(growable: false) ??
            const <HomeSection>[];
        _feeds[keyOf(sourceId, siteKey.isEmpty ? null : siteKey)] =
            _CachedFeed(sections, '${d['siteName'] ?? ''}');
      } on Object {
        // 损坏或外来文件：跳过，不能让一条坏缓存挡住启动。
      }
    }
  }

  Future<void> _migrateLegacyPrefs(
    SharedPreferences prefs,
    Directory dir,
  ) async {
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return;
    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(raw) as Map<String, dynamic>;
    } on Object {
      // 坏掉的旧缓存没有迁移价值，直接丢掉旧键。
      await _removeLegacyKey(prefs);
      return;
    }
    var allWritten = true;
    for (final entry in decoded.entries) {
      if (entry.value is! Map) continue;
      final saved = (entry.value as Map).cast<String, dynamic>();
      final key = entry.key;
      // 目录里已有同键的更新答案时不覆盖，旧字段只补缺。
      if (_feeds.containsKey(key)) continue;
      final sections = (saved['sections'] as List?)
              ?.map(
                (e) =>
                    HomeSection.fromJson((e as Map).cast<String, dynamic>()),
              )
              .toList(growable: false) ??
          const <HomeSection>[];
      final feed = _CachedFeed(sections, '${saved['siteName'] ?? ''}');
      _feeds[key] = feed;
      final ok = await _writeFeed(dir, key, feed);
      if (!ok) allWritten = false;
    }
    // 全部落成文件才删旧键；写不动就留着，下次启动再迁。
    if (allWritten) await _removeLegacyKey(prefs);
  }

  Future<void> _removeLegacyKey(SharedPreferences prefs) async {
    try {
      await prefs.remove(storageKey);
    } on Object {
      // 删不掉下次启动再试，不影响使用。
    }
  }

  /// 写穿。只有成功的答案会走 [put]，所以每一行都是源说过的话。某个源这次
  /// 没出现也保留它那份——删源才会显式走 [drop]。
  void put(
    String key, {
    required List<HomeSection> sections,
    String siteName = '',
  }) {
    final feed = _CachedFeed(sections, siteName);
    _feeds[key] = feed;
    if (!_attached) return;
    final dir = _directory;
    _schedule(() => _writeFeed(dir, key, feed));
  }

  /// 删源时把它名下（该源 × 所有站点）的缓存清掉，别的源不受影响。
  void drop(String sourceId) {
    final removed = _feeds.keys
        .where((key) => key.startsWith('$sourceId|'))
        .toList(growable: false);
    if (removed.isEmpty) return;
    for (final key in removed) {
      _feeds.remove(key);
    }
    if (!_attached) return;
    final dir = _directory;
    _schedule(() async {
      for (final key in removed) {
        await _deleteFeed(dir, key);
      }
    });
  }

  /// 落盘任务按调用顺序串行，避免同键的 put/drop 乱序；
  /// 失败都吞在任务里，不把异常漏给页面。
  void _schedule(Future<void> Function() task) {
    _writes = _writes.then((_) => task()).catchError((Object _) {});
  }

  /// 等已排队的落盘任务跑完（测试断言文件内容前用；生产里都是异步写）。
  Future<void> flush() => _writes;

  Future<bool> _writeFeed(Directory dir, String key, _CachedFeed feed) async {
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File(p.join(dir.path, fileNameOf(key)));
      await file.writeAsString(jsonEncode(_envelope(key, feed)), flush: true);
      return true;
    } on Object {
      // 缓存写不进去不能影响页面。
      return false;
    }
  }

  Future<void> _deleteFeed(Directory dir, String key) async {
    try {
      final file = File(p.join(dir.path, fileNameOf(key)));
      if (await file.exists()) await file.delete();
    } on Object {
      // 删不掉下次再删，内存里已经没有了。
    }
  }

  /// 原版的文件外形：`{"t": 写入毫秒时间戳, "d": {站点、片单}}`。
  /// 键是 `源|站点`，拆回两段写进 `d`，恢复时才能不靠文件名反推键。
  Map<String, dynamic> _envelope(String key, _CachedFeed feed) {
    final sep = key.indexOf('|');
    final sourceId = sep < 0 ? key : key.substring(0, sep);
    final siteKey = sep < 0 ? '' : key.substring(sep + 1);
    return {
      't': DateTime.now().millisecondsSinceEpoch,
      'd': {
        'sourceId': sourceId,
        'siteKey': siteKey,
        'siteName': feed.siteName,
        'sections': feed.sections.map((e) => e.toJson()).toList(),
      },
    };
  }

  /// A source alone is not the identity of what 首页 shows: home is drawn from
  /// one site, so the same source can answer with different rails per site.
  static String keyOf(String sourceId, String? siteKey) =>
      '$sourceId|${siteKey ?? ''}';

  /// The rails this source+site answered last time, or null if it never did.
  List<HomeSection>? sectionsOf(String key) => _feeds[key]?.sections;

  /// The site name that came with those rails, for the notice that names who
  /// did not answer this time.
  String siteNameOf(String key) => _feeds[key]?.siteName ?? '';

  int get length => _feeds.length;
}

class _CachedFeed {
  const _CachedFeed(this.sections, this.siteName);

  final List<HomeSection> sections;
  final String siteName;
}
