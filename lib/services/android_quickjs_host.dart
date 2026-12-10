import 'dart:convert';

import 'package:jni/jni.dart';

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

  @override
  bool get isRunning => _started;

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
      throw const SourceHostException('QuickJS 宿主没有应答');
    }
    _started = true;
    if (dartPort > 0) {
      await _dispatch('port', {'port': dartPort});
    }
  }

  @override
  Future<String?> ping() async {
    try {
      final reply = await _dispatch(
        'ping',
        {},
        timeout: const Duration(seconds: 8),
      );
      return '${reply['result'] ?? ''}';
    } on Object {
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
  }) async {
    final reply = await _dispatch('call', {
      'key': key,
      'path': path,
      'ext': ext,
      'method': method,
      'args': jsonEncode(args),
    });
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

/// Calls the Java bridge through `dart_lang.jni`. Only safe on Android: the
/// Windows build never constructs an [AndroidQuickJsHost].
Future<String> jniExec(String request) async {
  final bridge = JClass.forName('app/laicuiba/quickjs/QuickJsBridge');
  final jRequest = request.toJString();
  try {
    const signature = '(Ljava/lang/String;)Ljava/lang/String;';
    final result = bridge.staticMethodId('exec', signature).call(
          bridge,
          JString.type,
          [jRequest],
        );
    return result.toDartString(releaseOriginal: true);
  } finally {
    jRequest.release();
    bridge.release();
  }
}
