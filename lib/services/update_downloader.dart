import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/app_info.dart';
import 'app_update.dart';
import 'github_mirrors.dart';
import 'network_settings.dart';

/// Why a download stopped. Kept as an enum so the UI can map it to a Chinese
/// message without parsing free-form error strings.
enum UpdateDownloadFailure {
  none,
  noCandidate,
  network,
  httpStatus,
  checksum,
  cancelled,
  write,
}

/// Streaming progress for one download attempt. [total] is 0 when the server
/// sends no content length and the release has no recorded size.
class UpdateDownloadProgress {
  const UpdateDownloadProgress(this.received, this.total);

  final int received;
  final int total;

  double get fraction => total > 0
      ? (received / total).clamp(0.0, 1.0).toDouble()
      : 0.0;
}

/// Result of an in-app release download. A file is only returned after the
/// release's published SHA-256 digest has been verified (when one exists).
class UpdateDownloadResult {
  const UpdateDownloadResult._({
    this.file,
    this.failure = UpdateDownloadFailure.none,
    this.message,
  });

  factory UpdateDownloadResult.success(File file) =>
      UpdateDownloadResult._(file: file);

  factory UpdateDownloadResult.failure(
    UpdateDownloadFailure failure,
    String message,
  ) => UpdateDownloadResult._(failure: failure, message: message);

  final File? file;
  final UpdateDownloadFailure failure;
  final String? message;

  bool get ok => file != null;
}

/// Verifies bytes against a release digest. A release without a digest is
/// accepted: old builds predate the API field and must stay updatable.
bool verifySha256Bytes(List<int> bytes, String? digest) {
  final expected = normalizeSha256(digest);
  if (expected == null) return true;
  return sha256.convert(bytes).toString() == expected;
}

bool verifySha256File(File file, String? digest) =>
    verifySha256Bytes(file.readAsBytesSync(), digest);

/// Downloads a release asset through the registered mirrors, verifies it, and
/// leaves the verified file at [targetPath].
///
/// All I/O seams are injectable: [http] for tests, [urlsFor] to replace the
/// mirror list with a local server, and [isCancelled] polled between chunks so
/// a user pressing 取消 stops promptly without leaking a partial file.
class UpdateDownloader {
  UpdateDownloader({
    HttpClient? http,
    List<String> Function(String url)? urlsFor,
    Duration? timeout,
    String Function()? userAgent,
  })  : _http = http ?? NetworkSettings.createHttpClient(),
        _urlsFor = urlsFor ?? GitHubMirrors.downloadUrls,
        _timeout = timeout ?? const Duration(seconds: 30),
        _userAgent =
            userAgent ?? (() => NetworkSettings.userAgent(defaultUserAgent));

  static const defaultUserAgent = 'LaiCuiBa/${LcbAppInfo.version}';

  final HttpClient _http;
  final List<String> Function(String url) _urlsFor;
  final Duration _timeout;
  final String Function() _userAgent;

  Future<UpdateDownloadResult> download(
    ReleaseAsset asset, {
    required String targetPath,
    void Function(UpdateDownloadProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final candidates = _urlsFor(asset.url);
    if (candidates.isEmpty) {
      return UpdateDownloadResult.failure(
        UpdateDownloadFailure.noCandidate,
        '没有可用的下载地址',
      );
    }

    UpdateDownloadResult last = UpdateDownloadResult.failure(
      UpdateDownloadFailure.noCandidate,
      '没有可用的下载地址',
    );
    for (final url in candidates) {
      if (isCancelled?.call() ?? false) {
        return UpdateDownloadResult.failure(
          UpdateDownloadFailure.cancelled,
          '已取消下载',
        );
      }
      last = await _downloadOne(
        url,
        asset,
        targetPath,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      if (last.ok || last.failure == UpdateDownloadFailure.cancelled) {
        return last;
      }
    }
    return last;
  }

  Future<UpdateDownloadResult> _downloadOne(
    String url,
    ReleaseAsset asset,
    String targetPath, {
    void Function(UpdateDownloadProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final file = File(targetPath);
    IOSink? sink;
    HttpClientResponse? response;
    try {
      final uri = Uri.parse(url);
      final request = await _http.getUrl(uri).timeout(_timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent());
      response = await request.close().timeout(_timeout);
      final statusCode = response.statusCode;
      if (statusCode != HttpStatus.ok) {
        // Drain is only connection cleanup: a peer closing early must not
        // turn a clean HTTP-status failure into a write failure.
        try {
          await response.drain<List<int>>();
        } catch (_) {
          // Ignore cleanup errors, keep the original httpStatus result.
        }
        response = null;
        return UpdateDownloadResult.failure(
          UpdateDownloadFailure.httpStatus,
          'HTTP $statusCode',
        );
      }

      final declared = response.contentLength;
      final total = declared > 0
          ? declared
          : (asset.size != null && asset.size! > 0 ? asset.size! : 0);
      var received = 0;
      final activeSink = file.openWrite(mode: FileMode.write);
      sink = activeSink;
      await for (final chunk in response.timeout(_timeout)) {
        if (isCancelled?.call() ?? false) {
          await activeSink.close();
          sink = null;
          _discard(file);
          return UpdateDownloadResult.failure(
            UpdateDownloadFailure.cancelled,
            '已取消下载',
          );
        }
        activeSink.add(chunk);
        received += chunk.length;
        onProgress?.call(UpdateDownloadProgress(received, total));
      }
      await activeSink.close();
      sink = null;
      response = null;

      if (!verifySha256File(file, asset.digest)) {
        _discard(file);
        return UpdateDownloadResult.failure(
          UpdateDownloadFailure.checksum,
          '下载文件校验失败',
        );
      }
      return UpdateDownloadResult.success(file);
    } on TimeoutException {
      return UpdateDownloadResult.failure(
        UpdateDownloadFailure.network,
        '下载超时',
      );
    } on SocketException catch (error) {
      return UpdateDownloadResult.failure(
        UpdateDownloadFailure.network,
        '连不上：${error.osError?.message ?? error.message}',
      );
    } catch (error) {
      return UpdateDownloadResult.failure(
        UpdateDownloadFailure.write,
        '下载失败：$error',
      );
    } finally {
      try {
        await sink?.close();
      } catch (_) {
        // A failed close must not hide the original failure.
      }
      // Drain any unread body so the connection can be reused. Never let a
      // broken peer turn into a second error during cleanup.
      if (response != null) {
        try {
          await response.drain<List<int>>();
        } catch (_) {
          // Ignore cleanup errors.
        }
      }
    }
  }
}

void _discard(File file) {
  try {
    if (file.existsSync()) file.deleteSync();
  } catch (_) {
    // Best effort: a leftover temp file is harmless, it is never installed.
  }
}
