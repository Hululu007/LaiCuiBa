import 'dart:convert';

import '../models/models.dart';
import 'config_fetcher.dart';
import 'source_catalogue.dart';

/// Test seam: the live list is plain text, so a test can hand the parser a
/// document without opening a socket.
typedef LiveTextFetcher =
    Future<({String? text, int latencyMs, String? error})> Function(String url);

/// One channel out of an M3U / TXT live list.
class LiveChannel {
  const LiveChannel({required this.name, required this.url, this.group});

  final String name;
  final String url;

  /// `group-title` in M3U, `#genre#` in TXT. Null when the list has no groups.
  final String? group;
}

/// Turns one M3U / TXT list into the rails the home page already knows how to
/// draw.
///
/// A live source has no sites and no detail action: the `#EXTINF` row *is* the
/// record, and its URL is already the stream. Keeping that URL on a play line
/// means the detail page and the player walk the same path as every other
/// source, while [MediaItem.live] tells the player there is no timeline.
class LiveCatalogue {
  const LiveCatalogue({LiveTextFetcher? fetch})
    : _fetch = fetch ?? fetchPlainText;

  final LiveTextFetcher _fetch;

  static const maxSections = 20;
  static const defaultGroup = '直播频道';

  Future<CatalogueFeed> load(SourceInfo source) async {
    final result = await _fetch(source.url);
    if (result.error != null) {
      return CatalogueFeed.failure(result.error!);
    }
    final channels = parseLiveChannels(result.text ?? '');
    if (channels.isEmpty) {
      return const CatalogueFeed.failure(
        '没读到频道，确认这是 M3U 或 TXT 直播列表',
      );
    }

    final groups = <String, List<LiveChannel>>{};
    for (final channel in channels) {
      final title = channel.group ?? defaultGroup;
      (groups[title] ??= []).add(channel);
    }
    final sections = <HomeSection>[];
    for (final entry in groups.entries.take(maxSections)) {
      if (sections.length >= maxSections) break;
      // Keep the whole group: its rail shows a sample, and 「查看全部」opens
      // this same list as a grid. Truncating here used to hide channels from
      // both, with no way to reach the rest.
      sections.add(
        HomeSection(
          title: entry.key,
          items: [for (final channel in entry.value) _itemOf(channel, source.name)],
        ),
      );
    }
    final shown = sections.fold<int>(0, (sum, s) => sum + s.items.length);
    return CatalogueFeed(
      sections: sections,
      siteName: source.name,
      note: shown < channels.length
          ? '只显示前 ${sections.length} 个分组（一共 ${channels.length} 个频道）'
          : null,
    );
  }

  MediaItem _itemOf(LiveChannel channel, String sourceName) => MediaItem(
    id: channel.url,
    title: channel.name,
    subtitle: channel.group,
    sourceName: sourceName,
    live: true,
    episodes: const ['直播'],
    playLines: [
      PlayLine(
        name: '直播',
        episodes: [PlayEpisode(label: '直播', url: channel.url)],
      ),
    ],
  );
}

/// Parses M3U `#EXTINF` rows and TXT `名称,地址` rows alike.
///
/// `#EXTINF:-1 group-title="国际",名称` supplies both the group and the name;
/// a bare URL still becomes a channel named after its host, which is better
/// than silently dropping it just because the list omitted a title.
List<LiveChannel> parseLiveChannels(String text) {
  final channels = <LiveChannel>[];
  final urlPattern = RegExp(r'https?://[^\s,]+');
  final quotedGroup = RegExp(r'group-title="([^"]*)"', caseSensitive: false);
  final bareGroup = RegExp(r'group-title=([^,]+)', caseSensitive: false);
  String? pendingName;
  String? pendingGroup;

  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final upper = line.toUpperCase();
    if (upper.startsWith('#EXTM3U')) continue;
    if (upper.startsWith('#EXTINF')) {
      final comma = line.indexOf(',');
      pendingName = comma >= 0 ? line.substring(comma + 1).trim() : null;
      final quoted = quotedGroup.firstMatch(line)?.group(1)?.trim();
      final bare = bareGroup.firstMatch(line)?.group(1)?.trim();
      pendingGroup = (quoted ?? bare)?.isEmpty == true
          ? null
          : (quoted ?? bare);
      continue;
    }
    if (upper.startsWith('#GENRE#')) {
      final group = line.substring('#GENRE#'.length).trim();
      pendingGroup = group.isEmpty ? null : group;
      continue;
    }
    if (line.startsWith('#')) continue;

    final match = urlPattern.firstMatch(line);
    if (match == null) continue;
    final url = match.group(0)!.replaceAll('"', '').replaceAll("'", '');
    var name = pendingName;
    if (name == null || name.isEmpty) {
      final prefix = line
          .substring(0, match.start)
          .replaceAll(RegExp(r'[,#]+$'), '')
          .trim();
      name = prefix.isEmpty ? _hostOf(url) : prefix;
    }
    channels.add(
      LiveChannel(name: name, url: url, group: pendingGroup),
    );
    pendingName = null;
  }
  return channels;
}

String _hostOf(String url) => Uri.tryParse(url)?.host ?? url;
