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
  /// 这里是**完整文案**，只进长按 Tooltip；格子上显示的是 [episodeBadge]。
  /// 单集电影的「整理后」用 [filmLabel] 保持简洁（长串网盘文件名塞不下），
  /// 但「原集名」必须返回真实集名——否则切换按钮两边一模一样、失去意义。
  /// 多集的「原集名」同样返回源站真实集名，不再合成 `片名 S01E序号`：
  /// 合成名五集前缀全同，在窄 chip 里截断后变成一模一样的串。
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
    if (originalNames) return raw;
    return episode(s, raw, index: index, aiItems: aiItems);
  }

  /// 从源站原名里取出原样的集号 token（S01E01 / 第1集 / E01 等）。
  /// 只取集号本身，不带片名与体积标签。
  static final RegExp _episodeToken = RegExp(
    r'S\d{1,3}\s*E(?:P)?\s*\d{1,4}|第\s*\d{1,4}\s*集|\bE(?:P)?\s*\d{1,4}\b',
    caseSensitive: false,
  );

  static String? _rawEpisodeToken(String raw) =>
      _episodeToken.firstMatch(raw)?.group(0)?.replaceAll(RegExp(r'\s'), '');

  /// 详情页选集 chip 上的短集号——手机上 chip 只有约 92px，装不下网盘源的
  /// 超长文件名（`[2.65GB]云初令.S01E01.4K.国语中字.mp4`），必须只显示能一眼
  /// 辨认的集号。完整名字由 [episodeForGrid] 放进长按 Tooltip。
  ///
  /// 两个状态用不同写法保留切换意义：
  /// - 「原集名」取源站原名的集号原文（S01E01 / 第1集 / E01），取不到按序号兜底；
  /// - 「整理后」走 [TitleCleaner] 的规范集号（有季 SxxExx，无季 第N集）。
  static String episodeBadge(
    AppSettings s,
    String raw, {
    required int index,
    required int episodeCount,
    required bool originalNames,
    List<String>? aiItems,
  }) {
    if (episodeCount == 1) return originalNames ? '原片' : filmLabel;
    if (originalNames) {
      final token = _rawEpisodeToken(raw);
      return token ?? '第${index + 1}集';
    }
    final parsed = TitleCleaner.parse(raw);
    final ep = parsed.episode ?? index + 1;
    if (parsed.season != null) {
      return 'S${parsed.season.toString().padLeft(2, '0')}E'
          '${ep.toString().padLeft(2, '0')}';
    }
    return '第$ep集';
  }

  /// 搜索结果标题。
  static String searchTitle(AppSettings s, String raw) {
    if (!searchEnabled(s)) return raw;
    return TitleCleaner.cleanTitle(raw);
  }
}
