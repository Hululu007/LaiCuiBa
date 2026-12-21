import 'dart:convert';

import 'jni_bridge.dart';
import 'source_host.dart';

/// In-process host for jar-backed TVBox spiders on Android (`api: "csp_*"`).
///
/// The GPLv3 catvod runtime and the example jar live in the app process; this
/// class drives `JarBridge.exec(String)` through JNI using the same
/// `{id, ok, result|error}` envelope as every other host. Desktop never
/// constructs it -- there is no DexClassLoader outside Android.
///
/// Unlike the script hosts, a jar site needs two coordinates per key: the jar
/// address (shared by the config) and the `csp_*` class name (per site). They
/// arrive through [bind] at source creation and are added to every `call`.
class AndroidJarHost extends SourceHost {
  AndroidJarHost({Future<String> Function(String request)? exec})
      : _exec = exec ?? jniJarExec,
        super(executable: '', script: '', label: 'jar-Spider');

  final Future<String> Function(String request) _exec;
  final Map<String, ({String jar, String api})> _bindings = {};
  int _id = 0;
  bool _started = false;

  /// The real reason [ping] failed. Without this, every JNI/classloading/
  /// timeout failure collapses into the same "宿主没有应答" and hides whether
  /// the class was stripped from the release APK or the call simply timed out.
  String? _lastError;

  @override
  bool get isRunning => _started;

  /// Wait past JarBridge's own 30s `CallTimeout` for its reply: the bridge
  /// answers an expired call with a timeout error, so Dart can tell it apart
  /// from a hang instead of abandoning the task on the shared worker pool.
  static const Duration _callTimeout = Duration(seconds: 32);

  @override
  Duration get categoryCallTimeout => const Duration(seconds: 34);

  @override
  bool get serializesCalls => false;

  @override
  void bind(String key, {String jar = '', String api = ''}) {
    _bindings[key] = (jar: jar, api: api);
  }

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
        'jar 宿主没有应答${_lastError == null ? '' : '：$_lastError'}',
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
    final binding = _bindings[key];
    final reply = await _dispatch('call', {
      'key': key,
      'jar': binding?.jar ?? path,
      'api': binding?.api ?? '',
      'ext': ext,
      'method': method,
      'args': jsonEncode(args),
    }, timeout: timeout ?? _callTimeout);
    final result = reply['result'];
    return result is String ? result : (result == null ? '' : '$result');
  }

  @override
  Future<SourceProxyResponse> proxy(
    Map<String, dynamic> params, {
    Duration? timeout,
  }) async {
    // Proxy params carry no key; the bridge reuses the most recently loaded
    // jar's proxy method, exactly as FongMi's JarLoader does.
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
    _bindings.remove(key);
    if (!_started) return;
    try {
      await _dispatch(
        'release',
        {'key': key},
        timeout: const Duration(seconds: 8),
      );
    } on Object {
      // A failed unload is not worth surfacing, as with every other host.
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _bindings.clear();
    try {
      await _dispatch('stop', {}, timeout: const Duration(seconds: 8));
    } on Object {
      // Shutdown is best-effort; the process is going away anyway.
    }
  }
}

/// Calls the Java bridge on a background isolate so the synchronous JNI call
/// never blocks the UI. Only safe on Android: Windows never builds this host.
Future<String> jniJarExec(String request) =>
    callJniBridge('app/laicuiba/jar/JarBridge', request);
