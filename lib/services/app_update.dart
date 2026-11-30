import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_info.dart';
import 'network_settings.dart';

/// A published release, reduced to what the update dialog actually shows.
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.notes,
    required this.pageUrl,
    required this.assets,
  });

  /// Raw tag, e.g. `v0.1.9`.
  final String tag;

  /// Release body (CHANGELOG section) shown as the update notes.
  final String notes;

  /// Human-facing release page on GitHub.
  final String pageUrl;

  /// Direct download links, Windows zip and Android APKs included.
  final List<String> assets;

  /// Tag with a leading `v`/`V` removed, e.g. `0.1.9`.
  String get version => tag.replaceFirst(RegExp(r'^[vV]'), '');
}

/// Never throws: network and parse failures come back as [error].
class UpdateCheckResult {
  const UpdateCheckResult._({
    this.release,
    this.error,
    required this.hasUpdate,
  });

  const UpdateCheckResult.failure(String message)
    : this._(error: message, hasUpdate: false);

  const UpdateCheckResult.upToDate(AppRelease release)
    : this._(release: release, hasUpdate: false);

  const UpdateCheckResult.available(AppRelease release)
    : this._(release: release, hasUpdate: true);

  final AppRelease? release;
  final String? error;
  final bool hasUpdate;
  bool get ok => error == null;
}

/// Compares dotted numeric versions (`v` prefix allowed, missing parts = 0).
/// Returns -1 when [a] < [b], 0 when equal, 1 when [a] > [b].
int compareAppVersion(String a, String b) {
  List<int> parts(String raw) => raw
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('.')
      .map((e) => int.tryParse(e.trim()) ?? 0)
      .toList();
  final x = parts(a);
  final y = parts(b);
  final length = x.length > y.length ? x.length : y.length;
  for (var i = 0; i < length; i++) {
    final left = i < x.length ? x[i] : 0;
    final right = i < y.length ? y[i] : 0;
    if (left != right) return left < right ? -1 : 1;
  }
  return 0;
}

/// Rewrites a GitHub release asset URL through the same proxy Node downloads
/// already use. Non-GitHub links are left alone; the official URL stays in
/// [AppRelease.assets] for 「复制官方下载地址」.
String proxiedDownloadUrl(String url) {
  const prefix = 'https://gh-proxy.org/';
  if (url.startsWith(prefix)) return url;
  if (url.startsWith('https://github.com/') ||
      url.startsWith('https://objects.githubusercontent.com/')) {
    return '$prefix$url';
  }
  return url;
}

/// Picks the release asset built for the current device.
///
/// CI publishes exactly three assets, in this order: arm64 APK, armv7 APK,
/// Windows zip. Taking `assets.first` therefore hands Windows users an APK.
/// Android prefers arm64 and falls back to armv7; other platforms get null so
/// the caller can fall back to the release page. Matching is by file name,
/// never by position, so a reordered release stays correct.
String? pickReleaseAsset(
  List<String> assets, {
  required bool isAndroid,
  required bool isWindows,
}) {
  String? match(String needle) {
    for (final url in assets) {
      final name = url.split('/').last.toLowerCase();
      if (name.contains(needle)) return url;
    }
    return null;
  }

  if (isAndroid) return match('arm64-v8a') ?? match('armeabi-v7a');
  if (isWindows) return match('windows-x64');
  return null;
}

/// Checks the project's GitHub Releases for a newer version.
///
/// One mainland-friendly proxy is tried first, direct GitHub last: both were
/// measured on 2026-11-30 (gh-proxy 200/1.6s, direct 200/0.9s here). Other
/// mirrors were checked and rejected — jsDelivr cannot proxy the Releases API,
/// gitmirror-style hosts were unreachable or returned 404, and gh-proxy.com is
/// the same service as gh-proxy.org (no real redundancy).
/// [http] and [endpoints] are injectable so tests use a local HttpServer.
class AppUpdateChecker {
  AppUpdateChecker({
    HttpClient? http,
    this.repo = 'zhujinrun/LaiCuiBa',
    this.currentVersion = LcbAppInfo.version,
    Uri? endpointOverride,
    List<Uri>? endpoints,
    Duration? timeout,
  })  : _http = http ?? NetworkSettings.createHttpClient(),
        _endpointOverrides = endpoints ??
            (endpointOverride == null ? null : [endpointOverride]),
        _timeout = timeout ?? const Duration(seconds: 8);

  final HttpClient _http;
  final String repo;
  final String currentVersion;
  final List<Uri>? _endpointOverrides;
  final Duration _timeout;

  List<Uri> endpoints() =>
      _endpointOverrides ??
      [
        Uri.parse(
          'https://gh-proxy.org/https://api.github.com/repos/$repo/releases/latest',
        ),
        Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
      ];

  /// Tries every endpoint in order; only a total failure becomes an error,
  /// so a blocked proxy never hides a reachable release.
  Future<UpdateCheckResult> check() async {
    UpdateCheckResult? last;
    for (final endpoint in endpoints()) {
      last = await _checkOne(endpoint);
      if (last.ok || last.release != null) return last;
    }
    return last ?? const UpdateCheckResult.failure('检查失败：没有可用线路');
  }

  Future<UpdateCheckResult> _checkOne(Uri endpoint) async {
    HttpClientRequest request;
    try {
      request = await _http.getUrl(endpoint).timeout(_timeout);
      request.headers
        ..set('Accept', 'application/vnd.github+json')
        ..set('User-Agent', 'LaiCuiBa/${LcbAppInfo.version}');
    } catch (error) {
      return UpdateCheckResult.failure('检查失败：$error');
    }

    HttpClientResponse response;
    try {
      response = await request.close().timeout(_timeout);
    } catch (error) {
      return UpdateCheckResult.failure('检查失败：$error');
    }
    try {
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != 200) {
        return UpdateCheckResult.failure(
          '检查失败：HTTP ${response.statusCode}',
        );
      }
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        return const UpdateCheckResult.failure('检查失败：返回内容格式不对');
      }
      final tag = json['tag_name'];
      if (tag is! String || tag.trim().isEmpty) {
        return const UpdateCheckResult.failure('检查失败：没有版本号');
      }
      final notes = json['body'] is String ? json['body'] as String : '';
      final pageUrl = json['html_url'] is String
          ? json['html_url'] as String
          : 'https://github.com/$repo/releases';
      final rawAssets = json['assets'];
      final assets = <String>[];
      if (rawAssets is List) {
        for (final item in rawAssets) {
          if (item is Map && item['browser_download_url'] is String) {
            assets.add(item['browser_download_url'] as String);
          }
        }
      }
      final release = AppRelease(
        tag: tag.trim(),
        notes: notes.trim(),
        pageUrl: pageUrl,
        assets: List.unmodifiable(assets),
      );
      return compareAppVersion(release.version, currentVersion) > 0
          ? UpdateCheckResult.available(release)
          : UpdateCheckResult.upToDate(release);
    } catch (error) {
      return UpdateCheckResult.failure('检查失败：$error');
    }
  }
}
