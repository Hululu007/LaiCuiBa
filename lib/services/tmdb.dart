import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import 'tmdb_cache.dart';

/// TMDB v3 的最小真实数据源，只做首页组件区域需要的「热门片单」。
///
/// Key 来自设置里用户自己填的那一个，不随应用分发，也不进备份。没有 Key
/// 时界面明说「请先到设置配置 TMDB API Key」，不回落假片单。
class TmdbService {
  TmdbService._();

  static const baseUrl = 'https://api.themoviedb.org/3';
  static const imageBase = 'https://image.tmdb.org/t/p/w500';

  /// 取原始响应体。抽成可替换的函数是为了在没有网络的测试里验证缓存命中/
  /// 未命中；默认实现走真实 HttpClient。
  static Future<String> Function(Uri uri) fetchBody = _fetchBody;

  /// 缓存实例。测试可换成临时目录，不碰用户的真实缓存。
  static TmdbCache cache = TmdbCache();

  static Future<List<MediaItem>> trending(
    String apiKey, {
    String kind = 'movie',
    int page = 1,
  }) async {
    // 命中直接用上次的响应，不发网络请求；失败响应从不落盘，见下方 write。
    final cached = cache.read(apiKey, kind, page);
    if (cached != null) return parseTrending(jsonDecode(cached), kind: kind);

    final uri = Uri.parse(
      '$baseUrl/trending/$kind/week?api_key=${Uri.encodeComponent(apiKey)}'
      '&language=zh-CN&page=$page',
    );
    try {
      final body = await fetchBody(uri);
      // 只有成功解析的响应才落盘；401 / HTTP 错误 / 坏 JSON 都不会缓存，
      // 下次仍会重新请求，不会把失败状态记住。
      final items = parseTrending(jsonDecode(body), kind: kind);
      cache.write(apiKey, kind, page, body);
      return items;
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('TMDB 推荐加载失败：$error');
    }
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
    final uri = Uri.parse(
      '$baseUrl/search/$kind?api_key=${Uri.encodeComponent(key)}'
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

  /// 默认取网实现：[fetchBody] 的替换点。
  static Future<String> _fetchBody(Uri uri) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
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
          score: score is num ? score.toDouble() : null,
          tag: 'TMDB',
          year: year,
          image: poster.isEmpty || poster == 'null'
              ? null
              : '$imageBase$poster',
          siteKey: 'tmdb',
        ),
      );
    }
    return items;
  }
}
