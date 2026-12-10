import '../../models/models.dart';
import 'ai_title_cleaner.dart';
import 'title_cleaner.dart';

/// 根据设置决定「显示层」的集名/标题净化。只改显示，不影响播放与续播。
/// 本地规则同步生效（原版「本机整理」）；开了 AI 且配置就绪时，
/// 由详情页调用 [primeEpisodes] 异步整理一次并写入内存缓存，整理完刷新显示。
class TitleCleanDisplay {
  TitleCleanDisplay._();

  /// 内存缓存：key 为稳定标识（siteKey+title），value 为整理后的集名表。
  /// 不持久化——AI 结果随配置/模型变化，下次打开重新整理（对齐原版「下次重新整理」）。
  static final Map<String, List<String>> _episodeCache = {};

  /// 设置页「清除 AI 整理缓存」：丢掉内存里的整理结果，下次打开重新整理。
  static void clearCache() => _episodeCache.clear();

  static bool episodeEnabled(AppSettings s) =>
      s.titleCleanEnabled && s.titleCleanDetail;

  static bool searchEnabled(AppSettings s) =>
      s.titleCleanEnabled && s.titleCleanSearch;

  static String _cacheKey(String seed) => seed.trim();

  /// 该片是否已有 AI 整理结果。
  static List<String>? cachedEpisodes(String seed) => _episodeCache[_cacheKey(seed)];

  /// 详情页异步预整理。返回是否发生了内容变化（供调用方决定是否 setState）。
  static Future<bool> primeEpisodes({
    required String seed,
    required List<String> raw,
    required AppSettings s,
  }) async {
    if (!episodeEnabled(s) || !s.titleCleanUseAi || raw.isEmpty) return false;
    if (s.aiApiKey.trim().isEmpty || s.aiBaseUrl.trim().isEmpty) return false;
    final config = AiTitleConfig(
      baseUrl: s.aiBaseUrl,
      model: s.aiModel,
      apiKey: s.aiApiKey,
    );
    final result = await AiTitleCleaner.cleanEpisodes(
      raw,
      config,
      onlyEpisodeNumber: s.titleCleanOnlyNumber,
    );
    if (result.usedFallback) return false;
    final key = _cacheKey(seed);
    final before = _episodeCache[key];
    final changed = before == null ||
        before.length != result.items.length ||
        !_same(before, result.items);
    _episodeCache[key] = result.items;
    return changed;
  }

  static bool _same(List<String> a, List<String> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 单集片源（电影）的集名。
  ///
  /// TVBox/网盘源常把整串文件名当唯一一集的集名（如
  /// `[1.54GB]（2026）美国 Holy.Father.2026.1080p`），按钮和选集格都塞不下，
  /// 加省略号也只是截断难看的字符串。单集统一显示「正片」——没丢信息：
  /// 片名/年份/地区已在详情头部，集号对电影本就没有意义。
  static const filmLabel = '正片';

  /// 只有一集时返回 [filmLabel]；多集返回空串，调用方继续走原净化逻辑。
  static String filmOrEmpty(int episodeCount) =>
      episodeCount == 1 ? filmLabel : '';

  /// 详情页选集列表的显示文案。
  static String episode(
    AppSettings s,
    String raw, {
    required int index,
    List<String>? aiItems,
  }) {
    if (!episodeEnabled(s)) return raw;
    if (s.titleCleanUseAi && aiItems != null && index < aiItems.length) {
      return aiItems[index];
    }
    return TitleCleaner.cleanEpisode(
      raw,
      index: index,
      onlyEpisodeNumber: s.titleCleanOnlyNumber,
    );
  }

  /// 详情页选集格文案，含「原集名 / 整理后」切换。
  ///
  /// 单集电影的「整理后」用 [filmLabel] 保持简洁（长串网盘文件名塞不下），
  /// 但「原集名」必须返回真实集名——否则切换按钮两边一模一样、失去意义。
  /// 多集沿用原逻辑：原集名拼片名+集号，整理后走本地/AI 净化。
  static String episodeForGrid(
    AppSettings s,
    String raw, {
    required int index,
    required int episodeCount,
    required bool originalNames,
    required String title,
    List<String>? aiItems,
  }) {
    if (episodeCount == 1) {
      return originalNames ? raw : filmLabel;
    }
    if (originalNames) return '$title S01E${index + 1}';
    return episode(s, raw, index: index, aiItems: aiItems);
  }

  /// 搜索结果标题。
  static String searchTitle(AppSettings s, String raw) {
    if (!searchEnabled(s)) return raw;
    return TitleCleaner.cleanTitle(raw);
  }
}
