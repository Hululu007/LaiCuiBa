import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/models.dart';

/// 原版 1.1.9 详情页 / 首页横幅上的评分标识。
///
/// 评分来源不同，徽章样式也不同（1:1 量取自原版轮播评分排）：
/// - 豆瓣：15x15 绿底白「豆」（#00B51D），右侧 4px 后白色分数；
/// - TMDB：30x13 官方品牌「绿→蓝」渐变底深蓝近黑「TMDB」（#0D253F），右侧 4px 后白色分数；
/// - Trakt：16x16 玫红→紫红渐变圆形白勾，右侧 4px 后白色分数。
///
/// 首页横幅与详情页共用同一实现，避免两处像素走偏。
class ScoreBadge extends StatelessWidget {
  const ScoreBadge({
    super.key,
    required this.score,
    this.label = '豆',
  });

  final double score;

  /// 评分来源标记：'豆'（猫源 vod_remarks / 豆瓣）、'TMDB'、'Trakt'。
  final String label;

  @override
  Widget build(BuildContext context) {
    final tmdb = label == 'TMDB';
    final trakt = label == 'Trakt';
    final imdb = label == 'IMDb';
    final tomatoes = label == '番茄';
    final popcorn = label == '爆米花';
    final metacritic = label == 'MC';
    final percent = tomatoes || popcorn || metacritic;
    final compact = tmdb || imdb || percent;
    final badgeColor = switch (label) {
      'IMDb' => const Color(0xFFF5C518),
      '番茄' => const Color(0xFFFA320A),
      '爆米花' => const Color(0xFFFF6B35),
      'MC' => const Color(0xFF00A651),
      _ => null,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (trakt)
          Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFDC2947), Color(0xFFB23898)],
              ),
            ),
            child: const Icon(
              Icons.check,
              size: 13,
              color: Colors.white,
            ),
          )
        else
          Container(
            width: compact ? null : 16,
            height: compact ? 13 : 17,
            // 原版 TMDB 标文字左右各约 2px 留白（整标约 30x13），用内边距而非定宽，
            // 避免不同字体下「TMDB」贴边或被裁切；MDBList 四枚同规格。
            padding: compact ? const EdgeInsets.symmetric(horizontal: 2) : null,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              // TMDB 用品牌渐变（#01D277 → #01B5E1），不复用豆瓣绿。
              gradient: tmdb
                  ? const LinearGradient(
                      colors: [Color(0xFF01D277), Color(0xFF01B5E1)],
                    )
                  : null,
              color: tmdb ? null : (badgeColor ?? LcbColors.scoreGreen),
              borderRadius: BorderRadius.circular(LcbRadius.xs),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: compact ? 9 : LcbType.labelSmall,
                fontWeight: FontWeight.w800,
                // TMDB 与 IMDb 是浅底深字，其余为白字。
                color: (tmdb || imdb)
                    ? const Color(0xFF0D253F)
                    : Colors.white,
                height: 1,
              ),
            ),
          ),
        const SizedBox(width: 4),
        Text(
          percent ? score.round().toString() : score.toStringAsFixed(1),
          style: const TextStyle(
            fontSize: LcbType.bodyLarge,
            fontWeight: FontWeight.w600,
            color: Colors.white,
            height: 1,
          ),
        ),
      ],
    );
  }
}

/// 原版 `rating_row.dart`：按来源并排显示每份评分，豆瓣与 TMDB 各有自己的徽章和分数，
/// 不再用单 `score`/`tag` 二选一互相覆盖。Trakt 有数据时同样自动入排。
class RatingRow extends StatelessWidget {
  const RatingRow({super.key, required this.ratings});

  final List<MediaRating> ratings;

  /// 原版评分排顺序：TMDB → Trakt → 豆瓣 → MDBList 四源。
  static const List<String> _sourceOrder = [
    MediaRating.sourceTmdb,
    MediaRating.sourceTrakt,
    MediaRating.sourceDouban,
    MediaRating.sourceImdb,
    MediaRating.sourceTomatoes,
    MediaRating.sourcePopcorn,
    MediaRating.sourceMetacritic,
  ];

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final source in _sourceOrder) {
      final rating = ratings.firstWhere(
        (r) => r.source == source,
        orElse: () => const MediaRating('', -1),
      );
      if (rating.score <= 0) continue;
      children.add(
        ScoreBadge(
          score: rating.score,
          label: switch (source) {
            MediaRating.sourceTmdb => 'TMDB',
            MediaRating.sourceTrakt => 'Trakt',
            MediaRating.sourceImdb => 'IMDb',
            MediaRating.sourceTomatoes => '番茄',
            MediaRating.sourcePopcorn => '爆米花',
            MediaRating.sourceMetacritic => 'MC',
            _ => '豆',
          },
        ),
      );
    }
    // 七源齐配时窄屏一行放不下，用 Wrap 自动换行而不是溢出。
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }
}
