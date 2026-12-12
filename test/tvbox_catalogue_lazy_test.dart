import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/tvbox_catalogue.dart';
import 'package:lai_cui_ba/services/tvbox_source.dart';

import 'support/fake_py_host.dart';

/// The home page used to fetch every category up front and wait for all of
/// them on one serial JNI worker. These tests pin the lazy contract: the first
/// paint asks for a small batch only, and the rest come on demand.
void main() {
  const classCount = 11;
  final classes = [
    for (var i = 0; i < classCount; i++)
      {'type_id': 't$i', 'type_name': '分类$i'},
  ];

  FakePyHost hostWithCategories() => FakePyHost(
        bodies: {
          'home': (_) => jsonEncode({'class': classes}),
          'category': (args) => jsonEncode({
                'list': [
                  {'vod_id': 'v${args[0]}', 'vod_name': '片${args[0]}'},
                ],
              }),
        },
      );

  TvBoxSource sourceOf(FakePyHost host) => TvBoxSource(
        host: host,
        key: 'k',
        path: 'main.py',
      );

  test('first paint fetches the source once and only the first batch', () async {
    final host = hostWithCategories();
    final catalogue = TvBoxCatalogue(sourceOf(host));

    final first = await catalogue.load();

    expect(first.ok, isTrue);
    expect(first.sections.length, TvBoxCatalogue.firstBatch);
    expect(
      host.calls.where((m) => m == 'category').length,
      TvBoxCatalogue.firstBatch,
    );
    expect(catalogue.hasMore, isTrue);
  });

  test('loadMore appends the next batch and reports when exhausted', () async {
    final host = hostWithCategories();
    final catalogue = TvBoxCatalogue(sourceOf(host));
    await catalogue.load();

    final more = await catalogue.loadMore();
    expect(more, isNotNull);
    expect(more!.sections.length, TvBoxCatalogue.nextBatch);
    expect(more.sections.first.title,
        '分类${TvBoxCatalogue.firstBatch}');

    // Drain the rest: (11 - 5 - 4) = 2 categories in the final batch.
    final last = await catalogue.loadMore();
    expect(last!.sections.length, 2);
    expect(catalogue.hasMore, isFalse);
    expect(await catalogue.loadMore(), isNull);

    // Every category was asked for exactly once across the three batches.
    expect(host.calls.where((m) => m == 'category').length, classCount);
  });

  test('categories with no titles are skipped without ending pagination',
      () async {
    final host = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't0', 'type_name': '空分类'},
                {'type_id': 't1', 'type_name': '有片分类'},
              ],
            }),
        'category': (args) => jsonEncode({
              'list': args[0] == 't0'
                  ? []
                  : [
                      {'vod_id': 'v1', 'vod_name': '片1'},
                    ],
            }),
      },
    );
    final catalogue = TvBoxCatalogue(sourceOf(host));

    final first = await catalogue.load(count: 2);

    expect(first.sections.map((e) => e.title), ['有片分类']);
    expect(catalogue.hasMore, isFalse);
  });

  test('a source that answers with no categories is not a failed refresh',
      () async {
    final host = FakePyHost(
      bodies: {'home': (_) => jsonEncode({'class': []})},
    );
    final catalogue = TvBoxCatalogue(sourceOf(host));

    final feed = await catalogue.load();

    expect(feed.ok, isTrue);
    expect(feed.sections, isEmpty);
    expect(feed.note, '这个源没有返回分类');
    expect(catalogue.hasMore, isFalse);
  });

  test('a host that never answers is still a failure', () async {
    final host = FakePyHost(
      bodies: {'home': (_) => throw StateError('源没起来')},
    );
    final catalogue = TvBoxCatalogue(sourceOf(host));

    final feed = await catalogue.load();

    expect(feed.ok, isFalse);
    expect(feed.error, '这个源这次没答上来');
  });

  test('a dead category does not block the other rails', () async {
    final host = FakePyHost(
      bodies: {
        'home': (_) => jsonEncode({
              'class': [
                {'type_id': 't0', 'type_name': '坏分类'},
                {'type_id': 't1', 'type_name': '好分类'},
              ],
            }),
        'category': (args) {
          if (args[0] == 't0') throw StateError('源挂了');
          return jsonEncode({
            'list': [
              {'vod_id': 'v1', 'vod_name': '片1'},
            ],
          });
        },
      },
    );
    final catalogue = TvBoxCatalogue(sourceOf(host));

    final feed = await catalogue.load(count: 2);

    expect(feed.sections.map((e) => e.title), ['好分类']);
  });
}
