import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import 'data_locale.dart';
import 'network_settings.dart';
import 'tmdb_cache.dart';

/// 一个真实的 TMDB 片单。slug 写进页面配置，endpoint 是 v3 的真实路径；
/// 1.1.9 页面编辑器的片单下拉有这十项，这里照它的语义接真接口。
class TmdbPreset {
  const TmdbPreset(this.slug, this.label, this.endpoint, this.kind);

  final String slug;
  final String label;
  final String endpoint;
  final String kind;

  static const presets = <TmdbPreset>[
    TmdbPreset('movie-week', 'TMDB 每周趋势', 'trending/movie/week', 'movie'),
    TmdbPreset('movie-day', '今日趋势', 'trending/movie/day', 'movie'),
    TmdbPreset('movie-popular', '热门电影', 'movie/popular', 'movie'),
    TmdbPreset('movie-now', '正在上映', 'movie/now_playing', 'movie'),
    TmdbPreset('movie-upcoming', '即将上映', 'movie/upcoming', 'movie'),
    TmdbPreset('movie-top', '高分电影', 'movie/top_rated', 'movie'),
    TmdbPreset('tv-week', 'TMDB 每周剧集趋势', 'trending/tv/week', 'tv'),
    TmdbPreset('tv-popular', '热门剧集', 'tv/popular', 'tv'),
    TmdbPreset('tv-airing', '今日播出', 'tv/airing_today', 'tv'),
    TmdbPreset('tv-on', '当前热播', 'tv/on_the_air', 'tv'),
    TmdbPreset('tv-top', '高分剧集', 'tv/top_rated', 'tv'),
  ];

  static TmdbPreset of(String slug) => presets.firstWhere(
    (preset) => preset.slug == slug,
    orElse: () => presets.first,
  );
}

/// 生效中的 TMDB 地址与代理。设置页把四个值存在 `extra` 里；进程级快照
/// 和 [NetworkSettings] / [DataLocale] 同一模式，由 LcbApp 在启动与设置
/// 变更时刷新，供静态的 [TmdbService] 与图片 URL 构建使用。
class TmdbConfig {
  TmdbConfig._();

  static const defaultBase = 'https://api.themoviedb.org/3';
  static const defaultImageBase = 'https://image.tmdb.org/t/p';
  static const defaultImageHost = 'https://image.tmdb.org';

  static String baseUrl = defaultBase;
  static String apiProxy = '';
  static String imageProxy = '';
  static Map<String, dynamic> serviceProxy = const {};

  static void apply(AppSettings settings) {
    String extra(String key) {
      final value = settings.extra[key];
      return value is String ? value.trim() : '';
    }

    baseUrl = extra('tmdbBaseUrl');
    apiProxy = extra('tmdbApiProxy');
    imageProxy = extra('tmdbImageProxy');
    final raw = settings.extra['serviceProxies'];
    final tmdb = raw is Map ? raw['tmdb'] : null;
    serviceProxy = tmdb is Map
        ? Map<String, dynamic>.from(tmdb)
        : const <String, dynamic>{};
  }

  /// 实际请求用的 API 根。填写了 API 代理就用代理，否则用接口地址；
  /// 按设置页说明：只填域名自动补 `/3`，填写了完整路径则原样使用。
  static String get apiBase => normalizeApiBase(
    apiProxy.isNotEmpty ? apiProxy : baseUrl,
  );

  static String get effectiveImageBase => normalizeImageBase(
    imageProxy.isNotEmpty ? imageProxy : defaultImageBase,
  );

  /// 传给组件宿主 `LCB_WIDGET_TMDB_BASE` 的根地址（宿主自己会补 `/`）。
  static String get widgetBase => apiBase;

  static String normalizeApiBase(String raw) {
    final input = raw.trim();
    if (input.isEmpty) return defaultBase;
    final withScheme = input.contains('://') ? input : 'https://$input';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return defaultBase;
    if (!uri.isScheme('http') && !uri.isScheme('https')) return defaultBase;
    final trimmed = withScheme.replaceAll(RegExp(r'/+$'), '');
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.isEmpty) return '$trimmed/3';
    return trimmed;
  }

  static String normalizeImageBase(String raw) {
    final input = raw.trim();
    if (input.isEmpty) return defaultImageBase;
    final withScheme = input.contains('://') ? input : 'https://$input';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return defaultImageBase;
    if (!uri.isScheme('http') && !uri.isScheme('https')) {
      return defaultImageBase;
    }
    final trimmed = withScheme.replaceAll(RegExp(r'/+$'), '');
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.isEmpty) return '$trimmed/t/p';
    return trimmed;
  }

  /// 把 TMDB 返回的图片相对路径拼成可请求地址；已带协议的地址原样返回。
  static String imageUrl(String path, {String size = 'w500'}) {
    final value = path.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    final clean = value.startsWith('/') ? value : '/$value';
    return '$effectiveImageBase/$size$clean';
  }

  /// 服务代理（设置里的 TMDB 独立 HTTP/SOCKS5 代理）规范化结果。
  /// 返回 null 表示不走独立代理。
  static ({String protocol, String host, int port, String user, String pass})?
  get proxy {
    final enabled = serviceProxy['enabled'];
    if (enabled != true) return null;
    final rawHost = '${serviceProxy['host'] ?? ''}'.trim();
    if (rawHost.isEmpty) return null;
    var protocol = '${serviceProxy['protocol'] ?? 'HTTP'}'.trim().toUpperCase();
    var host = rawHost;
    var port = int.tryParse('${serviceProxy['port'] ?? ''}'.trim()) ?? 0;
    var user = '${serviceProxy['user'] ?? ''}'.trim();
    var pass = '${serviceProxy['password'] ?? ''}'.trim();
    if (rawHost.contains('://')) {
      final uri = Uri.tryParse(rawHost);
      if (uri != null && uri.host.isNotEmpty) {
        protocol = uri.scheme.toUpperCase();
        host = uri.host;
        if (uri.hasPort) port = uri.port;
        if (uri.userInfo.isNotEmpty) {
          final parts = uri.userInfo.split(':');
          user = Uri.decodeComponent(parts.first);
          if (parts.length > 1) pass = Uri.decodeComponent(parts.sublist(1).join(':'));
        }
      }
    }
    host = host.replaceAll(RegExp(r'^https?://', caseSensitive: false), '');
    host = host.replaceAll(RegExp(r'/+$'), '');
    if (port <= 0) port = protocol == 'HTTPS' ? 443 : 8080;
    return (protocol: protocol, host: host, port: port, user: user, pass: pass);
  }
}

/// TMDB 的一部作品详情。由 `/movie/{id}` 或 `/tv/{id}` 原始响应解析，
/// 图片路径按当前 [TmdbConfig] 即时拼地址，所以改图片代理后旧缓存也能用。
class TmdbDetail {
  const TmdbDetail({
    required this.id,
    required this.kind,
    required this.title,
    this.originalTitle,
    this.overview,
    this.year,
    this.score,
    this.poster,
    this.backdrop,
    this.actors = const [],
    this.categories = const [],
    this.trailerKey,
    this.seasons = const [],
  });

  final int id;
  final String kind;
  final String title;

  /// TMDB `original_title` / `original_name`：Trakt 按英文原名检索时用。
  final String? originalTitle;
  final String? overview;
  final int? year;

  /// TMDB `vote_average`（0–10）；无评分时为 null，不拿 0 冒充分数。
  final double? score;
  final String? poster;
  final String? backdrop;
  final List<String> actors;
  final List<String> categories;
  final String? trailerKey;

  /// 正片季号（不含特别篇 season 0），给分集剧照选季用。
  final List<int> seasons;

  Map<String, String> toMetaMap() => {
    'id': '$id',
    'kind': kind,
    'title': title,
    if (overview != null && overview!.isNotEmpty) 'overview': overview!,
    if (year != null) 'year': '$year',
    if (score != null) 'score': '$score',
    // `tag` 属于源备注（TC中字 / 更新至12集），不能借它标记 TMDB 来源：
    // 播放器副标题与 chip 都读这个字段。TMDB 来源从 ratings 推导。
    if (poster != null && poster!.isNotEmpty) 'image': poster!,
    if (backdrop != null && backdrop!.isNotEmpty) 'backdrop': backdrop!,
    if (actors.isNotEmpty) 'actors': jsonEncode(actors),
    if (categories.isNotEmpty) 'categories': jsonEncode(categories),
    if (trailerKey != null && trailerKey!.isNotEmpty) 'trailer': trailerKey!,
  };
}

/// TMDB v3 的最小真实数据源：片单、搜索、详情刮削与分集剧照。
///
/// Key 来自设置里用户自己填的那一个，不随应用分发，也不进普通备份。没有 Key
/// 时界面明说「请先到设置配置 TMDB API Key」，不回落假片单。
class TmdbService {
  TmdbService._();

  /// 默认地址常量；实际请求用 [TmdbConfig.apiBase]。测试与文档引用默认值。
  static const baseUrl = TmdbConfig.defaultBase;
  static const imageBase = 'https://image.tmdb.org/t/p/w500';

  /// 分集剧照比海报宽，TMDB 的 w780 正好落在原版卡片的 16:9 比例上。
  static const stillImageBase = 'https://image.tmdb.org/t/p/w780';

  /// 取原始响应体。抽成可替换的函数是为了在没有网络的测试里验证缓存命中/
  /// 未命中；默认实现走真实 HttpClient。
  static Future<String> Function(Uri uri) fetchBody = _fetchBody;

  /// 缓存实例。测试可换成临时目录，不碰用户的真实缓存。
  static TmdbCache cache = TmdbCache();

  static String _langParam() {
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    return language.isEmpty ? '' : '&language=$language';
  }

  static String _keyParam(String apiKey) =>
      'api_key=${Uri.encodeComponent(apiKey.trim())}';

  static Future<List<MediaItem>> trending(
    String apiKey, {
    String kind = 'movie',
    int page = 1,
  }) async {
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    final cached = cache.read(apiKey, kind, page, language);
    if (cached != null) return parseTrending(jsonDecode(cached), kind: kind);

    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/trending/$kind/week?${_keyParam(apiKey)}'
      '${_langParam()}&page=$page',
    );
    try {
      final body = await fetchBody(uri);
      // 只有成功解析的响应才落盘；401 / HTTP 错误 / 坏 JSON 都不会缓存，
      // 下次仍会重新请求，不会把失败状态记住。
      final items = parseTrending(jsonDecode(body), kind: kind);
      cache.write(apiKey, kind, page, body, language);
      return items;
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('TMDB 推荐加载失败：$error');
    }
  }

  /// 按 1.1.9 的十种片单预设取真数据。缓存键用 slug，切片单不会读串。
  static Future<List<MediaItem>> collection(
    String apiKey,
    String slug, {
    int page = 1,
  }) async {
    final preset = TmdbPreset.of(slug);
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    final cached = cache.read(apiKey, preset.slug, page, language);
    if (cached != null) {
      return parseTrending(jsonDecode(cached), kind: preset.kind);
    }
    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/${preset.endpoint}?${_keyParam(apiKey)}'
      '${_langParam()}&page=$page',
    );
    final body = await fetchBody(uri);
    final items = parseTrending(jsonDecode(body), kind: preset.kind);
    cache.write(apiKey, preset.slug, page, body, language);
    return items;
  }

  /// 按片名搜索 TMDB，供追更把作品匹配到 tmdb id。
  ///
  /// 没有 Key 时不发请求、直接空列表；上层据此如实说「请先配置 TMDB API Key」，
  /// 不拿空结果冒充「匹配不到」。
  static Future<List<MediaItem>> search(
    String apiKey,
    String query, {
    String kind = 'tv',
  }) async {
    final key = apiKey.trim();
    final term = query.trim();
    if (key.isEmpty || term.isEmpty) return const [];
    // 原版明文「搜索匹配仍按简体中文」：搜索固定 zh-CN，不受资料语言影响，
    // 否则用户用中文名就匹配不到作品了。只有取资料才跟随 DataLocale。
    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/search/$kind?${_keyParam(key)}'
      '&query=${Uri.encodeComponent(term)}&language=zh-CN&page=1',
    );
    try {
      final body = await fetchBody(uri);
      return parseTrending(jsonDecode(body), kind: kind);
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('TMDB 搜索失败：$error');
    }
  }

  /// 用片名找 TMDB 剧集 id。只接受真搜索结果，找不到返回 null 让界面回退
  /// 文字选集，不用猜一个 id 去请求不存在的剧照。
  static Future<int?> findTmdbId(
    String apiKey,
    String title, {
    String kind = 'tv',
  }) {
    final key = apiKey.trim();
    final term = title.trim();
    if (key.isEmpty || term.isEmpty) return Future.value(null);
    return search(key, term, kind: kind).then((items) {
      for (final item in items) {
        final id = int.tryParse(item.id.startsWith('tmdb-')
            ? item.id.substring(5)
            : '');
        if (id != null) return id;
      }
      return null;
    });
  }

  /// 已经带着 TMDB id 的记录（组件/TMDB 数据源）直接用，不再搜一次。
  static int? tmdbIdOf(MediaItem item) {
    if (!item.id.startsWith('tmdb-')) return null;
    return int.tryParse(item.id.substring(5));
  }

  /// 取一部作品完整详情（含预告片与演员）。结果按 Key + 类型 + id + 语种
  /// 缓存；失败响应不落盘。
  static Future<TmdbDetail> detail(
    String apiKey,
    String kind,
    int id,
  ) async {
    final key = apiKey.trim();
    if (key.isEmpty) throw const FormatException('请先配置 TMDB API Key');
    final mediaKind = kind == 'tv' ? 'tv' : 'movie';
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    final cacheKind = 'detail-$mediaKind-$id';
    final cached = cache.read(key, cacheKind, 1, language);
    if (cached != null) {
      return parseDetail(jsonDecode(cached), kind: mediaKind);
    }
    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/$mediaKind/$id?${_keyParam(key)}'
      '${_langParam()}&append_to_response=videos,credits',
    );
    final body = await fetchBody(uri);
    final detail = parseDetail(jsonDecode(body), kind: mediaKind);
    cache.write(key, cacheKind, 1, body, language);
    return detail;
  }

  /// 纯解析：TMDB 详情响应 → [TmdbDetail]。图片路径按当前配置即时拼接。
  static TmdbDetail parseDetail(Object? data, {required String kind}) {
    final map = data is Map ? data : const <String, dynamic>{};
    final mediaKind = kind == 'tv' ? 'tv' : 'movie';
    final id = map['id'] is int
        ? map['id'] as int
        : int.tryParse('${map['id'] ?? ''}') ?? 0;
    final title = '${map['title'] ?? map['name'] ?? ''}'.trim();
    final originalRaw =
        '${map[mediaKind == 'tv' ? 'original_name' : 'original_title'] ?? ''}'
            .trim();
    final overviewRaw = '${map['overview'] ?? ''}'.trim();
    final date = '${map[mediaKind == 'tv' ? 'first_air_date' : 'release_date'] ?? ''}';
    final year = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
    final vote = map['vote_average'];
    final score = vote is num && vote > 0 && vote <= 10 ? vote.toDouble() : null;
    final posterPath = '${map['poster_path'] ?? ''}';
    final backdropPath = '${map['backdrop_path'] ?? ''}';
    final genres = <String>[];
    if (map['genres'] is List) {
      for (final raw in map['genres'] as List) {
        if (raw is Map) {
          final name = '${raw['name'] ?? ''}'.trim();
          if (name.isNotEmpty) genres.add(name);
        }
      }
    }
    final actors = <String>[];
    final credits = map['credits'];
    if (credits is Map && credits['cast'] is List) {
      for (final raw in credits['cast'] as List) {
        if (actors.length >= 12) break;
        if (raw is Map) {
          final name = '${raw['name'] ?? ''}'.trim();
          if (name.isNotEmpty) actors.add(name);
        }
      }
    }
    final seasons = <int>[];
    if (map['seasons'] is List) {
      for (final raw in map['seasons'] as List) {
        if (raw is! Map) continue;
        final number = raw['season_number'];
        if (number is int && number > 0 && !seasons.contains(number)) {
          seasons.add(number);
        }
      }
    }
    return TmdbDetail(
      id: id,
      kind: mediaKind,
      title: title,
      originalTitle: originalRaw.isEmpty ? null : originalRaw,
      overview: overviewRaw.isEmpty ? null : overviewRaw,
      year: year,
      score: score,
      poster: posterPath.isEmpty || posterPath == 'null'
          ? null
          : TmdbConfig.imageUrl(posterPath, size: 'w500'),
      backdrop: backdropPath.isEmpty || backdropPath == 'null'
          ? null
          : TmdbConfig.imageUrl(backdropPath, size: 'w1280'),
      actors: List.unmodifiable(actors),
      categories: List.unmodifiable(genres),
      trailerKey: _pickTrailerKey(map['videos']),
      seasons: List.unmodifiable(seasons),
    );
  }

  /// 从 `/videos` 里挑一个 YouTube 预告片：优先 Trailer、官方、最新发布。
  static String? _pickTrailerKey(Object? videos) {
    final results = videos is Map ? videos['results'] : null;
    if (results is! List) return null;
    final candidates = <Map>[];
    for (final raw in results) {
      if (raw is! Map) continue;
      final site = '${raw['site'] ?? ''}'.toLowerCase();
      final key = '${raw['key'] ?? ''}'.trim();
      if (site != 'youtube' || key.isEmpty) continue;
      candidates.add(raw);
    }
    if (candidates.isEmpty) return null;
    int rank(Map video) {
      final type = '${video['type'] ?? ''}'.toLowerCase();
      var score = 0;
      if (type == 'trailer') score += 4;
      if (type == 'teaser') score += 2;
      if (video['official'] == true) score += 2;
      return score;
    }

    candidates.sort((a, b) {
      final byRank = rank(b).compareTo(rank(a));
      if (byRank != 0) return byRank;
      final aDate = '${a['published_at'] ?? ''}';
      final bDate = '${b['published_at'] ?? ''}';
      return bDate.compareTo(aDate);
    });
    return '${candidates.first['key']}';
  }

  /// 自动刮削匹配：按片名搜索电影与剧集，只在片名可靠匹配（归一化后完全
  /// 一致，或包含且年份对得上）时取详情；不确定返回 null，保留源信息。
  /// 匹配结果按片名+年份记住，之后打开直接取缓存，不再重复搜索。
  static Future<TmdbDetail?> scrape(
    String apiKey, {
    required String title,
    int? year,
    bool? preferTv,
  }) async {
    final key = apiKey.trim();
    final term = title.trim();
    if (key.isEmpty || term.isEmpty) return null;
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    final normalized = _normalizeTitle(term);
    if (normalized.isEmpty) return null;
    final tag =
        'scrape-${md5.convert(utf8.encode('$normalized|${year ?? ''}|$preferTv'))}';
    final cached = cache.read(key, tag, 1, language);
    if (cached != null) {
      try {
        final record = jsonDecode(cached);
        if (record is Map) {
          final kind = '${record['kind'] ?? ''}';
          final id = int.tryParse('${record['id'] ?? ''}');
          if ((kind == 'tv' || kind == 'movie') && id != null && id > 0) {
            return await detail(key, kind, id);
          }
        }
      } on Object {
        // 缓存损坏就当未命中，重新搜索。
      }
    }

    final candidates = <_TmdbCandidate>[];
    Object? firstError;
    for (final kind in const ['tv', 'movie']) {
      try {
        final uri = Uri.parse(
          '${TmdbConfig.apiBase}/search/$kind?${_keyParam(key)}'
          '&query=${Uri.encodeComponent(term)}&language=zh-CN&page=1',
        );
        final body = await fetchBody(uri);
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['results'] is List) {
          for (final raw in decoded['results'] as List) {
            if (raw is Map) {
              final cand = _TmdbCandidate.fromRaw(raw, kind);
              if (cand != null) candidates.add(cand);
            }
          }
        }
      } on Object catch (error) {
        firstError ??= error;
      }
    }
    if (candidates.isEmpty) {
      if (firstError != null) {
        throw FormatException('TMDB 搜索失败：$firstError');
      }
      return null;
    }

    _TmdbCandidate? best;
    var bestScore = 0.0;
    for (final cand in candidates) {
      final score = _matchScore(
        cand,
        sourceTitle: normalized,
        sourceYear: year,
        preferTv: preferTv,
      );
      if (score > bestScore) {
        best = cand;
        bestScore = score;
      }
    }
    if (best == null || bestScore < 0.9) return null;
    final matched = await TmdbService.detail(key, best.kind, best.id);
    cache.write(
      key,
      tag,
      1,
      jsonEncode({'kind': best.kind, 'id': best.id}),
      language,
    );
    return matched;
  }

  static double _matchScore(
    _TmdbCandidate cand, {
    required String sourceTitle,
    int? sourceYear,
    bool? preferTv,
  }) {
    final names = <String>{
      _normalizeTitle(cand.title),
      if (cand.originalTitle.isNotEmpty) _normalizeTitle(cand.originalTitle),
    }..remove('');
    var titleScore = 0.0;
    for (final name in names) {
      if (name == sourceTitle) {
        titleScore = 1.0;
        break;
      }
      if (name.length >= 2 &&
          sourceTitle.length >= 2 &&
          (name.contains(sourceTitle) || sourceTitle.contains(name))) {
        titleScore = 0.75;
      }
    }
    if (titleScore == 0) return 0;
    var score = titleScore;
    if (sourceYear != null && cand.year != null) {
      final diff = (sourceYear - cand.year!).abs();
      if (diff == 0) {
        score += 0.15;
      } else if (diff == 1) {
        score += 0.05;
      } else {
        return 0; // 年份明显对不上：宁可保留源信息
      }
    }
    if (preferTv != null) {
      if (preferTv && cand.kind == 'tv') score += 0.1;
      if (!preferTv && cand.kind == 'movie') score += 0.1;
    }
    return score;
  }

  /// 仅比对片名用：去掉空白与常见中英文标点，转小写。全角数字/字母不额外
  /// 转换，常见片名里不靠它区分作品。
  static String _normalizeTitle(String input) => input
      .toLowerCase()
      .replaceAll(
        RegExp(r'''[\s·:：\-—_/\\,，.。!！?？'"“”‘’()（）\[\]【】《》·・]+'''),
        '',
      );

  /// 取一季所有分集的剧照，按 episode_number 索引。一次请求拿完整季，
  /// 不给每集各发一次 API；失败的响应不落盘。
  static Future<Map<int, String>> episodeStills(
    String apiKey,
    int tmdbId, {
    int season = 1,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) return const {};
    final cacheKey = 'stills-$tmdbId-s$season';
    final language = DataLocale.tmdbLanguageOf(DataLocale.currentCode);
    final cached = cache.read(key, cacheKey, 1, language);
    if (cached != null) return parseEpisodeStills(jsonDecode(cached));
    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/tv/$tmdbId/season/$season?${_keyParam(key)}'
      '${_langParam()}',
    );
    final body = await fetchBody(uri);
    final stills = parseEpisodeStills(jsonDecode(body));
    cache.write(key, cacheKey, 1, body, language);
    return stills;
  }

  /// 纯解析：TMDB 季详情的 `episodes[].still_path` 才是真剧照，`still_path`
  /// 为空的分集不塞占位图，让上面的文字 chip 继续工作。
  static Map<int, String> parseEpisodeStills(Object? data) {
    if (data is! Map) return const {};
    final episodes = data['episodes'];
    if (episodes is! List) return const {};
    final result = <int, String>{};
    for (final raw in episodes) {
      if (raw is! Map) continue;
      final number = raw['episode_number'];
      final path = '${raw['still_path'] ?? ''}';
      if (number is! int || number < 1) continue;
      if (path.isEmpty || path == 'null') continue;
      result[number] = TmdbConfig.imageUrl(path, size: 'w780');
    }
    return Map.unmodifiable(result);
  }

  /// 设置页「保存并测试」：用当前生效的接口地址与代理请求 `/configuration`。
  static Future<void> testConnection(String apiKey) async {
    final uri = Uri.parse(
      '${TmdbConfig.apiBase}/configuration?${_keyParam(apiKey)}',
    );
    await fetchBody(uri);
  }

  /// 默认取网实现：[fetchBody] 的替换点。
  static Future<String> _fetchBody(Uri uri) async {
    final client = NetworkSettings.createHttpClient(
      connectionTimeout: const Duration(seconds: 15),
    );
    final proxy = TmdbConfig.proxy;
    if (proxy != null) {
      if (proxy.protocol == 'SOCKS5' || proxy.protocol == 'SOCKS') {
        client.close(force: true);
        throw const FormatException('TMDB 服务代理暂不支持 SOCKS5，请改用 HTTP 代理');
      }
      client.findProxy = (_) => 'PROXY ${proxy.host}:${proxy.port}';
      if (proxy.user.isNotEmpty) {
        client.addProxyCredentials(
          proxy.host,
          proxy.port,
          '',
          HttpClientBasicCredentials(proxy.user, proxy.pass),
        );
      }
    }
    try {
      final request = await client.getUrl(uri);
      request.headers.set('accept', 'application/json');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 401) {
        throw const FormatException('TMDB API Key 无效');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('TMDB 推荐加载失败，HTTP ${response.statusCode}');
      }
      return body;
    } finally {
      client.close();
    }
  }

  /// 解析 TMDB 的 `results` 数组。抽成纯函数，测试不需要碰网络。
  static List<MediaItem> parseTrending(Object? data, {String kind = 'movie'}) {
    final results = data is Map ? data['results'] : null;
    if (results is! List) return const [];
    final items = <MediaItem>[];
    for (final raw in results) {
      if (raw is! Map) continue;
      final id = '${raw['id'] ?? ''}';
      if (id.isEmpty || id == 'null') continue;
      final title = '${raw['title'] ?? raw['name'] ?? ''}';
      if (title.isEmpty) continue;
      final poster = '${raw['poster_path'] ?? ''}';
      final date = '${raw[kind == 'tv' ? 'first_air_date' : 'release_date'] ?? ''}';
      final year = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
      final score = raw['vote_average'];
      items.add(
        MediaItem(
          id: 'tmdb-$id',
          title: title,
          subtitle: '${raw['overview'] ?? ''}'.trim().isEmpty
              ? null
              : '${raw['overview']}',
          overview: '${raw['overview'] ?? ''}'.trim().isEmpty
              ? null
              : '${raw['overview']}'.trim(),
          score: score is num && score > 0 && score <= 10
              ? score.toDouble()
              : null,
          tag: 'TMDB',
          year: year,
          image: poster.isEmpty || poster == 'null'
              ? null
              : TmdbConfig.imageUrl(poster),
          siteKey: 'tmdb',
        ),
      );
    }
    return items;
  }
}

class _TmdbCandidate {
  const _TmdbCandidate({
    required this.id,
    required this.kind,
    required this.title,
    required this.originalTitle,
    required this.year,
  });

  final int id;
  final String kind;
  final String title;
  final String originalTitle;
  final int? year;

  static _TmdbCandidate? fromRaw(Map raw, String kind) {
    final id = raw['id'] is int
        ? raw['id'] as int
        : int.tryParse('${raw['id'] ?? ''}') ?? 0;
    if (id <= 0) return null;
    final title = '${raw['title'] ?? raw['name'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    final original = kind == 'tv'
        ? '${raw['original_name'] ?? ''}'.trim()
        : '${raw['original_title'] ?? ''}'.trim();
    final date = '${raw[kind == 'tv' ? 'first_air_date' : 'release_date'] ?? ''}';
    final year = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
    return _TmdbCandidate(
      id: id,
      kind: kind,
      title: title,
      originalTitle: original,
      year: year,
    );
  }
}
