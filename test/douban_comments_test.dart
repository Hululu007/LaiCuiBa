import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/core/theme.dart';
import 'package:lai_cui_ba/services/douban_comments.dart';
import 'package:lai_cui_ba/services/ratings.dart';
import 'package:lai_cui_ba/ui/widgets/comments_dialog.dart';

void main() {
  final originalFetch = RatingsService.fetchBody;

  const suggestJson = '[{"title":"云初令","year":"2026","episode":"24",'
      '"img":"https://img3.doubanio.com/p.jpg","id":"37069655","type":"movie"}]';

  String interestsJson(String now) {
    final created = DateTime.now()
        .subtract(const Duration(days: 19))
        .toString()
        .replaceFirst('T', ' ')
        .substring(0, 19);
    return jsonEncode({
      'start': 0,
      'count': 20,
      'total': 58028,
      'interests': [
        {
          'id': '5010035120',
          'comment': '谁敢听这个原声台词，剧情好好看好好看',
          'create_time': created,
          'vote_count': 2090,
          'rating': {'star_count': 2, 'value': 2, 'max': 5},
          'user': {'name': '你没事吧', 'avatar': ''},
        },
        {
          'id': '5011314600',
          'comment': '太好看了呜呜，呆果子我们先分手，我先回归长剧了',
          'create_time': now,
          'vote_count': 3415,
          'rating': {'star_count': 5, 'value': 5, 'max': 5},
          'user': {'name': '不只是鹿过', 'avatar': ''},
        },
      ],
    });
  }

  setUp(() {
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return suggestJson;
      if (uri.path.contains('/interests')) {
        return interestsJson(
          DateTime.now().toString().replaceFirst('T', ' ').substring(0, 19),
        );
      }
      throw FormatException('unexpected uri: $uri');
    };
  });

  tearDown(() => RatingsService.fetchBody = originalFetch);

  Future<void> openComments(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildBclTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCommentsDialog(context, title: '云初令'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pumpAndSettle();
  }

  test('豆瓣短评解析条目、总数、星级与相对时间', () async {
    final service = DoubanCommentsService.instance;
    final subject = await service.resolve('云初令', year: 2026);
    expect(subject, isNotNull);
    expect(subject!.id, '37069655');
    expect(subject.title, '云初令');
    expect(subject.episode, '24');

    final page = await service.fetch(subject);
    expect(page.total, 58028);
    expect(page.comments, hasLength(2));
    expect(page.comments.first.author, '你没事吧');
    expect(page.comments.first.stars, 2);
    expect(page.comments.first.voteCount, 2090);
    expect(page.comments.first.relativeTime(), '19 天前');
    expect(page.comments.last.stars, 5);
  });

  test('公开短评请求固定 order_by=hot 且不携带 Cookie', () async {
    Uri? seen;
    Map<String, String>? seenHeaders;
    RatingsService.fetchBody = (uri, headers) async {
      seen = uri;
      seenHeaders = headers;
      return interestsJson(
        DateTime.now().toString().replaceFirst('T', ' ').substring(0, 19),
      );
    };
    await DoubanCommentsService.instance.fetch(
      const DoubanSubject(id: '37069655', kind: 'movie', title: '云初令'),
    );
    expect(seen.toString(), contains('order_by=hot'));
    expect(seenHeaders!.containsKey('Cookie'), isFalse);
    expect(seenHeaders!['Referer'], 'https://m.douban.com/');
  });

  test('subject_suggest 与 /search 被风控时从公开搜索页恢复豆瓣条目', () async {
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return '[]';
      if (uri.path == '/rexxar/api/v2/search') {
        throw const FormatException('403 need_login');
      }
      if (uri.path == '/movie/subject_search') {
        return r'''
          window.__DATA__ = {"count": 1, "items": [{
            "id": 37069655,
            "title": "云初令\u200e (2026)",
            "cover_url": "https://img3.doubanio.com/p.jpg",
            "rating": {"value": 6.3},
            "more_url": "onclick=\"moreurl(this,{is_tv:'1'})\"",
            "labels": [{"text": "剧集"}]
          }]};
        ''';
      }
      throw FormatException('unexpected uri: $uri');
    };
    final subject = await DoubanCommentsService.instance.resolve(
      '云初令',
      year: 2026,
    );
    expect(subject, isNotNull);
    expect(subject!.id, '37069655');
    expect(subject.title, '云初令');
    expect(subject.year, 2026);
    expect(subject.kind, 'tv');
    expect(subject.poster, 'https://img3.doubanio.com/p.jpg');
  });

  testWidgets('滚动到底部继续加载下一页豆瓣短评', (tester) async {
    final starts = <int>[];
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return suggestJson;
      if (uri.path.contains('/interests')) {
        final start = int.parse(uri.queryParameters['start'] ?? '0');
        starts.add(start);
        final offset = start == 0 ? 0 : 100;
        return jsonEncode({
          'start': start,
          'count': 20,
          'total': 40,
          'interests': [
            for (var i = 0; i < 20; i++)
              {
                'id': '${offset + i}',
                'comment': '短评 ${offset + i}',
                'create_time': '2026-12-01 12:00:00',
                'vote_count': 10,
                'rating': {'star_count': 5},
                'user': {'name': '用户 ${offset + i}', 'avatar': ''},
              },
          ],
        });
      }
      throw FormatException('unexpected uri: $uri');
    };

    await openComments(tester);

    expect(find.textContaining('共 40 条 · 已加载 20 条'), findsOneWidget);
    expect(find.text('短评 100'), findsNothing);

    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();

    expect(starts, contains(20));
    expect(find.text('短评 100'), findsOneWidget);
    expect(find.textContaining('共 40 条 · 已加载 40 条'), findsOneWidget);
  });

  testWidgets('评论弹框展示真实豆瓣短评与条目信息', (tester) async {
    await openComments(tester);

    expect(find.byKey(commentsDialogShellKey), findsOneWidget);
    expect(find.text('云初令'), findsOneWidget);
    expect(find.text('2026 · 24 集'), findsOneWidget);
    expect(find.textContaining('共 58028 条 · 已加载 2 条'), findsOneWidget);
    expect(find.text('你没事吧'), findsOneWidget);
    expect(find.text('谁敢听这个原声台词，剧情好好看好好看'), findsOneWidget);
    expect(find.text('不只是鹿过'), findsOneWidget);
    expect(find.text('2090'), findsOneWidget);
    expect(find.text('19 天前'), findsOneWidget);
    expect(find.text('更换'), findsOneWidget);
    expect(find.text('读取评论不需要登录。'), findsOneWidget);

    // 顺序/倒序切换图标，默认倒序。
    expect(find.byTooltip('倒序（点击改为正序）'), findsOneWidget);
    await tester.tap(find.byTooltip('倒序（点击改为正序）'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('正序（点击改为倒序）'), findsOneWidget);
  });

  testWidgets('点时间排序只显示提示，不发时间排序请求，也没有 Cookie 登录入口',
      (tester) async {
    final orders = <String>[];
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return suggestJson;
      if (uri.path.contains('/interests')) {
        orders.add(uri.queryParameters['order_by'] ?? '');
        return interestsJson('2026-12-01 12:00:00');
      }
      throw FormatException('unexpected uri: $uri');
    };

    await openComments(tester);
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();

    expect(orders, isNot(contains('time')));
    expect(find.text('豆瓣只对登录用户开放按时间排序的短评'), findsOneWidget);
    expect(find.text('登录豆瓣'), findsNothing);
    expect(find.text('打开豆瓣登录'), findsNothing);
    expect(find.text('保存并查看时间排序'), findsNothing);
    expect(find.text('粘贴豆瓣 Cookie'), findsNothing);

    await tester.tap(find.text('热度'));
    await tester.pumpAndSettle();
    expect(find.text('不只是鹿过'), findsOneWidget);
  });

  testWidgets('正序下翻页后整表仍单调，不会把新页插到旧页前', (tester) async {
    final starts = <int>[];
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return suggestJson;
      if (uri.path.contains('/interests')) {
        final start = int.parse(uri.queryParameters['start'] ?? '0');
        starts.add(start);
        final offset = start == 0 ? 0 : 100;
        return jsonEncode({
          'start': start,
          'count': 6,
          'total': 12,
          'interests': [
            for (var i = 0; i < 6; i++)
              {
                'id': '${offset + i}',
                'comment': '短评 ${offset + i}',
                'create_time': '2026-12-01 12:00:00',
                'vote_count': 10,
                'rating': {'star_count': 5},
                'user': {'name': '用户 ${offset + i}', 'avatar': ''},
              },
          ],
        });
      }
      throw FormatException('unexpected uri: $uri');
    };

    await openComments(tester);
    await tester.tap(find.byTooltip('倒序（点击改为正序）'));
    await tester.pumpAndSettle();

    expect(tester.getRect(find.text('短评 5')).top,
        lessThan(tester.getRect(find.text('短评 4')).top));

    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(starts, contains(6));
    // 滚回顶部：第二页（100..105，更旧）整体排在第一页（0..5）之前。
    await tester.drag(find.byType(ListView).last, const Offset(0, 6000));
    await tester.pumpAndSettle();
    expect(find.text('短评 105'), findsOneWidget);
    expect(find.text('短评 5'), findsNothing);
    expect(tester.getRect(find.text('短评 105')).top,
        lessThan(tester.getRect(find.text('短评 104')).top));
  });

  testWidgets('短评加载遇到临时故障可重试', (tester) async {
    var fail = true;
    RatingsService.fetchBody = (uri, headers) async {
      if (uri.path.contains('subject_suggest')) return suggestJson;
      if (uri.path.contains('/interests')) {
        if (fail) throw const RatingsHttpException(503);
        return interestsJson('2026-12-01 12:00:00');
      }
      throw FormatException('unexpected uri: $uri');
    };

    await openComments(tester);
    expect(find.text('豆瓣短评暂时无法读取，请稍后重试'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('豆瓣短评暂时无法读取，请稍后重试'), findsNothing);
    expect(find.text('不只是鹿过'), findsOneWidget);
  });
}
