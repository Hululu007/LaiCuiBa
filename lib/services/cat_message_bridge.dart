import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'cat_panel_session.dart';
import 'system_browser.dart' show openInSystemBrowser;

/// Panel-to-app messages emitted by a loaded 猫源 via `messageToDart`.
///
/// CatPawOpen calls `messageToDart({action:'toast', opt:{message:'夸克登录状态
/// 失效，请前往【配置】站源重新扫码'}})` when a netdisk login expires, and
/// `openInternalWebview` for built-in web page entries. `cat_host.js` already
/// forwards these to a loopback `messagePort`, but the host used to pass 0 so
/// every one of them vanished. [CatPanelMessages] gives them a single stream
/// the UI can show without depending on a BuildContext.
class CatPanelMessages {
  CatPanelMessages._();

  static final instance = CatPanelMessages._();

  final StreamController<String> _controller =
      StreamController<String>.broadcast();

  Stream<String> get stream => _controller.stream;

  void push(String message) {
    final text = message.trim();
    if (text.isNotEmpty && !_controller.isClosed) _controller.add(text);
  }
}

/// Loopback HTTP listener for `cat_host.js`'s `messageToDart` bridge.
///
/// Only POST `/msg` from loopback is accepted, and the random host token is
/// checked once [token] is set from [CatHost]. Actions are intentionally
/// narrow: `toast` and `openInternalWebview` (the two whitelisted by the
/// worker bridge). Unknown actions are acknowledged and ignored.
class CatMessageBridge {
  CatMessageBridge({
    void Function(String message)? onToast,
    void Function(Uri uri)? onOpenWebview,
    this.token,
    CatPanelSession? session,
  })  : _onToast = onToast ??
            ((message) => CatPanelMessages.instance.push(message)),
        _onOpenWebview = onOpenWebview ??
            ((uri) {
              // Panel-originated `openInternalWebview` goes through the same
              // unified entry (proxy + sync marker + LAN/WebView on mobile)
              // as the settings and playback-failure entries when the app
              // session has registered one.
              final handler = session?.onOpenPanelRequest;
              if (handler != null) {
                handler(uri);
                return;
              }
              unawaited(openInSystemBrowser(uri));
            });

  final void Function(String message) _onToast;
  final void Function(Uri uri) _onOpenWebview;

  /// Random token shared with `cat_host.js` (desktop takes it from
  /// [CatHost.token]; Android hands it to the native host via
  /// `NodeChannel.setMessageBridge`).
  String? token;

  HttpServer? _server;

  int get port => _server?.port ?? 0;

  Future<int> start() async {
    final existing = _server;
    if (existing != null) return existing.port;
    // An empty/blank token must never be accepted as a valid password:
    // treat it like an omitted one and generate a real random token.
    if (token == null || token!.trim().isEmpty) token = _randomToken();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle);
    return server.port;
  }

  static String _randomToken() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final expected = token;
      if (request.method != 'POST' ||
          request.uri.path != '/msg' ||
          expected == null ||
          expected.isEmpty ||
          request.headers.value('x-token') != expected) {
        response.statusCode = 403;
        await response.close();
        return;
      }
      final text = await utf8.decodeStream(request);
      final event = jsonDecode(text);
      if (event is Map) {
        final opt = event['opt'];
        switch (event['action']) {
          case 'toast':
            if (opt is Map && opt['message'] is String) {
              _onToast(opt['message'] as String);
            }
          case 'openInternalWebview':
            if (opt is Map && opt['url'] is String) {
              final uri = Uri.tryParse(opt['url'] as String);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                _onOpenWebview(uri);
              }
            }
        }
      }
      response.headers.contentType = ContentType.json;
      response.write('null');
      await response.close();
    } on Object {
      try {
        response.statusCode = 400;
        await response.close();
      } on Object {
        // The worker already went away; nothing useful left to do.
      }
    }
  }
}
