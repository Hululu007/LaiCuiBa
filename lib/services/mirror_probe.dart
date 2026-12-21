/// Speed probe for the built-in GitHub mirror prefixes.
///
/// The probe measures what downloads actually need: time to first byte
/// ("延迟") and throughput on a real release asset ("下载"), not just an API
/// ping. Measurements are cached in memory for the session, and the winner is
/// persisted so auto mode keeps leading with it after a restart.
library;

import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_info.dart';
import 'github_mirrors.dart';
import 'network_settings.dart';

/// One mirror's probe outcome.
class MirrorProbeResult {
  const MirrorProbeResult({
    required this.prefix,
    this.latencyMs,
    this.speedBytesPerSecond,
    this.error,
  });

  factory MirrorProbeResult.unavailable(String prefix, String error) =>
      MirrorProbeResult(prefix: prefix, error: error);

  final String prefix;

  /// Milliseconds from starting the request to the first response headers
  /// (approximates TTFB through the proxy).
  final int? latencyMs;

  /// Throughput over the sampled range, in bytes per second.
  final double? speedBytesPerSecond;

  /// Short Chinese reason shown as "不可用" in the UI; null when usable.
  final String? error;

  bool get ok => error == null && speedBytesPerSecond != null;

  String get label => GitHubMirrors.labelFor(prefix);

  double get speedKBps => (speedBytesPerSecond ?? 0) / 1024;
}

/// Probe function shape, injectable so tests need no real network.
typedef MirrorProbeFn = Future<MirrorProbeResult> Function(String prefix);

/// Probes the mirror pool and remembers the fastest one.
class MirrorProbe {
  MirrorProbe._();

  /// Stable public release asset used as the speed sample. Old release assets
  /// stay available on GitHub, so this does not depend on the current version.
  static const sampleUrl =
      'https://github.com/zhujinrun/LaiCuiBa/releases/download/v0.5.7/'
      'LaiCuiBa-0.5.7-android-arm64-v8a.apk';

  /// Only the first 128 KiB are read; the transfer is aborted afterwards so a
  /// probe never downloads a whole package.
  static const sampleBytes = 128 * 1024;

  /// Hard budget for each request (headers and each read).
  static const timeout = Duration(seconds: 6);

  /// A stored winner older than this is discarded at startup.
  static const staleAfter = Duration(hours: 24);

  static const _bestKey = 'lcb_github_mirror_best';
  static const _measuredAtKey = 'lcb_github_mirror_probe_at';

  static List<MirrorProbeResult>? _cached;
  static DateTime? _measuredAt;

  /// Sorted results of the last probe in this session, or null before probing.
  static List<MirrorProbeResult>? get cached => _cached;

  static DateTime? get measuredAt => _measuredAt;

  static bool get isFresh =>
      _cached != null &&
      _measuredAt != null &&
      DateTime.now().difference(_measuredAt!) < staleAfter;

  /// Best usable prefix from the last probe, or null when none worked.
  static String? get bestPrefix {
    final results = _cached;
    if (results == null) return null;
    for (final result in results) {
      if (result.ok) return result.prefix;
    }
    return null;
  }

  /// Restores the persisted winner from an earlier session if still fresh,
  /// and hands it to [GitHubMirrors.setAutoBest]. Failures are swallowed: a
  /// missing preference must never block startup.
  static Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final best = prefs.getString(_bestKey);
      final at = prefs.getInt(_measuredAtKey);
      if (best == null || at == null) return;
      final age = DateTime.now().millisecondsSinceEpoch - at;
      if (age < 0 || age > staleAfter.inMilliseconds) return;
      if (GitHubMirrors.normalizePrefix(best) == null) return;
      GitHubMirrors.setAutoBest(best);
    } on Object {
      // SharedPreferences unavailable (e.g. plain unit test): no problem.
    }
  }

  /// Measures every built-in mirror (plus the user's custom prefix when one is
  /// selected) concurrently and returns results ordered fastest usable first,
  /// unusable ones last in preset order.
  ///
  /// [prefixes] replaces the target list (used by tests with local servers);
  /// [probe] replaces the real HTTP probe.
  static Future<List<MirrorProbeResult>> measure({
    List<String>? prefixes,
    MirrorProbeFn? probe,
  }) async {
    final targets = <String>[];
    if (prefixes != null) {
      targets.addAll(prefixes);
    } else {
      targets.addAll(GitHubMirrors.presets.map((preset) => preset.prefix));
      if (GitHubMirrors.selection != GitHubMirrors.auto) {
        final custom = GitHubMirrors.normalizePrefix(GitHubMirrors.selection);
        if (custom != null && !targets.contains(custom)) targets.add(custom);
      }
    }
    final run = probe ?? probePrefix;
    final results = await Future.wait(
      targets.map((prefix) async {
        try {
          return await run(prefix);
        } on Object catch (error) {
          return MirrorProbeResult.unavailable(prefix, _shortError(error));
        }
      }),
    );
    final usable = results.where((result) => result.ok).toList()
      ..sort((a, b) {
        final speed = (b.speedBytesPerSecond ?? 0).compareTo(
          a.speedBytesPerSecond ?? 0,
        );
        if (speed != 0) return speed;
        return (a.latencyMs ?? 1 << 30).compareTo(b.latencyMs ?? 1 << 30);
      });
    final unavailable = results.where((result) => !result.ok).toList();
    final sorted = [...usable, ...unavailable];

    _cached = sorted;
    _measuredAt = DateTime.now();
    final best = usable.isEmpty ? null : usable.first.prefix;
    if (best != null) GitHubMirrors.setAutoBest(best);
    await _persist(best, _measuredAt!);
    return sorted;
  }

  static Future<void> _persist(String? best, DateTime measuredAt) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (best == null) {
        await prefs.remove(_bestKey);
        await prefs.remove(_measuredAtKey);
      } else {
        await prefs.setString(_bestKey, best);
        await prefs.setInt(_measuredAtKey, measuredAt.millisecondsSinceEpoch);
      }
    } on Object {
      // Persistence is best-effort; the in-memory winner still works.
    }
  }

  /// Real HTTP probe: GET the sample asset with a Range header, wait for the
  /// response headers for latency, then read at most [sampleBytes] for speed.
  static Future<MirrorProbeResult> probePrefix(String prefix) async {
    final client = NetworkSettings.createHttpClient(connectionTimeout: timeout);
    final stopwatch = Stopwatch()..start();
    try {
      final uri = Uri.parse('$prefix$sampleUrl');
      final request = await client.openUrl('GET', uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'LaiCuiBa/${LcbAppInfo.version}',
      );
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=0-${sampleBytes - 1}',
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        return MirrorProbeResult.unavailable(
          prefix,
          'HTTP ${response.statusCode}',
        );
      }
      final mime = response.headers.contentType?.mimeType;
      if (mime == 'text/html') {
        return MirrorProbeResult.unavailable(prefix, '返回了网页');
      }
      final latency = stopwatch.elapsedMilliseconds;
      final transfer = Stopwatch()..start();
      var received = 0;
      await for (final chunk in response.timeout(timeout)) {
        received += chunk.length;
        if (received >= sampleBytes) break;
      }
      if (received == 0) {
        return MirrorProbeResult.unavailable(prefix, '没有返回数据');
      }
      final elapsedMicros = transfer.elapsedMicroseconds;
      final speed = elapsedMicros <= 0
          ? received.toDouble() * 1e6
          : received * 1e6 / elapsedMicros;
      return MirrorProbeResult(
        prefix: prefix,
        latencyMs: latency,
        speedBytesPerSecond: speed,
      );
    } on TimeoutException {
      return MirrorProbeResult.unavailable(prefix, '超时');
    } on Object catch (error) {
      return MirrorProbeResult.unavailable(prefix, _shortError(error));
    } finally {
      client.close(force: true);
    }
  }

  static String _shortError(Object error) {
    if (error is TimeoutException) return '超时';
    if (error is HandshakeException || error is TlsException) return 'TLS 错误';
    if (error is SocketException) return '无法连接';
    if (error is HttpException) return '连接中断';
    final text = error.toString().replaceAll('\n', ' ').trim();
    return text.length <= 40 ? text : '${text.substring(0, 40)}…';
  }

  /// Human-readable speed used by the settings dialog.
  static String formatSpeed(double bytesPerSecond) {
    final kb = bytesPerSecond / 1024;
    if (kb >= 1024) return '${(kb / 1024).toStringAsFixed(1)} MB/s';
    return '${kb.round()} KB/s';
  }

  /// Clears session caches; tests call this between cases.
  static void resetForTest() {
    _cached = null;
    _measuredAt = null;
  }
}
