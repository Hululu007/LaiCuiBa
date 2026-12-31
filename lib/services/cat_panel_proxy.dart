import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'cat_panel_session.dart';
import 'github_mirrors.dart';
import 'network_settings.dart';

/// Test hook for fetching one file from the CatPawOpen `sources/` directory.
/// Returns null on failure; the default implementation uses [GitHubMirrors].
typedef CatPanelMirrorFetcher = Future<List<int>?> Function(
  String filename,
  int maxBytes,
);

/// Local reverse proxy in front of a running CatPawOpen-style 猫源 panel.
///
/// The panel's 「源仓库（CatPawOpen）」 page calls
/// `GET /website/local-js/repository` and `POST /website/local-js/repository/import`.
/// The bundled Node 18 runtime fetches `raw.githubusercontent.com` with a bare
/// axios call (20s timeout), which intermittently hangs on this network and
/// surfaces as a 502 in the panel even though the manifest is only 8 KiB.
///
/// This proxy opens on a loopback port and forwards every `/website` request to
/// the real panel port, except that when the two repository endpoints fail
/// upstream it serves them through the app's own [GitHubMirrors] downloader
/// (same manifest, same sha256/meta checks, same upload endpoint for import).
/// Other panel routes and working upstream responses are untouched.
class CatPanelProxy {
  CatPanelProxy({
    this.upstreamTimeout = const Duration(seconds: 4),
    this._mirrorFetcher,
    this._mirrorCandidates,
    CatPanelSession? session,
  }) : _panelSession = session;

  CatPanelSession? _panelSession;

  /// One proxy per app process is enough: the runtime holds one source at a
  /// time, and [start] simply re-points it whenever the source port changes.
  static final instance = CatPanelProxy();

  final CatPanelMirrorFetcher? _mirrorFetcher;

  /// Test hook for trying several mirror addresses in order; defaults to
  /// [GitHubMirrors.documentUrls].
  final List<String> Function(String url)? _mirrorCandidates;

  /// How long to wait for the panel's own repository handler before falling
  /// back to the app's mirror downloader. Short enough that a direct GitHub
  /// stall (20s) does not leave the user staring at a spinner.
  final Duration upstreamTimeout;

  static const _repositoryBase =
      'https://raw.githubusercontent.com/woleigedouer/CatPawOpen/main/sources/';
  static const _maxManifestBytes = 256 * 1024;
  static const _maxSourceBytes = 5 * 1024 * 1024;
  static const _maxForwardBytes = 64 * 1024 * 1024;
  // 原版面板的备份恢复上限是 96 MiB（`k6 = 96 * 1024 * 1024`）。
  static const _maxBackupBytes = 96 * 1024 * 1024;
  // 备份/恢复等慢接口既要更长的等待，也可能返回大于 64MB 的归档。
  static const _maxReplyBytes = 128 * 1024 * 1024;
  static const _forwardTimeout = Duration(seconds: 120);

  static final RegExp _entryKeyRe = RegExp(r'^[a-z0-9_-]{2,32}$');
  static final RegExp _revisionRe = RegExp(r'^[a-f0-9]{16}$');
  static final RegExp _metaBlockRe = RegExp(r'meta\s*:\s*\{([^}]*)\}');
  static final RegExp _metaKeyRe = RegExp(
    r'''(?:^|[,{\s])key\s*:\s*["']([a-z0-9_-]{2,32})["']''',
  );
  static final RegExp _metaTypeRe = RegExp(r'(?:^|[,{\s])type\s*:\s*(\d+)');

  HttpServer? _server;
  int? _upstreamPort;

  /// Follow-up work kicked off by a successful repository import (persisting
  /// the panel's site list and notifying the app). Exposed so tests can await
  /// it deterministically without sleeping.
  Future<void>? lastImportFollowUp;

  int? get port => _server?.port;
  int? get upstreamPort => _upstreamPort;

  /// The address the proxy socket is bound to; [InternetAddress.anyIPv4] once
  /// [start] succeeded on the LAN, or loopback if the wildcard bind failed.
  InternetAddress? get address => _server?.address;

  /// Starts (or re-points) the proxy at [upstreamPort], returning the loopback
  /// panel URL the local browser / in-app WebView should open. Returns null if
  /// binding fails so the caller can fall back to the panel's own address.
  ///
  /// The socket binds all IPv4 interfaces so the QR card's LAN address reaches
  /// the proxied panel from another phone or PC on the same Wi-Fi. The 猫源
  /// runtime upstream still listens on loopback only; this proxy is the single
  /// LAN-facing surface. No access token is attached yet (accepted trade-off:
  /// anyone on the same LAN can open the panel while the app runs).
  Future<Uri?> start(int upstreamPort, {CatPanelSession? session}) async {
    if (upstreamPort <= 0 || upstreamPort > 65535) return null;
    _upstreamPort = upstreamPort;
    _panelSession = session ?? _panelSession;
    final existing = _server;
    if (existing != null) {
      return Uri.parse('http://127.0.0.1:${existing.port}/website');
    }
    HttpServer? bound;
    try {
      bound = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    } on Object {
      // Some sandboxes refuse wildcard binds; keep local panel access working.
      try {
        bound = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      } on Object {
        bound = null;
      }
    }
    final server = bound;
    if (server == null) return null;
    _server = server;
    server.listen(_handle);
    return Uri.parse('http://127.0.0.1:${server.port}/website');
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _upstreamPort = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    var closed = false;
    try {
      final path = request.uri.path;
      final isBackup = path == '/website/backup';
      final maxBody = isBackup ? _maxBackupBytes : _maxForwardBytes;
      final body = await _readBody(request, maxBody);
      if (body.length > maxBody) {
        await _writeJson(
          response,
          _error(
            HttpStatus.requestEntityTooLarge,
            isBackup ? '备份文件不能超过 96 MiB' : '请求内容过大',
          ),
        );
        closed = true;
        return;
      }
      final headers = _headersOf(request.headers);
      final isRepository = path == '/website/local-js/repository';
      final isImport = path == '/website/local-js/repository/import';

      if (isRepository && request.method == 'GET') {
        final native = await _forwardRaw(
          'GET',
          request.uri.toString(),
          headers,
          const [],
          upstreamTimeout,
        );
        if (native != null && native.statusCode == HttpStatus.ok) {
          await _write(response, native);
          closed = true;
          return;
        }
        await _writeJson(response, await _buildRepositoryResponse());
        closed = true;
        return;
      }

      if (isImport && request.method == 'POST') {
        final native = await _forwardRaw(
          'POST',
          request.uri.toString(),
          headers,
          body,
          upstreamTimeout,
        );
        final succeeded = native != null && native.statusCode == HttpStatus.ok;
        final reply = succeeded ? null : await _importRepository(body);
        // Assign before answering the browser so callers/tests observing the
        // HTTP reply can await the follow-up without racing the handler.
        lastImportFollowUp =
            (succeeded || reply!.body['code'] == 0) ? _afterImport() : null;
        if (succeeded) {
          await _write(response, native);
        } else {
          await _writeJson(response, reply!);
        }
        closed = true;
        return;
      }

      final forwarded = await _forwardRaw(
        request.method,
        request.uri.toString(),
        headers,
        body,
        _forwardTimeout,
      );
      if (forwarded == null) {
        await _writeJson(
          response,
          _error(
            HttpStatus.badGateway,
            '猫源面板没有应答（${request.uri}）',
          ),
        );
        closed = true;
        return;
      }
      // Observe before replying so the session state (login required, backup
      // restored) is already updated by the time the caller sees the reply.
      _observePanelExchange(request.method, path, forwarded);
      await _write(response, forwarded);
      closed = true;
    } on Object {
      if (!closed) {
        try {
          await _writeJson(response, _error(500, '面板代理出错'));
        } on Object {
          // The browser may have gone away; nothing useful left to do.
        }
      }
    }
  }

  Future<List<int>> _readBody(HttpRequest request, int maxBytes) async {
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      // Stop one chunk past the limit so the caller can answer 413 instead of
      // silently forwarding a truncated body (a cut backup restore would be
      // reported as corrupt inside the panel).
      if (bytes.length > maxBytes) break;
    }
    return bytes;
  }

  static Map<String, List<String>> _headersOf(HttpHeaders headers) {
    const skip = {'host', 'content-length', 'connection', 'transfer-encoding'};
    final result = <String, List<String>>{};
    headers.forEach((name, values) {
      if (!skip.contains(name.toLowerCase())) {
        result[name] = List<String>.from(values);
      }
    });
    return result;
  }

  /// Probes `GET /website/panel-auth/status` through the upstream and feeds the
  /// result to the session. Older bundles without panel auth answer 404, which
  /// is ignored.
  Future<void> refreshAuthStatus() async {
    if (_upstreamPort == null) return;
    final reply = await _forwardRaw(
      'GET',
      '/website/panel-auth/status',
      const {},
      const [],
      const Duration(seconds: 2),
    );
    if (reply == null) return;
    _observePanelExchange('GET', '/website/panel-auth/status', reply);
  }

  /// Watches panel traffic that the browser / in-app WebView performs through
  /// this proxy and mirrors the bits the app cares about into the session:
  /// whether the panel has an access password, whether the latest request was
  /// rejected as not logged in, and when a backup restore succeeded (the panel
  /// itself only tells the user to restart the service).
  void _observePanelExchange(
    String method,
    String path,
    _ForwardReply reply,
  ) {
    final session = _panelSession;
    if (session == null || !path.startsWith('/website')) return;
    final status = reply.statusCode;
    if (path == '/website/panel-auth/status' && method == 'GET') {
      if (status != HttpStatus.ok) return;
      final data = _jsonData(reply)?['data'];
      if (data is Map && data['enabled'] is bool) {
        final authenticated = data['authenticated'];
        session.reportPanelAuthStatus(
          enabled: data['enabled'] as bool,
          authenticated: authenticated is bool ? authenticated : null,
        );
      }
      return;
    }
    if (status == HttpStatus.unauthorized && _isPanelLoginRequired(reply)) {
      session.reportPanelLoginRequired();
      return;
    }
    if (status != HttpStatus.ok) return;
    if (path == '/website/panel-auth/login' && method == 'POST') {
      final data = _jsonData(reply)?['data'];
      final enabled = data is Map ? data['enabled'] : null;
      final authenticated = data is Map ? data['authenticated'] : null;
      session.reportPanelAuthStatus(
        enabled: enabled is bool ? enabled : true,
        authenticated: authenticated is bool ? authenticated : true,
      );
      return;
    }
    if (path.startsWith('/website/panel-auth/')) return;
    // Any other successful panel call proves the current browser/WebView
    // session passed the password check when protection is enabled.
    session.reportPanelAuthenticated();
    if (method == 'PUT' && path == '/website/backup') {
      session.notifyBackupRestored();
    }
  }

  static Map<String, dynamic>? _jsonData(_ForwardReply reply) {
    try {
      final decoded = jsonDecode(utf8.decode(reply.bytes, allowMalformed: true));
      if (decoded is Map<String, dynamic>) return decoded;
    } on Object {
      // Non-JSON body (HTML, zip, empty 401, ...).
    }
    return null;
  }

  static bool _isPanelLoginRequired(_ForwardReply reply) {
    final body = _jsonData(reply);
    if (body == null) return false;
    if (body['code'] == 'PANEL_LOGIN_REQUIRED') return true;
    final error = body['error'];
    return error is Map && error['code'] == 'PANEL_LOGIN_REQUIRED';
  }

  Future<_ForwardReply?> _forwardRaw(
    String method,
    String pathWithQuery,
    Map<String, List<String>> sourceHeaders,
    List<int> body,
    Duration timeout,
  ) async {
    final port = _upstreamPort;
    if (port == null) return null;
    // Loopback traffic must never go through the user's system proxy, even
    // when 继承系统代理 is on. Only the mirror downloader below uses that.
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final upstream = await client
          .openUrl(method, Uri.parse('http://127.0.0.1:$port$pathWithQuery'))
          .timeout(timeout);
      sourceHeaders.forEach((name, values) {
        for (final value in values) {
          upstream.headers.add(name, value);
        }
      });
      if (body.isNotEmpty) upstream.add(body);
      final reply = await upstream.close().timeout(timeout);
      final bytes = await _collect(reply, timeout, _maxReplyBytes);
      return _ForwardReply(
        reply.statusCode,
        _headersOf(reply.headers),
        bytes,
      );
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _collect(
    HttpClientResponse response,
    Duration timeout,
    int maxBytes,
  ) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) break;
    }
    return bytes;
  }

  static Future<void> _write(HttpResponse response, _ForwardReply reply) async {
    response.statusCode = reply.statusCode;
    reply.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == 'content-length' ||
          lower == 'transfer-encoding' ||
          lower == 'connection') {
        return;
      }
      for (final value in values) {
        response.headers.add(name, value);
      }
    });
    response.contentLength = reply.bytes.length;
    response.add(reply.bytes);
    await response.close();
  }

  static Future<void> _writeJson(HttpResponse response, _JsonReply reply) async {
    response.statusCode = reply.statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.set('cache-control', 'no-store');
    response.add(utf8.encode(jsonEncode(reply.body)));
    await response.close();
  }

  /// Rebuilds the panel's repository listing when the panel's own GitHub
  /// fetch fails, using the app's mirror list plus the panel's local file list.
  Future<_JsonReply> _buildRepositoryResponse() async {
    List<Map<String, dynamic>>? parsed;
    final manifest = await _fetchMirrorFile(
      'index.json',
      _maxManifestBytes,
      validate: (bytes) {
        parsed = _parseManifest(bytes);
        return parsed == null ? '源仓库清单格式无效或包含重复条目' : null;
      },
    );
    if (manifest.error != null) {
      return _error(
        502,
        manifest.invalidContent
            ? manifest.error!
            : '下载 index.json 失败：${manifest.error}',
      );
    }
    final entries = parsed!;

    final installed = await _fetchInstalled();
    final data = [
      for (final entry in entries)
        () {
          final match = installed.firstWhere(
            (f) =>
                f['sourceKey'] == entry['key'] &&
                f['sourceType'] == entry['type'],
            orElse: () => const <String, dynamic>{},
          );
          return {
            ...entry,
            'installedFile': match['name'],
            'installedRevision': match['revision'],
          };
        }(),
    ];
    return _ok({'code': 0, 'data': data});
  }

  /// Imports one repository entry when the panel's own download fails: verifies
  /// sha256 + script meta, then hands the bytes to the panel's `/upload` route
  /// so the panel writes into its own directory and updates its database.
  Future<_JsonReply> _importRepository(List<int> body) async {
    Map<String, dynamic>? entry;
    try {
      entry = _validateEntry(jsonDecode(utf8.decode(body)));
    } on Object {
      // Fall through to the same invalid-entry error below.
    }
    if (entry == null) return _error(400, '源仓库条目无效，请刷新清单');

    final Map<String, dynamic> entryValue = entry;
    final filename = entryValue['filename'] as String;
    final revision = entryValue['revision'] as String;
    final key = entryValue['key'] as String;
    final type = entryValue['type'] as int;
    final file = await _fetchMirrorFile(
      filename,
      _maxSourceBytes,
      validate: (bytes) {
        final digest = crypto.sha256.convert(bytes).toString().substring(0, 16);
        if (digest != revision) {
          return 'JS 内容与清单版本不一致，请刷新清单后重试';
        }
        final meta = _parseMeta(utf8.decode(bytes, allowMalformed: true));
        if (meta == null || meta.$1 != key || meta.$2 != type) {
          return 'JS 源标识与清单不一致';
        }
        return null;
      },
    );
    if (file.error != null) {
      return _error(
        502,
        file.invalidContent
            ? file.error!
            : '下载 $filename 失败：${file.error}',
      );
    }
    final bytes = file.bytes!;

    final installed = await _fetchInstalled();
    final matches = installed
        .where(
          (f) =>
              f['sourceKey'] == entryValue['key'] &&
              f['sourceType'] == entryValue['type'],
        )
        .toList();
    if (matches.length > 1) {
      return _error(409, '本地存在多个相同标识的源，请先保留一份再更新');
    }
    final target =
        matches.isEmpty ? filename : matches.first['name'] as String;
    if (matches.isEmpty &&
        installed.any(
          (f) =>
              (f['name'] as String? ?? '').toLowerCase() ==
              target.toLowerCase(),
        )) {
      return _error(409, '本地同名文件属于其他源或无法识别，请先处理同名文件');
    }
    if (matches.isNotEmpty && matches.first['revision'] == entry['revision']) {
      return _ok({
        'code': 0,
        'data': {
          'filename': target,
          'revision': entry['revision'],
          'unchanged': true,
        },
      });
    }

    final overwrite = matches.isNotEmpty;
    final name = Uri.encodeQueryComponent(target);
    final uploaded = await _forwardRaw(
      'POST',
      '/website/local-js/upload?name=$name&overwrite=$overwrite',
      {'content-type': ['application/javascript']},
      bytes,
      const Duration(seconds: 20),
    );
    if (uploaded == null) {
      return _error(502, '写入本地源失败：猫源面板没有应答');
    }
    if (uploaded.statusCode != HttpStatus.ok) {
      var message = 'HTTP ${uploaded.statusCode}';
      try {
        final decoded = jsonDecode(utf8.decode(uploaded.bytes)) as Map;
        message = decoded['message'] as String? ?? message;
      } on Object {
        // Keep the HTTP status as the message.
      }
      return _error(uploaded.statusCode, message);
    }
    return _ok({
      'code': 0,
      'data': {
        'filename': target,
        'revision': entry['revision'],
        'unchanged': false,
      },
    });
  }

  /// Completes a repository import the same way the panel's 站源列表 「保存」
  /// button would, then asks the app to resync.
  ///
  /// The panel's 源仓库 dialog only refreshes its own table after import (via
  /// `we(e)`, which merges `/full-config` + `/local-js/list` + `/sites/list`);
  /// its `/website/sites/list` route still returns the previously saved db list
  /// until 「保存」 writes the merged list back. That is why an imported source
  /// previously took effect only after scrolling to the bottom and saving.
  Future<void> _afterImport() async {
    try {
      await _persistImportedSites();
    } on Object {
      // A follow-up failure must never turn a successful import into an error.
    }
    _panelSession?.notifyPanelChanged();
  }

  Future<void> _persistImportedSites() async {
    // `/full-config` lives on the source's root router, not under `/website`
    // (the panel's web bundle fetches it with a client that has no baseURL).
    // Requesting `/website/full-config` 404s against a real bundle and made
    // this persist step bail out without writing anything.
    final fullConfig = await _forwardRaw(
      'GET',
      '/full-config',
      const {},
      const [],
      const Duration(seconds: 6),
    );
    final savedReply = await _forwardRaw(
      'GET',
      '/website/sites/list',
      const {},
      const [],
      const Duration(seconds: 6),
    );
    final localJs = await _forwardRaw(
      'GET',
      '/website/local-js/list',
      const {},
      const [],
      const Duration(seconds: 6),
    );
    if (fullConfig == null ||
        fullConfig.statusCode != HttpStatus.ok ||
        savedReply == null ||
        savedReply.statusCode != HttpStatus.ok ||
        localJs == null ||
        localJs.statusCode != HttpStatus.ok) {
      return;
    }

    final Object? fullDecoded;
    final Object? savedDecoded;
    final Object? jsDecoded;
    try {
      fullDecoded = jsonDecode(utf8.decode(fullConfig.bytes));
      savedDecoded = jsonDecode(utf8.decode(savedReply.bytes));
      jsDecoded = jsonDecode(utf8.decode(localJs.bytes));
    } on Object {
      return;
    }
    if (fullDecoded is! Map ||
        savedDecoded is! Map ||
        jsDecoded is! Map ||
        savedDecoded['data'] is! List ||
        jsDecoded['data'] is! Map) {
      return;
    }
    // Real bundles answer `{ video: { sites: [...] } }`; tolerate the
    // `{ data: { video: ... } }` envelope some mocks/older shapes use.
    final video = fullDecoded['video'] is Map
        ? fullDecoded['video']
        : (fullDecoded['data'] is Map
              ? (fullDecoded['data'] as Map)['video']
              : null);
    final baseSites = video is Map && video['sites'] is List
        ? video['sites'] as List
        : const [];
    final files = (jsDecoded['data'] as Map)['files'];
    final saved = savedDecoded['data'] as List;
    if (files is! List) return;

    // Mirrors the panel's xo(): static full-config sites plus one row per
    // imported local-js file.
    final base = <Map<String, dynamic>>[
      for (final raw in baseSites)
        if (raw is Map && raw['localJsFile'] == null)
          Map<String, dynamic>.from(raw),
    ];
    for (final raw in files) {
      if (raw is! Map) continue;
      final name = raw['name'];
      if (name is! String || name.isEmpty) continue;
      if (base.any((s) => s['localJsFile'] == name)) continue;
      final sourceName = raw['sourceName'];
      final label = sourceName is String && sourceName.trim().isNotEmpty
          ? sourceName.trim()
          : name.replaceFirst(RegExp(r'\.(js|mjs|cjs)$'), '');
      // Use the imported spider's real meta.key (sourceKey), not the web UI's
      // internal `local-js:` row id: the app's /website/sites/list consumer
      // maps `key` straight to `/spider/<key>/<type>/<action>`.
      final sourceKey = raw['sourceKey'];
      final key = sourceKey is String && sourceKey.isNotEmpty
          ? sourceKey
          : 'local-js:${Uri.encodeComponent(name)}';
      final entry = <String, dynamic>{
        'key': key,
        'name': label,
        'localJsFile': name,
      };
      final type = raw['sourceType'];
      if (type is int) entry['type'] = type;
      base.add(entry);
    }

    bool sameSite(Map<String, dynamic> a, Map<String, dynamic> b) {
      final file = a['localJsFile'];
      if (file != null) return file == b['localJsFile'];
      final key = a['key'];
      return key != null && key == b['key'];
    }

    // Keep the user's saved order, name and enable flags; append newly
    // available sites as enabled, matching the panel's 保存 semantics.
    final merged = <Map<String, dynamic>>[];
    for (final raw in saved) {
      if (raw is! Map) continue;
      final match = base.firstWhere(
        (candidate) => sameSite(candidate, Map<String, dynamic>.from(raw)),
        orElse: () => const <String, dynamic>{},
      );
      if (match.isEmpty) continue;
      // Preserve the saved name/enable/order, but normalize the key to the
      // real spider key so the app's /website/sites/list consumer can call it.
      merged.add({
        ...Map<String, dynamic>.from(raw),
        'key': match['key'],
        if (match['localJsFile'] != null)
          'localJsFile': match['localJsFile'],
        if (match['type'] != null) 'type': match['type'],
      });
    }
    for (final candidate in base) {
      if (merged.any((s) => sameSite(s, candidate))) continue;
      merged.add({...candidate, 'enable': true});
    }

    await _forwardRaw(
      'PUT',
      '/website/sites/list',
      {'content-type': ['application/json']},
      utf8.encode(jsonEncode({'list': merged})),
      const Duration(seconds: 10),
    );
  }

  Future<List<Map<String, dynamic>>> _fetchInstalled() async {
    final reply = await _forwardRaw(
      'GET',
      '/website/local-js/list',
      const <String, List<String>>{},
      const [],
      const Duration(seconds: 6),
    );
    if (reply == null || reply.statusCode != HttpStatus.ok) return const [];
    try {
      final decoded = jsonDecode(utf8.decode(reply.bytes)) as Map;
      final files = (decoded['data'] as Map)['files'] as List;
      return files
          .whereType<Map>()
          .map((f) => Map<String, dynamic>.from(f))
          .toList();
    } on Object {
      return const [];
    }
  }

  Future<_BytesResult> _fetchMirrorFile(
    String filename,
    int maxBytes, {
    String? Function(List<int> bytes)? validate,
  }) async {
    final custom = _mirrorFetcher;
    if (custom != null) {
      final bytes = await custom(filename, maxBytes);
      if (bytes == null) return const _BytesResult(error: '镜像下载失败');
      final reason = validate?.call(bytes);
      if (reason != null) {
        return _BytesResult(error: reason, invalidContent: true);
      }
      return _BytesResult(bytes: bytes);
    }
    final upstream = '$_repositoryBase${Uri.encodeComponent(filename)}';
    final candidates =
        (_mirrorCandidates ?? GitHubMirrors.documentUrls)(upstream);
    _BytesResult? failure;
    for (var i = 0; i < candidates.length; i++) {
      final isLast = i == candidates.length - 1;
      final result = await _fetchOne(
        candidates[i],
        Duration(seconds: isLast ? 15 : 8),
        maxBytes,
      );
      if (result.error == null) {
        // A mirror can answer HTTP 200 with its own HTML error/rate-limit page.
        // Content checks belong inside the candidate loop: rejecting only
        // after the loop would turn a bad mirror's 200 into a hard failure
        // instead of trying the next candidate.
        final reason = validate?.call(result.bytes!);
        if (reason == null) return result;
        failure = _BytesResult(error: reason, invalidContent: true);
        continue;
      }
      failure = result;
    }
    return failure ?? const _BytesResult(error: '没有可用的下载地址');
  }

  Future<_BytesResult> _fetchOne(
    String url,
    Duration timeout,
    int maxBytes,
  ) async {
    final client = NetworkSettings.createHttpClient(
      connectionTimeout: timeout,
    );
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        NetworkSettings.userAgent('Mozilla/5.0 LaiCuiBa/0.1'),
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        return _BytesResult(error: 'HTTP ${response.statusCode}');
      }
      final bytes = await _collect(response, timeout, maxBytes);
      if (bytes.length > maxBytes) return const _BytesResult(error: '文件过大');
      if (bytes.isEmpty || bytes.contains(0)) {
        return const _BytesResult(error: '文件内容为空或不是文本');
      }
      return _BytesResult(bytes: bytes);
    } on Object catch (e) {
      return _BytesResult(error: '$e');
    } finally {
      client.close(force: true);
    }
  }

  static List<Map<String, dynamic>>? _parseManifest(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! List || decoded.length > 500) return null;
      final entries = <Map<String, dynamic>>[];
      final keys = <String>{};
      final filenames = <String>{};
      for (final raw in decoded) {
        final entry = _validateEntry(raw);
        if (entry == null) return null;
        if (!keys.add(entry['key'] as String) ||
            !filenames.add((entry['filename'] as String).toLowerCase())) {
          return null;
        }
        entries.add(entry);
      }
      return entries;
    } on Object {
      return null;
    }
  }

  static Map<String, dynamic>? _validateEntry(dynamic raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final type = raw['type'] ?? 3;
    final name = raw['name'];
    final filename = raw['filename'];
    final revision = raw['revision'];
    if (key is! String || !_entryKeyRe.hasMatch(key)) return null;
    if (type is! int || (type != 3 && type != 4)) return null;
    if (name is! String || name.trim().isEmpty || name.length > 100) {
      return null;
    }
    if (filename is! String || !_safeFilename(filename)) return null;
    if (revision is! String || !_revisionRe.hasMatch(revision)) return null;
    return {
      'key': key,
      'type': type,
      'name': name,
      'filename': filename,
      'revision': revision,
    };
  }

  static bool _safeFilename(String name) {
    if (!name.toLowerCase().endsWith('.js')) return false;
    if (name.length > 200 || name.contains('/') || name.contains('\\')) {
      return false;
    }
    for (final unit in name.codeUnits) {
      if (unit < 0x20 || unit == 0x7f) return false;
    }
    return true;
  }

  static (String, int)? _parseMeta(String js) {
    final block = _metaBlockRe.firstMatch(js);
    if (block == null) return null;
    final body = block.group(1)!;
    final key = _metaKeyRe.firstMatch(body)?.group(1);
    final type = int.tryParse(_metaTypeRe.firstMatch(body)?.group(1) ?? '');
    if (key == null || type == null) return null;
    return (key, type);
  }

  static _JsonReply _ok(Map<String, dynamic> data) =>
      _JsonReply(HttpStatus.ok, data);

  static _JsonReply _error(int status, String message) => _JsonReply(
        status,
        {'statusCode': status, 'error': 'Bad Gateway', 'message': message},
      );
}

class _ForwardReply {
  const _ForwardReply(this.statusCode, this.headers, this.bytes);

  final int statusCode;
  final Map<String, List<String>> headers;
  final List<int> bytes;
}

class _JsonReply {
  const _JsonReply(this.statusCode, this.body);

  final int statusCode;
  final Map<String, dynamic> body;
}

class _BytesResult {
  const _BytesResult({
    this.bytes,
    this.error,
    this.invalidContent = false,
  });

  final List<int>? bytes;
  final String? error;

  /// The download succeeded at HTTP level but failed content validation.
  final bool invalidContent;
}
