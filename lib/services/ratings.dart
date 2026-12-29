import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'network_settings.dart';
import 'source_import.dart' show appDataDirectory;

/// 豆瓣条目候选（评分与短评共用）。
typedef DoubanSearchOutcome = ({List<DoubanSubjectHit> hits, bool answered});

typedef DoubanSubjectHit = ({
  String id,
  String kind,
  String title,
  int? year,
  String? episode,
  String? poster,
  double? score,
});

/// 评分相关请求返回非 2xx 时抛出，保留状态码让调用方区分登录失效
/// （401/403）与超时、5xx、风控等临时故障。
class RatingsHttpException implements Exception {
  const RatingsHttpException(this.statusCode, [this.uri]);

  final int statusCode;
  final Uri? uri;

  bool get isAuthFailure => statusCode == 401 || statusCode == 403;

  @override
  String toString() {
    final target = uri;
    // 只留 origin + path：MDBList 等请求把密钥放在 query（?apikey=），
    // 异常一旦被日志或错误详情打印出去不能带出凭据。
    final safe = target == null
        ? null
        : (target.hasScheme && target.host.isNotEmpty)
            ? '${target.origin}${target.path}'
            : target.path;
    return '评分查询失败 HTTP $statusCode${safe == null || safe.isEmpty ? '' : ' ($safe)'}';
  }
}

/// 一条评分缓存记录：[ratings] 是真实查到的正数评分，[checked] 记录已经
/// 查过但确实没有结果的来源（负缓存），两者都按 [RatingsCache.ttl] 生效。
class RatingsCacheRecord {
  const RatingsCacheRecord({
    this.ratings = const <String, double>{},
    this.checked = const <String>{},
  });

  final Map<String, double> ratings;
  final Set<String> checked;
}

/// 原版 `ratings/` 目录的评分缓存：文件名是「片名 + 年份」的 MD5，内容是
/// `{"t": 毫秒时间戳, "d": {"douban": 6.3, "trakt": 7.2}, "c": ["mdblist"]}`。
/// 只缓存真实查到的结果与「查过但无分」的负缓存，网络/接口失败不落盘以便重试。
class RatingsCache {
  RatingsCache({this.directoryOverride});

  /// 测试接缝：避免单测读写用户真实评分缓存。
  static Directory? testDirectory;

  static const Duration ttl = Duration(days: 7);

  /// 测试进程默认隔离到临时目录，避免未重定向缓存的测试污染用户真实评分缓存。
  static Directory? _testDefaultDirectory;

  final Directory? directoryOverride;

  static Directory defaultDirectory() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return _testDefaultDirectory ??=
          Directory.systemTemp.createTempSync('lcb-ratings-test-');
    }
    return Directory(p.join(appDataDirectory().path, 'ratings'));
  }

  Directory get directory =>
      directoryOverride ?? testDirectory ?? defaultDirectory();

  static String normalizeTitle(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

  static String keyOf(String title, int? year) => md5
      .convert(utf8.encode('${normalizeTitle(title)}|$year'))
      .toString();

  String pathOf(String title, int? year) =>
      p.join(directory.path, '${keyOf(title, year)}.json');

  RatingsCacheRecord? readRecord(String title, int? year, {DateTime? now}) {
    final file = File(pathOf(title, year));
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return null;
      final stamp = (decoded['t'] as num?)?.toInt() ?? 0;
      final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
      if (at - stamp > ttl.inMilliseconds || stamp > at) return null;
      final raw = decoded['d'];
      final checked = <String>{
        for (final e in (decoded['c'] as List?) ?? const <Object>[])
          '$e',
      };
      if (raw is! Map) {
        return checked.isEmpty ? null : RatingsCacheRecord(checked: checked);
      }
      // 旧版本曾把「查询失败」缓存成 0.0；0 分视为未命中，让修复后能立即重试。
      final ratings = <String, double>{
        for (final entry in raw.entries)
          if (((entry.value as num?)?.toDouble() ?? 0) > 0)
            '${entry.key}': (entry.value as num).toDouble(),
      };
      if (ratings.isEmpty && checked.isEmpty) return null;
      return RatingsCacheRecord(ratings: ratings, checked: checked);
    } on Object {
      return null;
    }
  }

  Map<String, double>? read(String title, int? year, {DateTime? now}) =>
      readRecord(title, year, now: now)?.ratings;

  void write(
    String title,
    int? year,
    Map<String, double> ratings, {
    Set<String> checked = const <String>{},
  }) {
    if (ratings.isEmpty && checked.isEmpty) return;
    try {
      if (!directory.existsSync()) directory.createSync(recursive: true);
      File(pathOf(title, year)).writeAsStringSync(jsonEncode({
        't': DateTime.now().millisecondsSinceEpoch,
        'd': ratings,
        if (checked.isNotEmpty) 'c': checked.toList(),
      }));
    } on Object {
      // 只读目录 / 磁盘满：这次不缓存，不影响评分显示。
    }
  }
}

/// 按片名与年份补查第三方公开评分，补齐猫源与 TMDB 之外的来源。
///
/// - 豆瓣：`m.douban.com/rexxar/api/v2/search` 的 `subjects` 含 `rating.value`，
///   免登录、免密钥；猫源榜单接口常把新剧写成「评分：0」，而搜索接口能拿到真实分。
/// - Trakt：`api.trakt.tv/search` 的公开评分，**只有配置了 Client ID 才启用**；
///   留空时一次请求都不发。TMDB 评分仍由 [TmdbService] 提供。
/// - MDBList：`api.mdblist.com/tmdb/{movie|show}/{id}` 的 `ratings` 数组，
///   提供 IMDb、烂番茄、爆米花、Metacritic，**只有配置了 API Key 且已匹配到
///   TMDB ID 才启用**；IMDb 10 分制，其余三项 100 分制。
class RatingsService {
  RatingsService._();

  static final RatingsService instance = RatingsService._();

  static const doubanApi = 'https://m.douban.com/rexxar/api/v2';
  static const doubanSuggestApi = 'https://movie.douban.com/j/subject_suggest';
  static const doubanSubjectSearchApi =
      'https://search.douban.com/movie/subject_search';
  static const doubanMobileSearchApi = 'https://m.douban.com/search/';
  static const traktApi = 'https://api.trakt.tv';
  static const mdblistApi = 'https://api.mdblist.com';

  /// 与 `assets/widgets/douban.js` 一致的移动端头，豆瓣图片与接口都认这对头。
  static const Map<String, String> doubanHeaders = {
    'Referer': 'https://m.douban.com/',
    'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
  };

  /// 测试接缝：(uri, headers) → 响应文本；非 2xx 抛异常。
  static Future<String> Function(Uri uri, Map<String, String> headers)
      fetchBody = _fetchBody;

  /// 测试可换成临时目录，不碰用户的真实评分缓存。
  static RatingsCache cache = RatingsCache();

  /// 返回当前可查到的各来源评分（不含 0 分）。[traktClientId] 为空时不查 Trakt。
  /// [originalTitle] 是 TMDB 匹配出的原名，供 Trakt 用英文/罗马字片名检索。
  /// [mdblistApiKey] 与 [tmdbId] 同时具备时才查 MDBList 四源评分。
  Future<List<MediaRating>> lookup(
    String title, {
    int? year,
    String? originalTitle,
    String traktClientId = '',
    String mdblistApiKey = '',
    int? tmdbId,
    String? tmdbKind,
  }) async {
    final name = title.trim();
    if (name.isEmpty) return const [];
    final clientId = traktClientId.trim();
    final mdblistKey = mdblistApiKey.trim();
    final record = cache.readRecord(name, year);
    final cached = record?.ratings ?? const <String, double>{};
    final checked = <String>{
      if (record != null) ...record.checked,
    };
    final ratings = <String, double>{
      for (final entry in cached.entries)
        if (entry.value > 0 &&
            entry.value <= MediaRating.maxScoreFor(entry.key) &&
            (mdblistKey.isNotEmpty || !_isMdblistSource(entry.key)))
          entry.key: entry.value,
    };
    var changed = false;

    if (!ratings.containsKey(MediaRating.sourceDouban) &&
        !checked.contains('douban')) {
      try {
        final score = await _doubanScore(name, year: year);
        if (score != null && score > 0 && score <= 10) {
          ratings[MediaRating.sourceDouban] = score;
          changed = true;
        } else {
          // 查过但确实没有开分：按 TTL 记负缓存，避免每次进详情重跑兜底入口。
          checked.add('douban');
          changed = true;
        }
      } on Object {
        // 网络失败不写缓存，下次仍会重试。
      }
    }
    if (clientId.isNotEmpty &&
        !ratings.containsKey(MediaRating.sourceTrakt) &&
        !checked.contains('trakt')) {
      try {
        final score = await _traktScore(
          name,
          year: year,
          originalTitle: originalTitle,
          tmdbId: tmdbId,
          tmdbKind: tmdbKind,
          clientId: clientId,
        );
        if (score != null && score > 0 && score <= 10) {
          ratings[MediaRating.sourceTrakt] = score;
          changed = true;
        } else {
          checked.add('trakt');
          changed = true;
        }
      } on Object {
        // 同上。
      }
    }
    if (mdblistKey.isNotEmpty &&
        tmdbId != null &&
        !checked.contains('mdblist')) {
      try {
        final extra = await _mdblistScores(
          mdblistKey,
          tmdbId: tmdbId,
          tmdbKind: tmdbKind,
        );
        for (final entry in extra.entries) {
          if (!ratings.containsKey(entry.key)) {
            ratings[entry.key] = entry.value;
            changed = true;
          }
        }
        // 四源都走同一个接口：正常返回即记已查，7 天内不再重复请求。
        checked.add('mdblist');
        changed = true;
      } on Object {
        // MDBList 失败（Key 无效 / 限流 / 网络）不影响其余评分，也不落负缓存。
      }
    }
    if (changed) cache.write(name, year, ratings, checked: checked);
    return [
      for (final entry in ratings.entries)
        if (entry.value > 0 &&
            entry.value <= MediaRating.maxScoreFor(entry.key) &&
            (mdblistKey.isNotEmpty || !_isMdblistSource(entry.key)))
          MediaRating(entry.key, entry.value),
    ];
  }

  static bool _isMdblistSource(String source) => const {
        MediaRating.sourceImdb,
        MediaRating.sourceTomatoes,
        MediaRating.sourcePopcorn,
        MediaRating.sourceMetacritic,
      }.contains(source);

  /// MDBList `/tmdb/{movie|show}/{id}` 的 `ratings` 数组 → 本应用的四源评分。
  Future<Map<String, double>> _mdblistScores(
    String apiKey, {
    required int tmdbId,
    String? tmdbKind,
  }) async {
    final kind = tmdbKind == 'tv' ? 'show' : 'movie';
    final uri = Uri.parse(
      '$mdblistApi/tmdb/$kind/$tmdbId?apikey=${Uri.encodeQueryComponent(apiKey)}',
    );
    final body = await fetchBody(uri, const {});
    final decoded = jsonDecode(body);
    // 错误体（Key 无效、限流提示等）不是「没有评分」：抛出去让 lookup 不记
    // 已查，用户修好 Key 后下次打开还能重试。
    if (decoded is! Map) {
      throw const FormatException('MDBList 响应异常');
    }
    final rawList = decoded['ratings'];
    if (rawList is! List) {
      throw const FormatException('MDBList 响应缺少 ratings');
    }
    final result = <String, double>{};
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final score = (raw['value'] as num?)?.toDouble();
      if (score == null || score <= 0) continue;
      final source = '${raw['source'] ?? ''}'.toLowerCase().trim();
      String? key;
      if (source == 'imdb') {
        key = MediaRating.sourceImdb;
      } else if (source.contains('tomato') && !source.contains('audience')) {
        key = MediaRating.sourceTomatoes;
      } else if (source.contains('popcorn')) {
        key = MediaRating.sourcePopcorn;
      } else if (source.contains('metacritic') && !source.contains('user')) {
        key = MediaRating.sourceMetacritic;
      }
      if (key == null || score > MediaRating.maxScoreFor(key)) continue;
      result[key] = score;
    }
    return result;
  }

  /// 豆瓣评分与短评共用 [searchDoubanSubjects] 的条目定位链路：
  /// 搜索结果自带评分时直接返回，否则再查单条目详情的 `rating.value`。
  Future<double?> _doubanScore(String title, {int? year}) async {
    final outcome = await searchDoubanSubjectsOutcome(title, fetch: fetchBody);
    final hits = outcome.hits;
    // 全部入口都没答上来（断网、风控、超时）不是「查过没分」，抛出去让
    // lookup 跳过负缓存，下次打开还能重试。
    if (!outcome.answered) {
      throw StateError('豆瓣评分查询全部入口不可用');
    }
    final bySearch = _pickScore(
      [for (final hit in hits) (title: hit.title, year: hit.year, score: hit.score)],
      title: title,
      year: year,
    );
    if (bySearch != null && bySearch > 0 && bySearch <= 10) return bySearch;

    final best = pickBest(
      [for (final hit in hits) (title: hit.title, year: hit.year, value: hit)],
      title: title,
      year: year,
    );
    if (best == null) return null;
    final detail = await fetchBody(
      Uri.parse('$doubanApi/${best.kind}/${best.id}'),
      doubanHeaders,
    );
    final info = jsonDecode(detail);
    if (info is! Map) return null;
    final rating = info['rating'];
    final value = rating is Map ? (rating['value'] as num?)?.toDouble() : null;
    return (value != null && value > 0 && value <= 10) ? value : null;
  }

  /// 把片名解析成豆瓣条目，评分与短评共用同一套匹配。
  /// `subject_suggest` 被豆瓣风控返回空数组时，回退两个公开搜索页：
  /// `search.douban.com/movie/subject_search` 与 `m.douban.com/search/`。
  /// 找不到时返回 null，由调用方决定是否回退。
  static Future<({
    String id,
    String kind,
    String title,
    int? year,
    String? episode,
    String? poster,
  })?> resolveDoubanSubject(
    String title, {
    int? year,
    Future<String> Function(Uri uri, Map<String, String> headers)? fetch,
  }) async {
    final hits = await searchDoubanSubjects(title, fetch: fetch);
    final candidates = <({
      String title,
      int? year,
      ({String id, String kind, String title, int? year, String? episode, String? poster})? value,
    })>[];
    for (final hit in hits) {
      candidates.add((
        title: hit.title,
        year: hit.year,
        value: (
          id: hit.id,
          kind: hit.kind,
          title: hit.title,
          year: hit.year,
          episode: hit.episode,
          poster: hit.poster,
        ),
      ));
    }
    return pickBest(candidates, title: title, year: year);
  }

  /// 依次尝试豆瓣联想 JSON 与两个搜索页，返回去重后的条目候选。
  ///
  /// [DoubanSearchOutcome.answered] 表示至少有一个入口真的答上来了（合法
  /// JSON 或预期页面）；全部入口异常/返回意料之外的内容时为 false，评分
  /// 链路据此避免把临时故障写成 7 天负缓存。
  static Future<DoubanSearchOutcome> searchDoubanSubjectsOutcome(
    String title, {
    Future<String> Function(Uri uri, Map<String, String> headers)? fetch,
  }) async {
    final get = fetch ?? RatingsService.fetchBody;
    final query = title.trim();
    if (query.isEmpty) {
      return (hits: const <DoubanSubjectHit>[], answered: false);
    }
    final out = <DoubanSubjectHit>[];
    final seen = <String>{};
    var answered = false;
    void addAll(Iterable<DoubanSubjectHit> hits) {
      for (final hit in hits) {
        if (hit.id.isEmpty || !seen.add(hit.id)) continue;
        out.add(hit);
      }
    }

    try {
      final body = await get(
        Uri.parse('$doubanSuggestApi?q=${Uri.encodeQueryComponent(query)}'),
        doubanHeaders,
      );
      final decoded = jsonDecode(body);
      if (decoded is List) {
        answered = true;
        for (final raw in decoded) {
          if (raw is! Map) continue;
          final id = '${raw['id'] ?? ''}'.trim();
          if (id.isEmpty) continue;
          final candidateTitle = '${raw['title'] ?? ''}';
          final year = int.tryParse('${raw['year'] ?? ''}');
          final episode = '${raw['episode'] ?? ''}'.trim();
          final poster = '${raw['img'] ?? ''}'.trim();
          addAll([
            (
              id: id,
              kind: '${raw['type'] ?? ''}' == 'tv' ? 'tv' : 'movie',
              title: candidateTitle,
              year: year,
              episode: episode.isEmpty ? null : episode,
              poster: poster.isEmpty ? null : poster,
              score: null,
            ),
          ]);
        }
      }
    } on Object {
      // 单个入口失败或风控时继续下一个兜底。
    }
    if (out.isNotEmpty) return (hits: out, answered: true);

    try {
      final body = await get(
        Uri.parse(
          '$doubanApi/search?q=${Uri.encodeQueryComponent(query)}',
        ),
        doubanHeaders,
      );
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        answered = true;
        addAll(parseDoubanSearchJson(body));
      }
    } on Object {
      // 继续尝试公开搜索页。
    }
    if (out.isNotEmpty) return (hits: out, answered: true);

    try {
      final body = await get(
        Uri.parse(
          '$doubanSubjectSearchApi?search_text=${Uri.encodeQueryComponent(query)}&cat=1002',
        ),
        doubanHeaders,
      );
      final parsed = parseDoubanSubjectSearch(body);
      if (parsed.isNotEmpty) {
        answered = true;
        addAll(parsed);
      } else if (body.contains('window.__DATA__')) {
        answered = true;
      }
    } on Object {
      // 继续尝试移动搜索页。
    }
    if (out.isNotEmpty) return (hits: out, answered: true);

    try {
      final body = await get(
        Uri.parse(
          '$doubanMobileSearchApi?query=${Uri.encodeQueryComponent(query)}',
        ),
        doubanHeaders,
      );
      final parsed = parseDoubanMobileSearch(body);
      if (parsed.isNotEmpty) {
        answered = true;
        addAll(parsed);
      } else if (body.contains('subject-title')) {
        answered = true;
      }
    } on Object {
      // 全部入口不可用时返回空列表。
    }
    return (hits: out, answered: answered);
  }

  /// 依次尝试豆瓣联想 JSON 与两个搜索页，返回去重后的条目候选。
  static Future<List<DoubanSubjectHit>> searchDoubanSubjects(
    String title, {
    Future<String> Function(Uri uri, Map<String, String> headers)? fetch,
  }) async => (await searchDoubanSubjectsOutcome(title, fetch: fetch)).hits;

  /// 解析 `/rexxar/api/v2/search` 的 `subjects` 或 `contents.items[].target`。
  static List<DoubanSubjectHit> parseDoubanSearchJson(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final out = <DoubanSubjectHit>[];
    void collect(Object? raw) {
      if (raw is! Map) return;
      final id = '${raw['id'] ?? ''}'.trim();
      final title = '${raw['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) return;
      final rating = raw['rating'];
      final value = rating is Map ? (rating['value'] as num?)?.toDouble() : null;
      out.add((
        id: id,
        kind: '${raw['type'] ?? ''}' == 'tv' ? 'tv' : 'movie',
        title: title,
        year: int.tryParse('${raw['year'] ?? ''}'),
        episode: '${raw['episode'] ?? ''}'.trim().isEmpty
            ? null
            : '${raw['episode']}',
        poster: '${raw['cover_url'] ?? ''}'.trim().isEmpty
            ? null
            : '${raw['cover_url']}',
        score: value != null && value > 0 && value <= 10 ? value : null,
      ));
    }

    if (decoded['subjects'] is List) {
      for (final raw in decoded['subjects'] as List) {
        collect(raw);
      }
    }
    final contents = decoded['contents'];
    if (contents is Map && contents['items'] is List) {
      for (final raw in contents['items'] as List) {
        if (raw is! Map) continue;
        collect(raw['target'] ?? raw);
      }
    }
    return out;
  }

  /// 解析 `search.douban.com/movie/subject_search` 页内的 `window.__DATA__` JSON。
  static List<DoubanSubjectHit> parseDoubanSubjectSearch(String body) {
    const marker = 'window.__DATA__';
    final markerAt = body.indexOf(marker);
    if (markerAt < 0) return const [];
    final eq = body.indexOf('=', markerAt + marker.length);
    if (eq < 0) return const [];
    final start = body.indexOf('{', eq + 1);
    if (start < 0) return const [];
    var depth = 0;
    var inString = false;
    var escaped = false;
    var end = -1;
    for (var i = start; i < body.length; i++) {
      final ch = body.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C) {
          escaped = true;
        } else if (ch == 0x22) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22) {
        inString = true;
      } else if (ch == 0x7B) {
        depth++;
      } else if (ch == 0x7D) {
        depth--;
        if (depth == 0) {
          end = i + 1;
          break;
        }
      }
    }
    if (end < 0) return const [];
    final decoded = jsonDecode(body.substring(start, end));
    if (decoded is! Map || decoded['items'] is! List) return const [];
    final out = <DoubanSubjectHit>[];
    for (final raw in decoded['items'] as List) {
      if (raw is! Map) continue;
      final id = '${raw['id'] ?? ''}'.trim();
      if (id.isEmpty) continue;
      final rawTitle = '${raw['title'] ?? ''}'
          .replaceAll('\u200e', '')
          .replaceAll('\u200f', '')
          .trim();
      final yearMatch = RegExp(r'\((\d{4})\)\s*$').firstMatch(rawTitle);
      final cleanTitle =
          rawTitle.replaceFirst(RegExp(r'\s*\(\d{4}\)\s*$'), '').trim();
      final moreUrl = '${raw['more_url'] ?? ''}';
      final labels = raw['labels'];
      final isTv = moreUrl.contains("is_tv:'1'") ||
          (labels is List &&
              labels.any((item) =>
                  item is Map && '${item['text']}' == '剧集'));
      final rating = raw['rating'];
      final value = rating is Map ? (rating['value'] as num?)?.toDouble() : null;
      final poster = '${raw['cover_url'] ?? ''}'.trim();
      out.add((
        id: id,
        kind: isTv ? 'tv' : 'movie',
        title: cleanTitle.isEmpty ? rawTitle : cleanTitle,
        year: int.tryParse(yearMatch?.group(1) ?? ''),
        episode: null,
        poster: poster.isEmpty ? null : poster,
        score: value != null && value > 0 && value <= 10 ? value : null,
      ));
    }
    return out;
  }

  /// 解析 `m.douban.com/search/` 的影片/剧集搜索结果 HTML。
  static List<DoubanSubjectHit> parseDoubanMobileSearch(String body) {
    final out = <DoubanSubjectHit>[];
    final link = RegExp(
      r'<a\s+href="/(movie|tv)/subject/(\d+)/"[^>]*>([\s\S]*?)</a>',
    );
    for (final match in link.allMatches(body)) {
      final kind = match.group(1) ?? 'movie';
      final id = match.group(2) ?? '';
      if (id.isEmpty) continue;
      final block = match.group(3) ?? '';
      final titleMatch = RegExp(
        r'<span\s+class="subject-title"[^>]*>([\s\S]*?)</span>',
      ).firstMatch(block);
      final title = (titleMatch?.group(1) ?? '')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .trim();
      if (title.isEmpty) continue;
      final imgMatch = RegExp(r'<img[^>]+src="([^"]+)"').firstMatch(block);
      final poster = imgMatch?.group(1)?.trim();
      out.add((
        id: id,
        kind: kind,
        title: title,
        year: null,
        episode: null,
        poster: poster == null || poster.isEmpty ? null : poster,
        score: null,
      ));
    }
    return out;
  }

  /// Trakt `/search` 结果不带评分，真正公开评分在 `/{movies|shows}/{id}/ratings`。
  /// 优先用 TMDB ID 精确定位 Trakt ID（国产剧中文名搜不到 Trakt 英文条目），
  /// 查不到再用 TMDB 原名 / 中文片名搜索定位。
  Future<double?> _traktScore(
    String title, {
    int? year,
    String? originalTitle,
    int? tmdbId,
    String? tmdbKind,
    required String clientId,
  }) async {
    final headers = {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': clientId,
    };
    ({String kind, String id})? target;

    if (tmdbId != null) {
      // TMDB 电影与剧集是两套独立号段：已知类型时绝不反查另一种，否则
      // 剧集查不到会命中同号电影并取回错误评分。
      final kinds = tmdbKind == null
          ? const ['show', 'movie']
          : [tmdbKind == 'tv' ? 'show' : 'movie'];
      for (final kind in kinds) {
        try {
          final body = await fetchBody(
            Uri.parse('$traktApi/search/tmdb/$tmdbId?type=$kind'),
            headers,
          );
          final decoded = jsonDecode(body);
          if (decoded is List) {
            for (final raw in decoded) {
              if (raw is! Map) continue;
              final isMovie = raw['movie'] is Map;
              final sub = raw['movie'] ?? raw['show'];
              if (sub is! Map) continue;
              final ids = sub['ids'];
              final id = ids is Map
                  ? '${ids['trakt'] ?? ids['slug'] ?? ''}'.trim()
                  : '';
              if (id.isNotEmpty) {
                target = (kind: isMovie ? 'movies' : 'shows', id: id);
                break;
              }
            }
          }
        } on Object {
          // 单个类型不匹配时继续尝试另一种。
        }
        if (target != null) break;
      }
    }

    if (target == null) {
      // Trakt 以英文 / 罗马字片名索引：中文片名查不到，优先用 TMDB 原名检索。
      final query = originalTitle?.trim().isNotEmpty == true
          ? originalTitle!.trim()
          : title;
      final body = await fetchBody(
        Uri.parse(
          '$traktApi/search?query=${Uri.encodeQueryComponent(query)}'
          '&type=movie,show',
        ),
        headers,
      );
      final decoded = jsonDecode(body);
      if (decoded is! List) {
        throw const FormatException('Trakt 搜索响应异常');
      }
      final candidates = <({String title, int? year, ({String kind, String id})? value})>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final isMovie = raw['movie'] is Map;
        final sub = raw['movie'] ?? raw['show'];
        if (sub is! Map) continue;
        final ids = sub['ids'];
        final id = ids is Map ? '${ids['trakt'] ?? ids['slug'] ?? ''}'.trim() : '';
        if (id.isEmpty) continue;
        candidates.add((
          title: '${sub['title'] ?? ''}',
          year: int.tryParse('${sub['year'] ?? ''}'),
          value: (kind: isMovie ? 'movies' : 'shows', id: id),
        ));
      }
      target = pickBest(
        candidates,
        title: title,
        year: year,
        aliases: [query],
      );
    }
    if (target == null) return null;

    final body = await fetchBody(
      Uri.parse('$traktApi/${target.kind}/${target.id}/ratings'),
      headers,
    );
    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      throw const FormatException('Trakt 评分响应异常');
    }
    final rating = (decoded['rating'] as num?)?.toDouble();
    return (rating != null && rating > 0 && rating <= 10) ? rating : null;
  }

  /// 标题精确 + 年份相符优先；只在标题互相包含且年份不冲突时兜底，避免串片。
  static double? _pickScore(
    List<({String title, int? year, double? score})> candidates, {
    required String title,
    int? year,
    List<String> aliases = const [],
  }) {
    final picked = pickBest(
      [
        for (final item in candidates)
          (
            title: item.title,
            year: item.year,
            value: item.score,
          ),
      ],
      title: title,
      year: year,
      aliases: aliases,
    );
    final score = picked;
    return (score != null && score > 0 && score <= 10) ? score : null;
  }

  static T? pickBest<T>(
    List<({String title, int? year, T? value})> candidates, {
    required String title,
    int? year,
    List<String> aliases = const [],
  }) {
    final wants = <String>{
      RatingsCache.normalizeTitle(title),
      for (final alias in aliases) RatingsCache.normalizeTitle(alias),
    }..remove('');
    T? loose;
    for (final item in candidates) {
      final value = item.value;
      if (value == null) continue;
      final got = RatingsCache.normalizeTitle(item.title);
      if (got.isEmpty ||
          !wants.any((want) => got == want || got.contains(want) || want.contains(got))) {
        continue;
      }
      final yearOk = year == null ||
          item.year == null ||
          (item.year! - year).abs() <= 1;
      if (!yearOk) continue;
      if (wants.contains(got)) return value;
      loose ??= value;
    }
    return loose;
  }

  /// 豆瓣与 Trakt 都校验 User-Agent：缺省 Dart UA 会被豆瓣返回 418、
  /// 被 Trakt 的 Cloudflare 拦截（403 error 1010）。
  static const String defaultUserAgent = 'Mozilla/5.0 (Linux; Android 13) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 '
      'Mobile Safari/537.36';

  static Future<String> _fetchBody(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = NetworkSettings.createHttpClient(
      connectionTimeout: const Duration(seconds: 12),
    );
    try {
      final request = await client.getUrl(uri);
      request.headers.set('User-Agent', NetworkSettings.userAgent(defaultUserAgent));
      // 豆瓣对额外的 Accept 头敏感，保持与 assets/widgets/douban.js 一致。
      if (!uri.host.endsWith('douban.com')) {
        request.headers.set('Accept', 'application/json');
      }
      headers.forEach(request.headers.set);
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      // 慢连接可能在响应头到达后一直挂着读不到结束，必须给响应体也设超时，
      // 否则首页轮播的顺序补齐会被单条请求长期阻塞。
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw RatingsHttpException(response.statusCode, uri);
      }
      return body;
    } finally {
      client.close();
    }
  }
}
