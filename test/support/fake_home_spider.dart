import 'dart:io';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/spider_session.dart';

/// Answers the cat home from fixed data instead of spinning up the host.
///
/// Widget tests that seed the sample source point at `example.invalid`, which
/// used to leave the home page blank-with-history; now a failed feed takes the
/// whole page (like the original), so those tests need a feed that answers.
class FakeHomeSpider extends SpiderSession {
  FakeHomeSpider({this.sectionTitle = '推荐', this.itemTitle = '示例片单资源'})
    : super(nodePath: '', hostScript: '', bundleRoot: Directory.systemTemp);

  final String sectionTitle;
  final String itemTitle;

  @override
  Future<bool> ensureLoaded({
    required String id,
    required String md5Url,
    bool force = false,
  }) async => true;

  @override
  Future<List<SpiderClass>?> home({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
  }) async => [SpiderClass(typeId: '1', name: sectionTitle)];

  @override
  Future<SpiderList> category({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
    required String tid,
    String page = '1',
    Map<String, String> filters = const {},
  }) async => SpiderList(
    items: [MediaItem(id: 'fake-home-1', title: itemTitle)],
    page: 1,
    pageCount: 1,
    total: 1,
  );

  @override
  Future<MediaItem?> detail({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
    required String vodId,
  }) async => null;
}
