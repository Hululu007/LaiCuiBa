import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/live_catalogue.dart';

SourceInfo _source() => const SourceInfo(
  id: 'live-1',
  type: 'live',
  name: '悦畅直播',
  url: 'https://raw.githubusercontent.com/example/list.m3u',
);

void main() {
  group('parseLiveChannels', () {
    test('M3U 的分组和频道名落在频道上', () {
      final channels = parseLiveChannels(
        '#EXTM3U\n'
        '#EXTINF:-1 group-title="国际",甲频道\n'
        'https://cdn.example/a.m3u8\n'
        '#EXTINF:-1 group-title="本地",乙频道\n'
        'http://cdn.example/b.m3u8\n',
      );
      expect(channels, hasLength(2));
      expect(channels.first.name, '甲频道');
      expect(channels.first.group, '国际');
      expect(channels.first.url, 'https://cdn.example/a.m3u8');
      expect(channels.last.group, '本地');
    });

    test('TXT 的 #genre# 和 名称,地址 也读得出来', () {
      final channels = parseLiveChannels(
        '#genre#本地\n丙频道,http://cdn.example/c.m3u8\n',
      );
      expect(channels, hasLength(1));
      expect(channels.single.name, '丙频道');
      expect(channels.single.group, '本地');
    });

    test('没有标题的裸 URL 用主机名兜底', () {
      final channels = parseLiveChannels('https://cdn.example/d.m3u8\n');
      expect(channels.single.name, 'cdn.example');
      expect(channels.single.group, isNull);
    });
  });

  group('LiveCatalogue.load', () {
    test('把频道按分组变成首页列表，并标记为直播', () async {
      final catalogue = LiveCatalogue(
        fetch: (url) async => (
          text:
              '#EXTM3U\n'
              '#EXTINF:-1 group-title="国际",甲频道\n'
              'https://cdn.example/a.m3u8\n',
          latencyMs: 12,
          error: null,
        ),
      );

      final feed = await catalogue.load(_source());

      expect(feed.ok, isTrue);
      expect(feed.sections, hasLength(1));
      expect(feed.sections.first.title, '国际');
      final item = feed.sections.first.items.single;
      expect(item.title, '甲频道');
      expect(item.live, isTrue);
      expect(item.playLines.single.episodes.single.url, 'https://cdn.example/a.m3u8');
      // 拷贝路径不能把直播标记丢掉，否则详情页换图后会按点播画进度条。
      expect(item.withPosterFrom(item).live, isTrue);
      expect(item.withDetail(title: '新标题').live, isTrue);
    });

    test('一组的频道全部留下，不再截到 200 个', () async {
      final buffer = StringBuffer('#EXTM3U\n');
      for (var i = 1; i <= 230; i++) {
        buffer.writeln('#EXTINF:-1 group-title="卫视",频道$i');
        buffer.writeln('https://cdn.example/ch$i.m3u8');
      }
      final catalogue = LiveCatalogue(
        fetch: (url) async => (
          text: buffer.toString(),
          latencyMs: 4,
          error: null,
        ),
      );

      final feed = await catalogue.load(_source());

      expect(feed.sections, hasLength(1));
      expect(feed.sections.single.items, hasLength(230));
      expect(feed.sections.single.items.last.title, '频道230');
      expect(feed.note, isNull);
    });

    test('拉取失败和空列表都明确报错', () async {
      final failed = LiveCatalogue(
        fetch: (url) async => (text: null, latencyMs: 3, error: '请求超时（20 秒）'),
      );
      final empty = LiveCatalogue(
        fetch: (url) async => (text: '#EXTM3U\n', latencyMs: 3, error: null),
      );

      expect((await failed.load(_source())).error, contains('请求超时'));
      expect(
        (await empty.load(_source())).error,
        contains('没读到频道'),
      );
    });
  });
}
