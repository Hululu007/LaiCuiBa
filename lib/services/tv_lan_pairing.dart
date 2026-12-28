import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import '../core/app_info.dart';
import 'backup.dart' show LcbBackup;
import 'tv_input_portal.dart' show tvInputPortalHtml;
import 'tv_web_portal.dart' show tvWebPortalHtml;

/// 1.1.9「TV友好功能」的局域网配对模式。
///
/// 原版页脚写明「两台设备需在同一局域网」，因此不依赖云端网关：电视端在
/// 本机起一个仅局域网可达的 HTTP 服务并显示二维码，手机/电脑扫码后打开页面
/// 即可发送配置、打字、镜像操作或浏览收藏并播放。每次开启会话默认换一个
/// 随机 token，POST 必须带 token；常驻服务（扫码输入等）由宿主持久化口令，
/// 只有「重置二维码」才轮换。
///
/// 扫码输入（本机接收输入）与扫码控制（被控）在原版里是同一个服务：固定
/// 端口、同一口令、同一二维码，任一入口被手机连接后另一入口也显示已连接。
enum TvLanMode {
  receive,
  input,
  control,
  web;

  /// 扫码输入（本机接收输入）与扫码控制（被控）共用的本机服务。
  bool get isInputHost => this == TvLanMode.input || this == TvLanMode.control;

  /// 是否可与 [other] 复用同一个常驻服务：同模式或同属扫码输入/被控共享组。
  bool sharesHostWith(TvLanMode other) =>
      this == other || (isInputHost && other.isInputHost);
}

class TvLanException implements Exception {
  const TvLanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 对方以 401 拒绝本机口令（重置了二维码、或用了已失效的已记住设备）。
const String pairExpiredMessage = '配对已失效，请在对方设备上重新扫码';

/// 手机端发来的画面镜像操作：点击、滑动、方向键或文字输入。
///
/// 坐标使用 [0, 1] 归一化比例，由手机页面按画面显示尺寸换算，电视端再乘回
/// 真实逻辑屏幕尺寸，因此手机缩放/横竖屏都不影响落点。
enum TvLanActionType { tap, swipe, key, text }

class TvLanAction {
  const TvLanAction({
    required this.type,
    this.x,
    this.y,
    this.dx,
    this.dy,
    this.key,
    this.text,
  });

  final TvLanActionType type;
  final double? x;
  final double? y;
  final double? dx;
  final double? dy;
  final String? key;
  final String? text;

  static TvLanAction? fromJson(Map<String, dynamic> json) {
    final raw = json['type'];
    final type = switch (raw) {
      'tap' => TvLanActionType.tap,
      'swipe' => TvLanActionType.swipe,
      'key' => TvLanActionType.key,
      'text' => TvLanActionType.text,
      _ => null,
    };
    if (type == null) return null;
    double? numOf(Object? value) => value is num ? value.toDouble() : null;
    final x = numOf(json['x']);
    final y = numOf(json['y']);
    if (type == TvLanActionType.tap || type == TvLanActionType.swipe) {
      if (x == null || y == null) return null;
      if (x < 0 || x > 1 || y < 0 || y > 1) return null;
    }
    return TvLanAction(
      type: type,
      x: x,
      y: y,
      dx: numOf(json['dx']),
      dy: numOf(json['dy']),
      key: json['key'] is String ? json['key'] as String : null,
      text: json['text'] is String ? json['text'] as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'type': switch (type) {
          TvLanActionType.tap => 'tap',
          TvLanActionType.swipe => 'swipe',
          TvLanActionType.key => 'key',
          TvLanActionType.text => 'text',
        },
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        if (dx != null) 'dx': dx,
        if (dy != null) 'dy': dy,
        if (key != null) 'key': key,
        if (text != null) 'text': text,
      };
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

/// 网页端通过本机转发的媒体目标：上游地址与请求时必须补齐的请求头
/// （TVBox 源常要求 Referer/User-Agent，网盘/Emby 直接带在 URL 里）。
class TvWebMedia {
  const TvWebMedia({required this.url, this.headers = const {}});

  final String url;
  final Map<String, String> headers;
}

/// 扫码输入网页页读取的电视端输入框状态：页面轮询 `/state` 用它刷新
/// 连接提示、占位文字、是否密文以及电视上已有的文字。
class TvLanInputState {
  const TvLanInputState({
    this.active = false,
    this.text = '',
    this.placeholder = '',
    this.obscure = false,
  });

  /// 电视端当前是否聚焦在可写的文字输入框上。
  final bool active;

  /// 聚焦输入框里已有的文字。
  final String text;

  /// 聚焦输入框的提示文字；为空时页面用默认的「在这里输入」。
  final String placeholder;

  /// 聚焦输入框是否为密码/密文输入。
  final bool obscure;

  bool sameAs(TvLanInputState other) =>
      active == other.active &&
      text == other.text &&
      placeholder == other.placeholder &&
      obscure == other.obscure;
}

/// TV 端局域网配对服务：显示二维码、接收配置与扫码输入的文字，
/// 并提供画面镜像控制与网页端收藏浏览/播放。
class TvLanPairingServer {
  TvLanPairingServer({
    this.deviceName = 'LaiCuiBa',
    this.onConfig,
    this.onInput,
    this.onAction,
    this.onFavorites,
    this.webDetailProvider,
    this.webPlayProvider,
    this.webProgressHandler,
    this.onAccessCodeChanged,
    this.frameProvider,
    this.screenSizeProvider,
    this.inputFocusProvider,
    this.inputStateProvider,
    this.webTextHandler,
  });

  /// 设备显示名：默认应用名，真机启动服务时由宿主换成系统型号（如 Redmi …）。
  String deviceName;
  void Function(Set<String> categories, Map<String, dynamic> bundle)? onConfig;
  void Function(String text)? onInput;
  void Function(TvLanAction action)? onAction;
  Map<String, dynamic> Function()? onFavorites;

  /// 网页端 /api/detail：按收藏 key 取详情（标题、简介、线路与选集）。
  Future<Map<String, dynamic>?> Function(String key)? webDetailProvider;

  /// 网页端 /api/play：解析某个 key 的线路与集数的上游媒体地址。
  Future<TvWebMedia?> Function(String key, int line, int index)?
      webPlayProvider;

  /// 网页端 /api/progress：回写浏览器播放进度（毫秒）。
  void Function(
    String key,
    int line,
    int index,
    int positionMs,
    int durationMs,
  )? webProgressHandler;

  /// 访问码因连续输错自动轮换时通知宿主刷新设置页显示。
  void Function()? onAccessCodeChanged;

  Future<Uint8List?> Function()? frameProvider;
  Size? Function()? screenSizeProvider;

  /// 扫码输入模式：本机当前是否聚焦着文本输入框，手机端据此决定能否发送。
  bool Function()? inputFocusProvider;

  /// 扫码输入网页页：读取电视端聚焦输入框的完整状态；未提供时退回
  /// [inputFocusProvider] 的焦点布尔值。
  TvLanInputState Function()? inputStateProvider;

  /// 扫码输入网页页：把字打到电视当前聚焦的输入框（覆盖整段文字，可为空串）；
  /// 返回 false 表示当前没有可写的输入框。
  bool Function(String text)? webTextHandler;

  /// 扫码输入模式下的手机连接变化（刚连上 / 全部超时离开）。
  void Function()? onInputClientsChanged;

  /// 最近一帧缓存，避免手机高频率轮询时重复抓帧。
  Uint8List? _lastFrame;
  int _lastFrameAt = 0;
  Future<Uint8List?>? _capturingFrame;

  HttpServer? _server;
  String _token = '';
  TvLanMode _mode = TvLanMode.receive;
  Uri? _uri;
  List<String> _addresses = const [];

  /// 网页端访问码（6 位数字）；每次开启网页端服务都会换新。
  String _accessCode = '';
  int _webLoginFailures = 0;
  final Set<String> _webSessions = <String>{};
  final Map<String, _WebMediaEntry> _webMedia = <String, _WebMediaEntry>{};
  static const int _webMaxLoginFailures = 5;
  static final Random _secureRandom = Random.secure();

  /// 扫码输入/被控共享服务下最近还在访问本服务的手机（IP → 最近一次请求
  /// 时间）。手机打开输入窗后会定时拉 `/api/info` 刷新状态，停止访问超过
  /// 窗口即视为离线；两个入口共用同一份连接状态（任一入口显示已连接）。
  final Map<String, int> _inputClients = <String, int>{};
  Timer? _inputClientTimer;
  static const int _inputClientWindowMs = 8000;

  /// 扫码输入网页页 `/state` 序号：仅状态变化时递增，长轮询据此唤醒页面。
  int _inputSeq = 0;
  TvLanInputState? _inputSnapshot;
  String _inputSessionId = '';
  static const int _inputStatePollMs = 120;
  static const Duration _inputStateWait = Duration(seconds: 20);
  static const Set<String> _webInputKeys = <String>{
    'up',
    'down',
    'left',
    'right',
    'ok',
    'back',
    'home',
    'menu',
    'rewind',
    'forward',
    'play_pause',
  };

  bool get isRunning => _server != null;
  String get token => _token;
  TvLanMode get mode => _mode;
  Uri? get uri => _uri;
  List<String> get addresses => List.unmodifiable(_addresses);

  /// 网页端访问码（6 位数字）；非网页端模式为空字符串。
  String get accessCode => _accessCode;

  /// 扫码输入/被控共享服务下是否有手机连着（卡片底部显示「已有手机连接」）。
  bool get hasInputClient {
    _pruneInputClients();
    return _inputClients.isNotEmpty;
  }

  void _pruneInputClients() {
    if (_inputClients.isEmpty) return;
    final cutoff = DateTime.now().millisecondsSinceEpoch - _inputClientWindowMs;
    _inputClients.removeWhere((_, at) => at < cutoff);
  }

  void _touchInputClient(HttpRequest request) {
    if (!_mode.isInputHost) return;
    final wasEmpty = !hasInputClient;
    final address = request.connectionInfo?.remoteAddress.address ?? 'client';
    _inputClients[address] = DateTime.now().millisecondsSinceEpoch;
    _inputClientTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) {
        final had = _inputClients.isNotEmpty;
        _pruneInputClients();
        if (had && _inputClients.isEmpty) {
          _inputClientTimer?.cancel();
          _inputClientTimer = null;
          onInputClientsChanged?.call();
        }
      },
    );
    if (wasEmpty) onInputClientsChanged?.call();
  }

  TvLanInputState _readInputState() {
    final provided = inputStateProvider?.call();
    if (provided != null) return provided;
    return TvLanInputState(active: inputFocusProvider?.call() ?? false);
  }

  /// 按最新状态登记序号：内容有变化就递增 seq，长轮询据此唤醒页面。
  void _recordInputState([TvLanInputState? state]) {
    final current = state ?? _readInputState();
    final previous = _inputSnapshot;
    if (previous == null || !previous.sameAs(current)) {
      _inputSnapshot = current;
      _inputSeq++;
    }
  }

  Future<void> _writeInputState(
    HttpResponse response, {
    required bool wait,
    required int? since,
  }) async {
    _recordInputState();
    if (wait && since != null && since == _inputSeq && isRunning) {
      final deadline = DateTime.now().add(_inputStateWait);
      while (isRunning &&
          since == _inputSeq &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(
          const Duration(milliseconds: _inputStatePollMs),
        );
        if (!isRunning) break;
        _recordInputState();
      }
    }
    final current = _inputSnapshot ?? _readInputState();
    _writeJson(response, {
      'app': LcbAppInfo.name,
      'id': _inputSessionId,
      'name': deviceName,
      'seq': _inputSeq,
      'active': current.active,
      'text': current.text,
      'placeholder': current.placeholder,
      'obscure': current.obscure,
    });
  }

  /// 绑定局域网端口。测试可传 [bindAddress: InternetAddress.loopbackIPv4] 跑在
  /// 回环地址上；真机默认 anyIPv4，让同一局域网的手机能扫码访问。
  ///
  /// [token] 非空时沿用该口令（扫码输入/被控共享服务重启后仍保持已配对
  /// 手机/已记住设备能连上），为空则生成新的随机口令。
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async {
    await stop();
    final provided = token?.trim() ?? '';
    if (provided.isNotEmpty) {
      _token = provided;
    } else {
      final random = Random.secure();
      final bytes = Uint8List.fromList(
        List<int>.generate(16, (_) => random.nextInt(256)),
      );
      _token = base64Url.encode(bytes).replaceAll('=', '');
    }
    _mode = mode;
    _webLoginFailures = 0;
    _webSessions.clear();
    _webMedia.clear();
    _accessCode = mode == TvLanMode.web ? _generateAccessCode() : '';
    _inputSeq = 0;
    _inputSnapshot = null;
    _inputSessionId = mode.isInputHost
        ? _newWebSessionId().substring(0, 8)
        : '';
    final bind = bindAddress ?? InternetAddress.anyIPv4;
    final server = await HttpServer.bind(bind, port);
    _server = server;
    _addresses = await lanIpv4Addresses();
    final host = bind.isLoopback
        ? '127.0.0.1'
        : (_addresses.isEmpty ? '127.0.0.1' : _addresses.first);
    // 与原版接收配置码对齐：内部 http 地址固定走模式路径 + token 参数；
    // 二维码/粘贴链接由 [TvLanClient.pairingLink] 还原（扫码输入/被控为
    // `/?t=...&lcb=1`，其余模式加 laicuiba-sync: 前缀）。
    _uri = Uri.parse(
      'http://$host:${server.port}${TvLanClient.modePath(mode)}?token=$_token',
    );
    server.listen(_handle);
    return _uri!;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _uri = null;
    _inputClientTimer?.cancel();
    _inputClientTimer = null;
    _inputClients.clear();
    _accessCode = '';
    _webLoginFailures = 0;
    _webSessions.clear();
    _webMedia.clear();
    _inputSeq = 0;
    _inputSnapshot = null;
    _inputSessionId = '';
    if (server != null) {
      await server.close(force: true);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      final token = request.uri.queryParameters['token'] ??
          request.uri.queryParameters['t'] ??
          request.headers.value('x-lcb-token') ??
          '';
      if (request.method == 'GET') {
        final byPath = _portalModeOf(path);
        if (path == '/' || byPath != null) {
          TvLanMode effectiveMode;
          if (byPath != null) {
            effectiveMode = byPath;
          } else {
            // 扫码输入与扫码控制（被控）的二维码同为 `/?t=<token>&lcb=1`，
            // 链接本身不带模式；浏览器打开时按 `m` 参数或当前服务模式展示。
            final modeText = request.uri.queryParameters['m'];
            effectiveMode = TvLanMode.values.firstWhere(
              (m) => m.name == modeText,
              orElse: () => _mode,
            );
          }
          response.statusCode = HttpStatus.ok;
          response.headers.contentType =
              ContentType('text', 'html', charset: 'utf-8');
          response.write(_portalHtml(effectiveMode, token));
          await response.close();
          return;
        }
      }
      if (path.startsWith('/api/media/') &&
          (request.method == 'GET' || request.method == 'HEAD')) {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        await _proxyWebMedia(request, path.substring('/api/media/'.length));
        return;
      }
      if (path == '/api/login' && request.method == 'POST') {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        final body = await _readJson(request);
        final raw = body['code'];
        final entered = raw is String ? raw.replaceAll(RegExp(r'\D'), '') : '';
        if (entered.isNotEmpty && entered == _accessCode) {
          _webLoginFailures = 0;
          final sid = _newWebSessionId();
          _webSessions.add(sid);
          response.headers.set(
            HttpHeaders.setCookieHeader,
            'lcb_web=$sid; Path=/; HttpOnly; SameSite=Lax',
          );
          _writeJson(response, {'ok': true});
          return;
        }
        _webLoginFailures++;
        if (_webLoginFailures >= _webMaxLoginFailures) {
          _rotateAccessCode();
        }
        _writeJson(
          response,
          {'ok': false, 'error': '访问码不正确'},
          status: HttpStatus.unauthorized,
        );
        return;
      }
      if (path == '/api/info' && request.method == 'GET') {
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final info = <String, dynamic>{
          'app': LcbAppInfo.name,
          'device': deviceName,
          'mode': _mode.name,
          'categories': [
            for (final key in LcbBackup.categoryKeys) key,
          ],
        };
        if (_mode.isInputHost) {
          // 共享服务：扫码输入需要 inputFocused，扫码控制需要 screen，两者都返回。
          info['inputFocused'] = inputFocusProvider?.call() ?? false;
          final size = screenSizeProvider?.call();
          info['screen'] = size == null
              ? null
              : {'width': size.width, 'height': size.height};
        }
        _writeJson(response, info);
        return;
      }
      if (path == '/state' && request.method == 'GET') {
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final wait = request.uri.queryParameters['wait'] == '1';
        final since = int.tryParse(request.uri.queryParameters['seq'] ?? '');
        await _writeInputState(response, wait: wait, since: since);
        return;
      }
      if (path == '/input' && request.method == 'POST') {
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final body = await _readJson(request);
        final rawText = body['text'];
        final text = rawText is String ? rawText : '';
        final submit = body['submit'] == true;
        final current = _readInputState();
        var ok = false;
        if (current.active) {
          final handler = webTextHandler;
          if (handler != null) {
            ok = handler(text);
          } else {
            if (text.isNotEmpty) onInput?.call(text);
            ok = true;
          }
          if (ok && submit) {
            onAction?.call(
              const TvLanAction(type: TvLanActionType.key, key: 'ok'),
            );
          }
        }
        _recordInputState();
        _writeJson(
          response,
          ok
              ? {'ok': true}
              : {'ok': false, 'active': false},
        );
        return;
      }
      if (path == '/key' && request.method == 'POST') {
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final body = await _readJson(request);
        final rawKey = body['key'];
        final rawName = rawKey is String ? rawKey : '';
        // 原版页面把播放/暂停叫 play，本机键盘管线统一叫 play_pause。
        final keyName = rawName == 'play' ? 'play_pause' : rawName;
        final accepted = _webInputKeys.contains(keyName);
        if (accepted) {
          onAction?.call(
            TvLanAction(type: TvLanActionType.key, key: keyName),
          );
        }
        _writeJson(response, {'ok': accepted});
        return;
      }
      if (path == '/api/config' && request.method == 'POST') {
        if (_mode != TvLanMode.receive) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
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
        // 共享服务：被控入口启动的服务同样接受手机「扫码输入」发来的文字。
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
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
        if (body['confirm'] == true) {
          onAction?.call(
            const TvLanAction(type: TvLanActionType.key, key: 'ok'),
          );
        }
        _writeJson(response, {'ok': true});
        return;
      }
      if (path == '/api/frame' && request.method == 'GET') {
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final frame = await _frame();
        if (frame == null || frame.isEmpty) {
          _writeJson(response, {'ok': false, 'error': '画面尚未就绪'},
              status: HttpStatus.serviceUnavailable);
          return;
        }
        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType('image', 'png');
        response.headers.set('Cache-Control', 'no-store');
        response.add(frame);
        await response.close();
        return;
      }
      if (path == '/api/action' && request.method == 'POST') {
        if (!_mode.isInputHost) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_validToken(token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _touchInputClient(request);
        final body = await _readJson(request);
        final action = TvLanAction.fromJson(body);
        if (action == null) {
          _writeJson(response, {'ok': false, 'error': '无法识别的操作'},
              status: HttpStatus.badRequest);
          return;
        }
        onAction?.call(action);
        _writeJson(response, {'ok': true});
        return;
      }
      if (path == '/api/favorites' && request.method == 'GET') {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_webAuthed(request, token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        _writeJson(response, onFavorites?.call() ?? const {
          'folders': <Object>[],
          'items': <Object>[],
        });
        return;
      }
      if (path == '/api/detail' && request.method == 'GET') {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_webAuthed(request, token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final key = request.uri.queryParameters['key'] ?? '';
        Map<String, dynamic>? detail;
        try {
          detail = await webDetailProvider?.call(key);
        } on Object {
          detail = null;
        }
        if (detail == null) {
          _writeJson(
            response,
            {'ok': false, 'error': '详情加载失败'},
            status: HttpStatus.notFound,
          );
          return;
        }
        _writeJson(response, detail);
        return;
      }
      if (path == '/api/play' && request.method == 'GET') {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_webAuthed(request, token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final query = request.uri.queryParameters;
        final key = query['key'] ?? '';
        final line = int.tryParse(query['line'] ?? '') ?? 0;
        final index = int.tryParse(query['index'] ?? '') ?? 0;
        TvWebMedia? media;
        try {
          media = await webPlayProvider?.call(key, line, index);
        } on Object {
          media = null;
        }
        if (media == null || media.url.isEmpty) {
          _writeJson(
            response,
            {'ok': false, 'error': '获取播放地址失败'},
            status: HttpStatus.badGateway,
          );
          return;
        }
        final id = _registerWebMedia(media.url, media.headers);
        _writeJson(response, {
          'url': '/api/media/$id',
          'hls': _looksLikeHls(media.url),
        });
        return;
      }
      if (path == '/api/progress' && request.method == 'POST') {
        if (_mode != TvLanMode.web) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (!_webAuthed(request, token)) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final body = await _readJson(request);
        final key = body['key'];
        if (key is String && key.isNotEmpty) {
          int numOf(Object? value) => value is num ? value.toInt() : 0;
          webProgressHandler?.call(
            key,
            numOf(body['line']),
            numOf(body['index']),
            numOf(body['position']),
            numOf(body['duration']),
          );
        }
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

  /// 网页端会话校验：带登录后下发的 cookie，或兼容旧链接的 token。
  bool _webAuthed(HttpRequest request, String token) {
    if (_validToken(token)) return true;
    for (final cookie in request.cookies) {
      if (cookie.name == 'lcb_web' && _webSessions.contains(cookie.value)) {
        return true;
      }
    }
    return false;
  }

  String _generateAccessCode() {
    final value = 100000 + _secureRandom.nextInt(900000);
    return '$value';
  }

  void _rotateAccessCode() {
    _accessCode = _generateAccessCode();
    _webLoginFailures = 0;
    onAccessCodeChanged?.call();
  }

  String _newWebSessionId() {
    final bytes = Uint8List.fromList(
      List<int>.generate(18, (_) => _secureRandom.nextInt(256)),
    );
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static bool _looksLikeHls(String url) =>
      url.toLowerCase().contains('.m3u8');

  /// 媒体代理编号：随机串，既用于浏览器相对地址，也会被「复制播放地址」带到
  /// 外部播放器里直接打开，因此不能按序号让人猜到。
  String _registerWebMedia(String url, Map<String, String> headers) {
    if (_webMedia.length >= 96) {
      _webMedia.remove(_webMedia.keys.first);
    }
    String id;
    do {
      final bytes = Uint8List.fromList(
        List<int>.generate(12, (_) => _secureRandom.nextInt(256)),
      );
      id = base64Url.encode(bytes).replaceAll('=', '');
    } while (_webMedia.containsKey(id));
    _webMedia[id] = _WebMediaEntry(url, headers);
    return id;
  }

  /// 浏览器端视频流代理：转发 Range 与源站请求头；m3u8 播放列表把分片、
  /// 子列表与密钥地址改写回本代理，便于同一组请求头继续生效。
  Future<void> _proxyWebMedia(HttpRequest request, String id) async {
    final response = request.response;
    final entry = _webMedia[id];
    if (entry == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final target = Uri.tryParse(entry.url);
      if (target == null || !target.hasScheme) {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
        return;
      }
      final upstreamRequest = await client.openUrl(
        request.method == 'HEAD' ? 'HEAD' : 'GET',
        target,
      );
      upstreamRequest.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      entry.headers.forEach((name, value) {
        if (value.isNotEmpty) upstreamRequest.headers.set(name, value);
      });
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upstreamRequest.headers.set(HttpHeaders.rangeHeader, range);
      }
      final upstream = await upstreamRequest.close();
      final contentType =
          upstream.headers.contentType?.mimeType.toLowerCase() ?? '';
      final isPlaylist =
          _looksLikeHls(entry.url) || contentType.contains('mpegurl');
      if (isPlaylist &&
          request.method != 'HEAD' &&
          upstream.statusCode == HttpStatus.ok) {
        final bytes = await upstream.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        final text = utf8.decode(bytes, allowMalformed: true);
        response.statusCode = HttpStatus.ok;
        response.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/vnd.apple.mpegurl; charset=utf-8',
        );
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write(_rewriteWebPlaylist(text, target, entry.headers));
        await response.close();
        return;
      }
      response.statusCode = upstream.statusCode;
      const passHeaders = <String>[
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.etagHeader,
        HttpHeaders.lastModifiedHeader,
        HttpHeaders.cacheControlHeader,
      ];
      for (final name in passHeaders) {
        final value = upstream.headers.value(name);
        if (value == null || value.isEmpty) continue;
        try {
          response.headers.set(name, value);
        } on Object {
          // 个别响应头名/值不被本端接受时忽略，不影响正文字节。
        }
      }
      await response.addStream(upstream);
      await response.close();
    } on Object {
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } on Object {
        // ignore
      }
    } finally {
      client.close(force: true);
    }
  }

  String _rewriteWebPlaylist(
    String text,
    Uri base,
    Map<String, String> headers,
  ) {
    final lines = text.split('\n');
    final out = <String>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        out.add(raw);
        continue;
      }
      if (line.startsWith('#')) {
        out.add(
          raw.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (match) {
            final resolved = _resolveWebMediaUri(base, match.group(1)!);
            if (resolved == null) return match.group(0)!;
            final id = _registerWebMedia(resolved.toString(), headers);
            return 'URI="/api/media/$id"';
          }),
        );
        continue;
      }
      final resolved = _resolveWebMediaUri(base, line);
      if (resolved == null) {
        out.add(raw);
        continue;
      }
      final id = _registerWebMedia(resolved.toString(), headers);
      out.add('/api/media/$id');
    }
    return out.join('\n');
  }

  static Uri? _resolveWebMediaUri(Uri base, String raw) {
    try {
      return base.resolve(raw.trim());
    } on Object {
      return null;
    }
  }

  /// 浏览器直接打开配对链接时按路径选择页面：`/sync`、`/input`、
  /// `/control`、`/web`；旧版 `/` 仍按 `m` 参数或当前模式兜底。
  static TvLanMode? _portalModeOf(String path) {
    var clean = path.toLowerCase();
    if (clean.length > 1 && clean.endsWith('/')) {
      clean = clean.substring(0, clean.length - 1);
    }
    return switch (clean) {
      '/sync' => TvLanMode.receive,
      '/input' => TvLanMode.input,
      '/control' => TvLanMode.control,
      '/web' => TvLanMode.web,
      _ => null,
    };
  }

  Future<Uint8List?> _frame() async {
    final provider = frameProvider;
    if (provider == null) return _lastFrame;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastFrame != null && now - _lastFrameAt < 120) return _lastFrame;
    final pending = _capturingFrame;
    if (pending != null) return pending;
    final task = _captureFrame(provider);
    _capturingFrame = task;
    try {
      return await task;
    } finally {
      if (identical(_capturingFrame, task)) _capturingFrame = null;
    }
  }

  Future<Uint8List?> _captureFrame(
    Future<Uint8List?> Function() provider,
  ) async {
    try {
      final frame = await provider();
      if (frame != null && frame.isNotEmpty) {
        _lastFrame = frame;
        _lastFrameAt = DateTime.now().millisecondsSinceEpoch;
      }
      return frame;
    } on Object {
      return _lastFrame;
    }
  }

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
    'danmaku': '弹幕源',
    'trakt': 'Trakt 追更',
    'favorites': '收藏',
    'history': '观看历史',
    'pages': '组件',
    'settings': '外观与播放设置',
  };

  String _portalHtml(TvLanMode mode, String token) => switch (mode) {
        TvLanMode.receive => _configPortalHtml(token),
        // 扫码输入与扫码控制的二维码同为 `/?t=...&lcb=1`，网页用同一份原版
        // 遥控输入页；页面按当前模式走 /state、/input、/key。
        TvLanMode.input || TvLanMode.control => _inputPortalHtml(token),
        TvLanMode.web => tvWebPortalHtml(LcbAppInfo.name),
      };

  String _pageShell({
    required String title,
    required String body,
    required String script,
    String extraCss = '',
  }) {
    final safeDevice = const HtmlEscape().convert(deviceName);
    return '''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title · $safeDevice</title>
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
$extraCss
</style></head><body><div class="card">$body<div id="msg"></div></div>
<script>
function show(text, ok){const e=document.getElementById('msg');
e.textContent=text;e.className=ok?'':'bad';}
$script
</script></body></html>''';
  }

  String _configPortalHtml(String token) {
    final safeDevice = const HtmlEscape().convert(deviceName);
    final safeToken = const HtmlEscape().convert(token);
    return _pageShell(
      title: '接收配置',
      body: '''
      <h1>发送到 $safeDevice</h1>
      <p>选择要同步的内容，两台设备需在同一局域网。</p>
      <div class="items">${[
        for (final key in LcbBackup.categoryKeys)
          '<label><input type="checkbox" name="cat" value="$key" checked> '
              '${_categoryLabels[key] ?? key}</label>',
      ].join('')}</div>
      <button id="send">发送到电视</button>''',
      script: '''
      document.getElementById('send').onclick = async () => {
        const categories = [...document.querySelectorAll('input[name=cat]:checked')]
          .map(e => e.value);
        const r = await fetch('/api/config?token=' + encodeURIComponent('$safeToken'),
          {method:'POST', headers:{'Content-Type':'application/json'},
           body: JSON.stringify({categories})});
        const j = await r.json();
        show(j.ok ? '已发送 ' + categories.length + ' 项内容' : (j.error || '发送失败'), j.ok);
      };''',
    );
  }

  String _inputPortalHtml(String token) => tvInputPortalHtml(
        appName: LcbAppInfo.name,
        deviceName: deviceName,
      );

}

class _WebMediaEntry {
  const _WebMediaEntry(this.url, this.headers);

  final String url;
  final Map<String, String> headers;
}

/// 手机/电脑端向电视发起配对请求。
abstract class TvLanClient {
  /// 配对链接前缀，与网页地址拼接成 `laicuiba-sync:http://host:port/...`。
  static const String pairingScheme = 'laicuiba-sync';

  /// 测试缝：widget 测试没有真实局域网，用来代替以下网络调用。
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Uri pairingUri, HttpClient? http)?
      debugInfoFetchOverride;
  @visibleForTesting
  static Future<void> Function(
    Uri pairingUri,
    String text, {
    bool confirm,
    HttpClient? http,
  })? debugSendInputOverride;
  @visibleForTesting
  static Future<Uint8List?> Function(Uri pairingUri, HttpClient? http)?
      debugFrameFetchOverride;
  @visibleForTesting
  static Future<void> Function(
    Uri pairingUri,
    TvLanAction action,
    HttpClient? http,
  )? debugActionSendOverride;

  /// 各模式在 http 地址里的路径；接收配置对齐原版用 `/sync`。
  static String modePath(TvLanMode mode) => switch (mode) {
        TvLanMode.receive => '/sync',
        TvLanMode.input => '/input',
        TvLanMode.control => '/control',
        TvLanMode.web => '/web',
      };

  /// 从解析后的配对地址判断模式：新链接看路径；旧链接看 `m` 参数；
  /// 都没有时返回 null，交给调用方或服务端兜底。
  ///
  /// 扫码输入与扫码控制（被控）的链接都是 `/?t=...&lcb=1`，仅凭链接
  /// 无法区分两者，返回 null，由对端 `/api/info` 的 `mode` 决定。
  static TvLanMode? modeOf(Uri pairingUri) {
    var path = pairingUri.path.toLowerCase();
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    final byPath = switch (path) {
      '/sync' => TvLanMode.receive,
      '/input' => TvLanMode.input,
      '/control' => TvLanMode.control,
      '/web' => TvLanMode.web,
      _ => null,
    };
    if (byPath != null) return byPath;
    final modeText = pairingUri.queryParameters['m'];
    if (modeText != null) {
      for (final mode in TvLanMode.values) {
        if (mode.name == modeText) return mode;
      }
    }
    return null;
  }

  /// 扫码输入 / 扫码控制（被控）的链接格式：
  /// `http://<ip>:<port>/?t=<token>&lcb=1`（原版为 `bcl=1` 标记）。
  static String inputLink(Uri pairingUri) {
    final normalized = parsePairingUri(pairingUri.toString()) ?? pairingUri;
    final token =
        normalized.queryParameters['token'] ??
        normalized.queryParameters['t'] ??
        '';
    final http = Uri(
      scheme: normalized.scheme == 'https' ? 'https' : 'http',
      host: normalized.host,
      port: normalized.hasPort ? normalized.port : null,
      path: '/',
      queryParameters: {'t': token, 'lcb': '1'},
    );
    return http.toString();
  }

  /// 把内部 http 地址还原成配对链接：
  /// `laicuiba-sync:http://<ip>:<port>/<mode>?token=<token>`；
  /// 扫码输入与扫码控制（被控）统一为
  /// `http://<ip>:<port>/?t=<token>&lcb=1`。
  static String pairingLink(Uri pairingUri) {
    final normalized = parsePairingUri(pairingUri.toString()) ?? pairingUri;
    final mode = modeOf(normalized) ?? TvLanMode.receive;
    final scanLink =
        mode == TvLanMode.input ||
        mode == TvLanMode.control ||
        normalized.queryParameters['lcb'] == '1';
    if (scanLink) return inputLink(normalized);
    final token =
        normalized.queryParameters['token'] ??
        normalized.queryParameters['t'] ??
        '';
    final http = Uri(
      scheme: normalized.scheme == 'https' ? 'https' : 'http',
      host: normalized.host,
      port: normalized.hasPort ? normalized.port : null,
      path: modePath(mode),
      queryParameters: {'token': token},
    );
    return '$pairingScheme:$http';
  }

  /// 解析二维码里的配对地址；非法地址返回 null。
  ///
  /// 新格式为 `laicuiba-sync:http://<ip>:<port>/<mode>?token=<token>`，
  /// 同时兼容旧版 `http://<ip>:<port>/?t=<token>&m=<mode>` 与裸地址。
  static Uri? parsePairingUri(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    const prefix = '$pairingScheme:';
    if (text.toLowerCase().startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
      if (text.isEmpty) return null;
    }
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    final token = uri.queryParameters['token'] ?? uri.queryParameters['t'];
    if (token == null || token.isEmpty) {
      return null;
    }
    return uri;
  }

  /// 扫码后的局域网检测：短时间内请求对端 `/api/info`（二维码自带 token），
  /// 能拿到 200 才视为与对方在同一局域网且设备在线。手机不在同一 Wi-Fi、
  /// 只有移动数据或对端已退出时返回 false。
  static Future<bool> probeSameLan(Uri pairingUri, {HttpClient? http}) async {
    final client = http ?? HttpClient();
    final ownsClient = http == null;
    if (ownsClient) {
      client.connectionTimeout = const Duration(seconds: 3);
    }
    try {
      final uri = _apiUri(pairingUri, '/api/info');
      final request = await client.getUrl(uri).timeout(
            const Duration(seconds: 3),
          );
      final response = await request.close().timeout(
            const Duration(seconds: 3),
          );
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok;
    } on Object {
      return false;
    } finally {
      if (ownsClient) client.close(force: true);
    }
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
    bool confirm = false,
    HttpClient? http,
  }) async {
    final uri = _apiUri(pairingUri, '/api/input');
    if (text.trim().isEmpty) {
      throw const TvLanException('请输入要发送的文字');
    }
    final debug = debugSendInputOverride;
    if (debug != null) {
      return debug(pairingUri, text, confirm: confirm, http: http);
    }
    await _post(
      uri,
      {'text': text, if (confirm) 'confirm': true},
      http: http,
    );
  }

  /// 读取被控设备信息，用于「控制（本机扫码）」建立连接前校验地址与 token。
  static Future<Map<String, dynamic>> fetchInfo(
    Uri pairingUri, {
    HttpClient? http,
  }) async {
    final debug = debugInfoFetchOverride;
    if (debug != null) return debug(pairingUri, http);
    final uri = _apiUri(pairingUri, '/api/info');
    final client = http ?? HttpClient();
    final ownsClient = http == null;
    try {
      final response = await client.getUrl(uri).timeout(
            const Duration(seconds: 8),
          ).then((request) => request.close());
      final payload = await utf8.decodeStream(response);
      if (response.statusCode == HttpStatus.unauthorized) {
        // 对方换了口令（重置二维码 / 用旧记录直连）：说明这台设备已经掉配对。
        throw const TvLanException(pairExpiredMessage);
      }
      if (response.statusCode != HttpStatus.ok) {
        throw TvLanException(_errorOf(payload) ?? '连接被控设备失败（${response.statusCode}）');
      }
      final decoded = jsonDecode(payload);
      if (decoded is! Map) {
        throw const TvLanException('被控设备返回了无法识别的内容');
      }
      return Map<String, dynamic>.from(decoded);
    } on SocketException {
      throw const TvLanException('连不上被控设备，请确认两台设备在同一局域网');
    } on TimeoutException {
      throw const TvLanException('连接被控设备超时');
    } on FormatException {
      throw const TvLanException('被控设备返回了无法识别的内容');
    } finally {
      if (ownsClient) client.close(force: true);
    }
  }

  /// 拉取被控设备当前画面帧；尚未就绪时返回 null。
  static Future<Uint8List?> fetchFrame(
    Uri pairingUri, {
    HttpClient? http,
  }) async {
    final debug = debugFrameFetchOverride;
    if (debug != null) return debug(pairingUri, http);
    final base = _apiUri(pairingUri, '/api/frame');
    final uri = base.replace(queryParameters: {
      ...base.queryParameters,
      '_': DateTime.now().microsecondsSinceEpoch.toString(),
    });
    final client = http ?? HttpClient();
    final ownsClient = http == null;
    try {
      final response = await client.getUrl(uri).timeout(
            const Duration(seconds: 8),
          ).then((request) => request.close());
      final bytes = await response.fold<List<int>>(
        <int>[],
        (prev, chunk) => prev..addAll(chunk),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      return Uint8List.fromList(bytes);
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      if (ownsClient) client.close(force: true);
    }
  }

  /// 把本机操作（点击/滑动/方向键/文字）发送给被控设备。
  static Future<void> sendAction(
    Uri pairingUri,
    TvLanAction action, {
    HttpClient? http,
  }) async {
    final debug = debugActionSendOverride;
    if (debug != null) {
      return debug(pairingUri, action, http);
    }
    await _post(
      _apiUri(pairingUri, '/api/action'),
      action.toJson(),
      http: http,
    );
  }

  static Uri _apiUri(Uri pairingUri, String path) {
    final normalized = parsePairingUri(pairingUri.toString()) ?? pairingUri;
    final token =
        normalized.queryParameters['token'] ??
        normalized.queryParameters['t'] ??
        '';
    return Uri(
      scheme: normalized.scheme,
      host: normalized.host,
      port: normalized.port,
      path: path,
      queryParameters: {'token': token},
    );
  }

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
