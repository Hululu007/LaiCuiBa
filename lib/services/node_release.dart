import 'dart:io';

import 'package:path/path.dart' as p;

import 'network_settings.dart';
import 'node_channel.dart';

/// One-click install of the Node runtime used by 猫源.
///
/// The APK intentionally ships no libnode.so (mirroring the original); this
/// downloads the OFFICIAL nodejs-mobile v18.20.4 Android release zip through
/// an HTTP proxy prefix, then hands the file to [NodeChannel.install], which
/// extracts the entry for this device's ABI and verifies its SHA256 against
/// the two hashes pinned from the original APK. This class never accepts a
/// download on faith: the native layer is the single source of truth, so a
/// proxy that returns an error page or a tampered zip fails the hash check.
///
/// Kept separate from [NodeChannel] so the URL/proxy list and download logic
/// are pure Dart and testable on the desktop without a MethodChannel.
class NodeRelease {
  NodeRelease({HttpClient? client, List<String>? urls, required this.install})
    : _urls = urls ?? NodeRelease.urls(),
      _client =
          client ??
          NetworkSettings.createHttpClient(
            connectionTimeout: const Duration(seconds: 20),
          );

  static const version = '18.20.4';
  static const asset = 'nodejs-mobile-v18.20.4-android.zip';
  static const upstream =
      'https://github.com/nodejs-mobile/nodejs-mobile/releases/download/'
      'v$version/$asset';

  /// Candidate download URLs, most likely to work in mainland China first.
  ///
  /// A proxy prefix takes the full upstream URL as its path, e.g.
  /// `https://gh-proxy.org/https://github.com/...`. Both proxies were verified
  /// on 2026-11-29 to serve the exact same 54.63 MB zip whose libnode.so hashes
  /// match [NodeRuntime]'s pinned values. Direct GitHub is kept last for users
  /// who can reach it natively. No fake/mirror-only hosts are hardcoded.
  static List<String> urls() => [
    'https://gh-proxy.org/$upstream',
    'https://ghfast.top/$upstream',
    upstream,
  ];

  final HttpClient _client;
  final List<String> _urls;

  /// Callback that receives a downloaded zip path and returns the resulting
  /// state. In production this is [NodeChannel.install]; tests inject a fake
  /// so no native host is needed.
  final Future<NodeState> Function(String path) install;

  /// Downloads the release zip and installs it. Returns the new state from
  /// [install]. Throws [NodeReleaseException] with the last real error if no
  /// candidate succeeds.
  Future<NodeState> downloadAndInstall({required String targetDir}) async {
    final dir = Directory(targetDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final target = File(p.join(dir.path, asset));

    Object? lastError;
    for (final url in _urls) {
      try {
        if (target.existsSync()) target.deleteSync();
        await _download(url, target);
        // Hand off to native: it extracts <abi>/libnode.so and checks SHA256.
        // A verify failure is a real error and must not be retried on another
        // proxy (that would hide a tampered/broken package).
        return await install(target.path);
      } on NodeChannelException {
        rethrow;
      } on Object catch (e) {
        lastError = e;
        if (target.existsSync()) target.deleteSync();
      }
    }
    throw NodeReleaseException(
      lastError == null ? '下载失败：没有可用的下载地址' : '下载失败：$lastError',
    );
  }

  Future<void> _download(String url, File target) async {
    final uri = Uri.parse(url);
    final request = await _client
        .getUrl(uri)
        .timeout(const Duration(seconds: 30));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      NetworkSettings.userAgent('LaiCuiBa/1.0'),
    );
    final response = await request.close().timeout(const Duration(seconds: 60));
    if (response.statusCode != HttpStatus.ok) {
      response.drain();
      throw 'HTTP ${response.statusCode}';
    }
    // Stream to disk: the zip is ~55 MB and must never be held in memory.
    final sink = target.openWrite();
    try {
      await response.pipe(sink);
    } finally {
      await sink.close();
    }
    if (target.lengthSync() < 1024) {
      throw '下载内容过小，不是有效的安装包';
    }
  }
}

class NodeReleaseException implements Exception {
  const NodeReleaseException(this.message);

  final String message;

  @override
  String toString() => message;
}
