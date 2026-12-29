import 'dart:convert';

import 'jni_bridge.dart';
import 'source_host.dart';

/// In-process QuickJS host for single-file TVBox `.js` sources on Android.
///
/// The GPLv3 QuickJS/catvod runtime lives in the app process. This class drives
/// it through `QuickJsBridge.exec(String)` via JNI, speaking the exact same
/// line-JSON protocol as the desktop pipe hosts. Everything above it —
/// [SourceHost] callers, site expansion, the local proxy — is unchanged.
///
/// [exec] is injected so the protocol can be exercised in desktop tests;
/// production passes [jniExec].
class AndroidQuickJsHost extends SourceHost {
  AndroidQuickJsHost({Future<String> Function(String request)? exec})
      : _exec = exec ?? jniExec,
        super(executable: '', script: '', label: 'js-QuickJS');

  final Future<String> Function(String request) _exec;
  int _id = 0;
  bool _started = false;

  /// Real reason [ping] failed, surfaced in [start] instead of a bare message.
  String? _lastError;

  @override
  bool get isRunning => _started;

  /// The in-process QuickJS runtime is not re-entrant, so calls serialize on
  /// its side; send category fetches one at a time for the same reason as the
  /// Node `.js` host.
  @override
  bool get serializesCalls => true;

  /// Wait past QuickJsBridge's 30s per-call budget so its own timeout reply
  /// reaches Dart before the call is abandoned.
  static const Duration _callTimeout = Duration(seconds: 32);

  @override
  Duration get categoryCallTimeout => const Duration(seconds: 34);

  Future<Map<String, dynamic>> _dispatch(
    String op,
    Map<String, dynamic> body, {
    Duration? timeout,
  }) async {
    final int id = ++_id;
    final request = jsonEncode({'id': id, 'op': op, ...body});
    final replyJson = await _exec(request).timeout(timeout ?? callTimeout);
    Map<String, dynamic> reply;
    try {
      final decoded = jsonDecode(replyJson);
      if (decoded is! Map) throw const FormatException('not an object');
      reply = Map<String, dynamic>.from(decoded);
    } on FormatException {
      throw SourceHostException('$label 返回了非法应答：$replyJson');
    }
    if (reply['ok'] != true) {
      throw SourceHostException('${reply['error'] ?? '调用失败'}');
    }
    return reply;
  }

  @override
  Future<void> start({int dartPort = 0}) async {
    if (_started) return;
    final version = await ping();
    if (version == null || version.isEmpty) {
      throw SourceHostException(
        'QuickJS 宿主没有应答${_lastError == null ? '' : '：$_lastError'}',
      );
    }
    _started = true;
    if (dartPort > 0) {
      await _dispatch('port', {'port': dartPort});
    }
  }

  @override
  Future<String?> ping() async {
    _lastError = null;
    try {
      final reply = await _dispatch(
        'ping',
        {},
        timeout: const Duration(seconds: 8),
      );
      return '${reply['result'] ?? ''}';
    } on Object catch (e) {
      _lastError = '$e';
      return null;
    }
  }

  @override
  Future<String> call({
    required String key,
    required String path,
    required String method,
    String ext = '',
    List<Object?> args = const [],
    Duration? timeout,
  }) async {
    final reply = await _dispatch('call', {
      'key': key,
      'path': path,
      'ext': ext,
      'method': method,
      'args': jsonEncode(args),
    }, timeout: timeout ?? _callTimeout);
    final result = reply['result'];
    return result is String ? result : (result == null ? '' : '$result');
  }

  @override
  Future<List<SourceSubSite>> sites({required String path}) async {
    final reply = await _dispatch(
      'sites',
      {'path': path},
      timeout: const Duration(seconds: 20),
    );
    final result = reply['result'];
    if (result is! List) return const [];
    return [
      for (final raw in result)
        if (raw is Map && '${raw['key'] ?? ''}'.trim().isNotEmpty)
          SourceSubSite(
            key: '${raw['key']}'.trim(),
            name: '${raw['name'] ?? raw['key']}'.trim(),
            ext: raw['ext'],
          ),
    ];
  }

  @override
  Future<SourceProxyResponse> proxy(
    Map<String, dynamic> params, {
    Duration? timeout,
  }) async {
    final reply = await _dispatch(
      'proxy',
      {'params': jsonEncode(params)},
      timeout: timeout,
    );
    final result = reply['result'];
    if (result is! Map) {
      throw const SourceHostException('代理返回了非对象结果');
    }
    return SourceProxyResponse(
      status: (result['status'] as num?)?.toInt() ?? 502,
      mime: '${result['mime'] ?? 'text/plain'}',
      body: base64Decode('${result['body'] ?? ''}'),
      headers: SourceHost.headersOf(result['headers']),
    );
  }

  @override
  Future<void> release(String key) async {
    if (!_started) return;
    try {
      await _dispatch(
        'release',
        {'key': key},
        timeout: const Duration(seconds: 8),
      );
    } on Object {
      // Same as every other host: a failed unload is not worth surfacing.
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    try {
      await _dispatch('stop', {}, timeout: const Duration(seconds: 8));
    } on Object {
      // Shutdown is best-effort; the process is going away anyway.
    }
  }
}

/// Calls the Java bridge on a background isolate so the synchronous JNI call
/// never blocks the UI. Only safe on Android: Windows never builds this host.
Future<String> jniExec(String request) =>
    callJniBridge('app/laicuiba/quickjs/QuickJsBridge', request);
