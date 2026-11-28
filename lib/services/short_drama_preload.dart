import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'network_settings.dart';
import 'source_import.dart' show appDataDirectory;

/// Disk cache for the next episode of a short drama.
///
/// The setting only makes sense for a work whose episodes are direct video
/// files: an m3u8 playlist is a text manifest and cannot be cached by copying
/// the URL body. Those URLs are skipped rather than filling the cache with a
/// useless manifest. A cached file is keyed by the original URL and played via
/// a local path on the next episode, so the preload is actually consumed.
class ShortDramaPreloader {
  ShortDramaPreloader({this.directoryOverride, this._client});

  /// Test seam shared by the settings page and the shell: both create their own
  /// preloader, so a per-instance override cannot be set from one place.
  static Directory? testDirectory;

  /// Test seam for a single service instance.
  final Directory? directoryOverride;

  final HttpClient? _client;

  /// 200 MB is well above a ten-minute short drama; anything larger is almost
  /// certainly not the kind of episode this cache was meant for.
  static const maxBytes = 200 * 1024 * 1024;

  static const _extensions = {'.mp4', '.m4v', '.mkv', '.webm', '.ts'};

  static Directory defaultDirectory() =>
      Directory(p.join(appDataDirectory().path, 'short_drama_preload'));

  Directory get directory =>
      directoryOverride ??
      ShortDramaPreloader.testDirectory ??
      defaultDirectory();

  /// 只有「开关开着、当前集有真实时长且不长于上限」才值得下一集。
  static bool shouldPreload({
    required bool enabled,
    required Duration current,
    required Duration max,
  }) {
    if (!enabled || max <= Duration.zero) return false;
    return current > Duration.zero && current <= max;
  }

  static bool isDirectVideo(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    return _extensions.contains(p.extension(uri.path).toLowerCase());
  }

  String keyFor(String url) => md5.convert(utf8.encode(url)).toString();

  String? cachedPathFor(String url) {
    if (!isDirectVideo(url)) return null;
    final file = File(p.join(directory.path, '${keyFor(url)}.cache'));
    return file.existsSync() && file.lengthSync() > 0 ? file.path : null;
  }

  /// Downloads [url] once. Never throws: a failed preload simply means the
  /// viewer streams the next episode as they would have without this feature.
  Future<bool> preload(
    String url, {
    Map<String, String> headers = const {},
    required Duration currentDuration,
    required Duration maxDuration,
  }) async {
    if (!shouldPreload(
      enabled: true,
      current: currentDuration,
      max: maxDuration,
    )) {
      return false;
    }
    if (!isDirectVideo(url) || cachedPathFor(url) != null) return false;

    final client =
        _client ??
        NetworkSettings.createHttpClient(
          connectionTimeout: const Duration(seconds: 10),
        );
    File? partial;
    IOSink? sink;
    try {
      await directory.create(recursive: true);
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        NetworkSettings.userAgent(
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) LaiCuiBa/0.1',
        ),
      );
      for (final entry in headers.entries) {
        if (entry.key.toLowerCase() == 'user-agent') continue;
        request.headers.set(entry.key, entry.value);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return false;
      }

      partial = File(p.join(directory.path, '${keyFor(url)}.cache.part'));
      sink = partial.openWrite();
      var bytes = 0;
      var tooBig = false;
      await for (final chunk in response) {
        bytes += chunk.length;
        if (bytes > maxBytes) {
          tooBig = true;
          break;
        }
        sink.add(chunk);
      }
      await sink.close();
      sink = null;
      if (tooBig || bytes == 0) {
        await partial.delete();
        partial = null;
        return false;
      }
      final target = File(p.join(directory.path, '${keyFor(url)}.cache'));
      if (target.existsSync()) {
        await partial.delete();
        partial = null;
        return false;
      }
      await partial.rename(target.path);
      partial = null;
      return true;
    } on Object {
      return false;
    } finally {
      await sink?.close().catchError((Object _) {});
      if (partial != null && partial.existsSync()) {
        await partial.delete().catchError((Object _) => partial!);
      }
      if (_client == null) client.close(force: true);
    }
  }

  ({int files, int bytes}) stats() {
    if (!directory.existsSync()) return (files: 0, bytes: 0);
    var files = 0;
    var bytes = 0;
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File) continue;
      files++;
      bytes += entity.lengthSync();
    }
    return (files: files, bytes: bytes);
  }

  /// 连中断留下的 `.part` 一起清掉，避免清理后还占着空间。
  Future<int> clear() async {
    if (!directory.existsSync()) return 0;
    var removed = 0;
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File) continue;
      try {
        await entity.delete();
        removed++;
      } on Object {
        // A file still held by another process is left for the next cleanup.
      }
    }
    return removed;
  }
}
