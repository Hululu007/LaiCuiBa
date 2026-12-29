import 'dart:convert';

import 'ratings.dart';

/// 豆瓣条目（短评与评分共用 `subject_suggest` 定位）。
class DoubanSubject {
  const DoubanSubject({
    required this.id,
    required this.kind,
    required this.title,
    this.year,
    this.episode,
    this.poster,
  });

  final String id;
  final String kind; // movie / tv
  final String title;
  final int? year;
  final String? episode;
  final String? poster;

  DoubanSubject copyWith({
    String? id,
    String? kind,
    String? title,
    int? year,
    String? episode,
    String? poster,
  }) =>
      DoubanSubject(
        id: id ?? this.id,
        kind: kind ?? this.kind,
        title: title ?? this.title,
        year: year ?? this.year,
        episode: episode ?? this.episode,
        poster: poster ?? this.poster,
      );
}

/// 一条豆瓣短评（`/interests` 返回）。
class DoubanComment {
  const DoubanComment({
    required this.id,
    required this.author,
    required this.avatarUrl,
    required this.comment,
    required this.stars,
    required this.voteCount,
    required this.createdAt,
    this.ipLocation,
  });

  final String id;
  final String author;
  final String avatarUrl;
  final String comment;
  final int stars; // 0..5
  final int voteCount;
  final String createdAt; // yyyy-MM-dd HH:mm:ss
  final String? ipLocation;

  DateTime? get createdDateTime => DateTime.tryParse(
        createdAt.replaceFirst(' ', 'T'),
      );

  String relativeTime({DateTime? now}) {
    final at = createdDateTime;
    if (at == null) return createdAt;
    final diff = (now ?? DateTime.now()).difference(at);
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    if (diff.inDays < 365) return '${diff.inDays ~/ 30} 个月前';
    return '${diff.inDays ~/ 365} 年前';
  }
}

class DoubanCommentsPage {
  const DoubanCommentsPage({
    required this.total,
    required this.comments,
  });

  final int total;
  final List<DoubanComment> comments;
}

/// 豆瓣移动端公开短评接口，免登录可按 `start` / `count` 分页读取热度排序短评。
///
/// - 条目定位：`RatingsService.searchDoubanSubjects`（联想 JSON + 搜索页兜底）
/// - 短评列表：`https://m.douban.com/rexxar/api/v2/{movie|tv}/{id}/interests`
///   参数 `start` / `count` / `order_by=hot` / `status=P`。
/// 按时间排序只对登录用户开放，本应用不内置登录，只读公开的热度短评。
class DoubanCommentsService {
  DoubanCommentsService._();

  static final DoubanCommentsService instance = DoubanCommentsService._();

  static const int pageSize = 20;

  /// 与 [RatingsService.fetchBody] 共用测试接缝与浏览器请求头。
  static Future<String> _get(Uri uri) =>
      RatingsService.fetchBody(uri, RatingsService.doubanHeaders);

  Future<List<DoubanSubject>> suggest(String query) async {
    final hits = await RatingsService.searchDoubanSubjects(query);
    return [
      for (final hit in hits)
        if (hit.title.trim().isNotEmpty)
          DoubanSubject(
            id: hit.id,
            kind: hit.kind,
            title: hit.title,
            year: hit.year,
            episode: hit.episode,
            poster: hit.poster,
          ),
    ];
  }

  /// 自动把当前片名匹配到豆瓣条目；匹配不到返回 null。
  Future<DoubanSubject?> resolve(String title, {int? year}) async {
    final picked = await RatingsService.resolveDoubanSubject(
      title,
      year: year,
      fetch: RatingsService.fetchBody,
    );
    if (picked == null) return null;
    return DoubanSubject(
      id: picked.id,
      kind: picked.kind,
      title: picked.title,
      year: picked.year,
      episode: picked.episode,
      poster: picked.poster,
    );
  }

  Future<DoubanCommentsPage> fetch(
    DoubanSubject subject, {
    int start = 0,
    int count = pageSize,
  }) async {
    final uri = Uri.parse(
      '${RatingsService.doubanApi}/${subject.kind}/${subject.id}/interests'
      '?start=$start&count=$count&order_by=hot&status=P',
    );
    final body = await _get(uri);
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const DoubanCommentsPage(total: 0, comments: []);
    final total = (decoded['total'] as num?)?.toInt() ?? 0;
    final rawList = decoded['interests'];
    if (rawList is! List) {
      return DoubanCommentsPage(total: total, comments: const []);
    }
    final comments = <DoubanComment>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final text = '${raw['comment'] ?? ''}'.trim();
      if (text.isEmpty) continue;
      final user = raw['user'];
      final userMap = user is Map ? user : const <Object?, Object?>{};
      final rating = raw['rating'];
      final ratingMap = rating is Map ? rating : const <Object?, Object?>{};
      final starRaw = (ratingMap['star_count'] ?? ratingMap['value']) as num?;
      final stars = starRaw == null ? 0 : starRaw.toDouble().round().clamp(0, 5);
      final ip = '${raw['ip_location'] ?? ''}'.trim();
      comments.add(
        DoubanComment(
          id: '${raw['id'] ?? ''}',
          author: '${userMap['name'] ?? '豆瓣用户'}',
          avatarUrl: '${userMap['avatar'] ?? ''}',
          comment: text,
          stars: stars,
          voteCount: (raw['vote_count'] as num?)?.toInt() ?? 0,
          createdAt: '${raw['create_time'] ?? ''}',
          ipLocation: ip.isEmpty ? null : ip,
        ),
      );
    }
    return DoubanCommentsPage(total: total, comments: comments);
  }
}
