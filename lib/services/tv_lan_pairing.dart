import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/app_info.dart';
import 'backup.dart' show LcbBackup;

/// 1.1.9「TV友好功能」的局域网配对模式。
///
/// 原版页脚写明「两台设备需在同一局域网」，因此不依赖云端网关：电视端在
/// 本机起一个仅局域网可达的 HTTP 服务并显示二维码，手机/电脑扫码后打开页面
/// 即可发送配置或打字。每次开启会话都会换一个随机 token，POST 必须带 token。
enum TvLanMode { receive, input }

class TvLanException implements Exception {
  const TvLanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 局域网 IPv4 地址（排除回环），用于在二维码里给出手机能直接访问的地址。
Future<List<String>> lanIpv4Addresses() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final out = <String>[];
    for (final interface in interfaces) {
      for (final addr in interface.addresses) {
        if (!addr.isLoopback && !out.contains(addr.address)) {
          out.add(addr.address);
        }
      }
    }
    return out;
  } on Object {
    return const [];
  }
}

/// TV 端局域网配对服务：显示二维码、接收配置与扫码输入的文字。
class TvLanPairingServer {
  TvLanPairingServer({
    this.deviceName = 'LaiCuiBa',
    this.onConfig,
    this.onInput,
  });

  final String deviceName;
  void Function(Set<String> categories, Map<String, dynamic> bundle)? onConfig;
  void Function(String text)? onInput;

  HttpServer? _server;
  String _token = '';
  TvLanMode _mode = TvLanMode.receive;
  Uri? _uri;
  List<String> _addresses = const [];

  bool get isRunning => _server != null;
  String get token => _token;
  TvLanMode get mode => _mode;
  Uri? get uri => _uri;
  List<String> get addresses => List.unmodifiable(_addresses);

  /// 绑定局域网端口。测试可传 [bindAddress: InternetAddress.loopbackIPv4] 跑在
  /// 回环地址上；真机默认 anyIPv4，让同一局域网的手机能扫码访问。
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
  }) async {
    await stop();
    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    _token = base64Url.encode(bytes).replaceAll('=', '');
    _mode = mode;
    final bind = bindAddress ?? InternetAddress.anyIPv4;
    final server = await HttpServer.bind(bind, port);
    _server = server;
    _addresses = await lanIpv4Addresses();
    final host = bind.isLoopback
        ? '127.0.0.1'
        : (_addresses.isEmpty ? '127.0.0.1' : _addresses.first);
    _uri = Uri.parse(
      'http://$host:${server.port}/?t=$_token&m=${mode.name}',
    );
    server.listen(_handle);
    return _uri!;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _uri = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      final token = request.uri.queryParameters['t'] ??
          request.headers.value('x-lcb-token') ??
          '';
      if (path == '/' && request.method == 'GET') {
        final modeText = request.uri.queryParameters['m'];
        final effectiveMode = modeText == 'input'
            ? TvLanMode.input
            : modeText == 'receive'
                ? TvLanMode.receive
                : _mode;
        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
        response.write(_portalHtml(effectiveMode, token));
        await response.close();
        return;
      }
      if (path == '/api/info' && request.method == 'GET') {
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _writeJson(response, {
          'app': LcbAppInfo.name,
          'device': deviceName,
          'mode': _mode.name,
          'categories': [
            for (final key in LcbBackup.categoryKeys) key,
          ],
        });
        return;
      }
      if (path == '/api/config' && request.method == 'POST') {
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final body = await _readJson(request);
        final raw = body['categories'];
        final picked = <String>{
          if (raw is List)
            for (final item in raw)
              if (item is String && LcbBackup.categoryKeys.contains(item)) item,
        };
        if (picked.isEmpty) {
          _writeJson(response, {'ok': false, 'error': '请至少选择一项内容'},
              status: HttpStatus.badRequest);
          return;
        }
        final rawBundle = body['bundle'];
        if (rawBundle is! Map) {
          _writeJson(
            response,
            {'ok': false, 'error': '没有收到配置内容'},
            status: HttpStatus.badRequest,
          );
          return;
        }
        onConfig?.call(
          picked,
          Map<String, dynamic>.from(rawBundle),
        );
        _writeJson(response, {'ok': true, 'categories': picked.toList()});
        return;
      }
      if (path == '/api/input' && request.method == 'POST') {
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final body = await _readJson(request);
        final text = body['text'];
        if (text is! String || text.trim().isEmpty) {
          _writeJson(response, {'ok': false, 'error': '没有收到文字'},
              status: HttpStatus.badRequest);
          return;
        }
        if (text.length > 4096) {
          _writeJson(response, {'ok': false, 'error': '文字过长'},
              status: HttpStatus.requestEntityTooLarge);
          return;
        }
        onInput?.call(text);
        _writeJson(response, {'ok': true});
        return;
      }
      response.statusCode = HttpStatus.notFound;
      await response.close();
    } on Object {
      // 连接已断开时 close 可能失败，忽略即可，不能让单个请求带崩服务。
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } on Object {
        // ignore
      }
    }
  }

  bool _validToken(String token) =>
      _token.isNotEmpty && token.length == _token.length && token == _token;

  Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    final bytes = await request.fold<List<int>>(
      <int>[],
      (prev, chunk) => prev..addAll(chunk),
    );
    if (bytes.length > 1024 * 1024) {
      throw const TvLanException('请求内容过大');
    }
    if (bytes.isEmpty) return const {};
    final decoded = jsonDecode(utf8.decode(bytes));
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
  }

  static void _writeJson(
    HttpResponse response,
    Object body, {
    int status = HttpStatus.ok,
  }) {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    unawaited(response.close());
  }

  static const _categoryLabels = <String, String>{
    'sources': '资源',
    'danmaku': '弹幕',
    'trakt': '追更',
    'favorites': '收藏',
    'history': '观看历史',
    'pages': '组件与页面',
    'settings': '外观与播放设置',
  };

  String _portalHtml(TvLanMode mode, String token) {
    final safeDevice = const HtmlEscape().convert(deviceName);
    final safeToken = const HtmlEscape().convert(token);
    final body = mode == TvLanMode.input
        ? '''
      <h1>扫码输入</h1>
      <p>在手机上打字，点「发送文字」直接送到 $safeDevice。</p>
      <textarea id="text" rows="5" placeholder="在这里输入要发送到电视的文字"></textarea>
      <button id="send">发送文字</button>'''
        : '''
      <h1>发送到 $safeDevice</h1>
      <p>选择要同步的内容，两台设备需在同一局域网。</p>
      <div class="items">${[
          for (final key in LcbBackup.categoryKeys)
            '<label><input type="checkbox" name="cat" value="$key" checked> '
                '${_categoryLabels[key] ?? key}</label>',
        ].join('')}</div>
      <button id="send">发送到电视</button>''';
    final script = mode == TvLanMode.input
        ? '''
      document.getElementById('send').onclick = async () => {
        const text = document.getElementById('text').value;
        const r = await fetch('/api/input?t=' + encodeURIComponent('$safeToken'),
          {method:'POST', headers:{'Content-Type':'application/json'},
           body: JSON.stringify({text})});
        const j = await r.json();
        show(j.ok ? '已发送到电视' : (j.error || '发送失败'), j.ok);
      };'''
        : '''
      document.getElementById('send').onclick = async () => {
        const categories = [...document.querySelectorAll('input[name=cat]:checked')]
          .map(e => e.value);
        const r = await fetch('/api/config?t=' + encodeURIComponent('$safeToken'),
          {method:'POST', headers:{'Content-Type':'application/json'},
           body: JSON.stringify({categories})});
        const j = await r.json();
        show(j.ok ? '已发送 ' + categories.length + ' 项内容' : (j.error || '发送失败'), j.ok);
      };''';
    return '''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$safeDevice · TV友好功能</title>
<style>
body{font-family:system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;
background:#f5f5f7;color:#1c1c1e;margin:0;padding:24px;max-width:520px;margin:auto}
h1{font-size:22px;margin:0 0 8px}p{color:#6e6e73;font-size:14px;line-height:1.5}
.card{background:#fff;border-radius:16px;padding:20px;box-shadow:0 2px 12px #0000000d}
.items{display:grid;gap:10px;margin:18px 0}
label{display:flex;align-items:center;gap:10px;font-size:15px}
input[type=checkbox]{width:18px;height:18px;accent-color:#5b4bdb}
textarea{width:100%;box-sizing:border-box;padding:12px;border:1px solid #d1d1d6;
border-radius:10px;font-size:15px;margin:16px 0;resize:vertical}
button{width:100%;padding:13px;border:0;border-radius:10px;background:#5b4bdb;
color:#fff;font-size:16px;font-weight:600;cursor:pointer}
#msg{margin-top:14px;font-size:14px;min-height:20px;color:#1a8a4a}
#msg.bad{color:#d32f2f}
</style></head><body><div class="card">$body<div id="msg"></div></div>
<script>
function show(text, ok){const e=document.getElementById('msg');
e.textContent=text;e.className=ok?'':'bad';}
$script
</script></body></html>''';
  }
}

/// 手机/电脑端向电视发起配对请求。
abstract class TvLanClient {
  /// 解析二维码里的配对地址；非法地址返回 null。
  static Uri? parsePairingUri(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    if (uri.queryParameters['t'] == null ||
        uri.queryParameters['t']!.isEmpty) {
      return null;
    }
    return uri;
  }

  static Future<void> sendConfig(
    Uri pairingUri,
    Map<String, dynamic> bundle,
    Set<String> categories, {
    HttpClient? http,
  }) async {
    final uri = _apiUri(pairingUri, '/api/config');
    if (categories.isEmpty) {
      throw const TvLanException('请至少选择一项内容');
    }
    await _post(
      uri,
      {'categories': categories.toList(), 'bundle': bundle},
      http: http,
    );
  }

  static Future<void> sendInput(
    Uri pairingUri,
    String text, {
    HttpClient? http,
  }) async {
    final uri = _apiUri(pairingUri, '/api/input');
    if (text.trim().isEmpty) {
      throw const TvLanException('请输入要发送的文字');
    }
    await _post(uri, {'text': text}, http: http);
  }

  static Uri _apiUri(Uri pairingUri, String path) => Uri(
        scheme: pairingUri.scheme,
        host: pairingUri.host,
        port: pairingUri.port,
        path: path,
        queryParameters: {'t': pairingUri.queryParameters['t']},
      );

  static Future<void> _post(
    Uri uri,
    Map<String, dynamic> body, {
    HttpClient? http,
  }) async {
    final client = http ?? HttpClient();
    final ownsClient = http == null;
    try {
      final request = await client.postUrl(uri).timeout(
            const Duration(seconds: 8),
          );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(
            const Duration(seconds: 8),
          );
      final payload = await utf8.decodeStream(response);
      if (response.statusCode != HttpStatus.ok) {
        final error = _errorOf(payload);
        throw TvLanException(error ?? '发送失败（${response.statusCode}）');
      }
      final decoded = jsonDecode(payload);
      if (decoded is Map && decoded['ok'] == false) {
        throw TvLanException(_errorOf(payload) ?? '发送失败');
      }
    } on SocketException {
      throw const TvLanException('连不上电视，请确认两台设备在同一局域网');
    } on TimeoutException {
      throw const TvLanException('连接超时，请检查电视端是否还在等待发送');
    } on FormatException {
      throw const TvLanException('电视端返回了无法识别的内容');
    } finally {
      if (ownsClient) client.close(force: true);
    }
  }

  static String? _errorOf(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } on Object {
      // ignore malformed error payload
    }
    return null;
  }
}
