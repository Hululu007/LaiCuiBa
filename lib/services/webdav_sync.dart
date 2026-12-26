import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';
import 'store.dart';

/// Local-only WebDAV account for backup and history sync.
///
/// Kept in its own `shared_preferences` key rather than in [AppSettings], so it
/// never rides along in a local export, a WebDAV upload or a restore: the
/// password stays on this device even when the whole dataset is copied.
class WebDavSyncConfig {
  const WebDavSyncConfig({
    this.url = '',
    this.username = '',
    this.password = '',
    this.folder = 'LaiCuiBa',
    this.autoSyncHistory = false,
    this.autoSyncCollections = false,
    this.credentialBackup = false,
    this.credentialPassphrase = '',
  });

  final String url;
  final String username;
  final String password;

  /// Remote folder under [url] holding backup files and the small sync files.
  final String folder;
  final bool autoSyncHistory;

  /// Whether `collection-sync.json` (favorites, folders, follows, short-drama
  /// follows) is synced automatically. Platform login tokens stay local-only.
  final bool autoSyncCollections;

  /// Whether manual uploads also write an encrypted credentials file and
  /// strip plaintext mount credentials from the main bundle.
  final bool credentialBackup;

  /// Encrypt credentials with this passphrase; empty falls back to the WebDAV
  /// account password so two devices sharing the same WebDAV account can
  /// decrypt each other's credential file without a second secret.
  final String credentialPassphrase;

  bool get isConfigured =>
      url.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty &&
      baseUri != null;

  /// Null when the URL is absent or has neither http nor https scheme.
  Uri? get baseUri {
    final raw = url.trim();
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return uri.path.endsWith('/') ? uri : Uri.parse('$raw/');
  }

  /// [folder] joined to [baseUri] with every segment encoded, always with a
  /// trailing slash so `resolve('file.json')` appends rather than replaces.
  Uri? get folderUri {
    final base = baseUri;
    if (base == null) return null;
    final segments = folder
        .trim()
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .map(Uri.encodeComponent)
        .join('/');
    if (segments.isEmpty) return base;
    return base.resolve('$segments/');
  }

  String get authHeader =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  /// Shown in the 服务器配置 row without ever revealing the password.
  String get summary {
    if (!isConfigured) return '未配置';
    final base = baseUri!;
    final host = base.host + (base.hasPort ? ':${base.port}' : '');
    final dir = folder.trim().isEmpty ? '/' : folder.trim();
    return '$host/$dir';
  }

  WebDavSyncConfig copyWith({
    String? url,
    String? username,
    String? password,
    String? folder,
    bool? autoSyncHistory,
    bool? autoSyncCollections,
    bool? credentialBackup,
    String? credentialPassphrase,
  }) => WebDavSyncConfig(
    url: url ?? this.url,
    username: username ?? this.username,
    password: password ?? this.password,
    folder: folder ?? this.folder,
    autoSyncHistory: autoSyncHistory ?? this.autoSyncHistory,
    autoSyncCollections: autoSyncCollections ?? this.autoSyncCollections,
    credentialBackup: credentialBackup ?? this.credentialBackup,
    credentialPassphrase: credentialPassphrase ?? this.credentialPassphrase,
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    'username': username,
    'password': password,
    'folder': folder,
    'autoSyncHistory': autoSyncHistory,
    'autoSyncCollections': autoSyncCollections,
    'credentialBackup': credentialBackup,
    'credentialPassphrase': credentialPassphrase,
  };

  static WebDavSyncConfig fromJson(Object? raw) {
    if (raw is! Map) return const WebDavSyncConfig();
    final map = Map<String, dynamic>.from(raw);
    return WebDavSyncConfig(
      url: map['url'] is String ? map['url'] as String : '',
      username: map['username'] is String ? map['username'] as String : '',
      password: map['password'] is String ? map['password'] as String : '',
      folder: map['folder'] is String ? map['folder'] as String : 'LaiCuiBa',
      autoSyncHistory: map['autoSyncHistory'] == true,
      autoSyncCollections: map['autoSyncCollections'] == true,
      credentialBackup: map['credentialBackup'] == true,
      credentialPassphrase:
          map['credentialPassphrase'] is String
              ? map['credentialPassphrase'] as String
              : '',
    );
  }
}

class WebDavSyncConfigStore {
  const WebDavSyncConfigStore(this._prefs);

  /// A prefs key outside [AppStore]'s exported dataset.
  static const configKey = 'webdav_sync_config';

  final SharedPreferences _prefs;

  Future<WebDavSyncConfig> load() async {
    final raw = _prefs.getString(configKey);
    if (raw == null || raw.isEmpty) return const WebDavSyncConfig();
    try {
      return WebDavSyncConfig.fromJson(jsonDecode(raw));
    } on FormatException {
      return const WebDavSyncConfig();
    }
  }

  Future<void> save(WebDavSyncConfig config) =>
      _prefs.setString(configKey, jsonEncode(config.toJson()));
}

/// A file found by `PROPFIND` inside the configured backup folder.
class WebDavSyncFile {
  const WebDavSyncFile({
    required this.name,
    required this.size,
    this.modified,
  });

  final String name;
  final int size;
  final DateTime? modified;
}

/// Manual full/selection backup upload and restore through WebDAV.
///
/// Uses the same bundle format as [LcbBackup], so a file uploaded from one
/// device can also be downloaded and restored from the local file picker.
class WebDavBackup {
  const WebDavBackup._();

  static Future<WebDavSyncFile> upload(
    AppStore store,
    WebDavSyncConfig config, {
    Set<String>? categories,
    Set<String>? excluded,
    Map<String, dynamic>? bundle,
  }) async {
    final client = WebDavSyncClient(config: config);
    try {
      await client.ensureFolder();
      final name = LcbBackup.suggestedFileName();
      final payload = bundle ??
          LcbBackup.buildBundle(
            store,
            categories: categories,
            excluded: excluded,
          );
      final bytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(payload));
      await client.writeFile(name, bytes);
      return WebDavSyncFile(name: name, size: bytes.length, modified: DateTime.now());
    } finally {
      client.close();
    }
  }

  /// Backup files on the server, newest name first; `history-sync.json` is
  /// excluded because it is the auto-sync snapshot, not a restorable bundle.
  static Future<List<WebDavSyncFile>> list(WebDavSyncConfig config) async {
    final client = WebDavSyncClient(config: config);
    try {
      await client.ensureFolder();
      final files = await client.listFiles();
      return [
        for (final file in files)
          if (file.name.startsWith('lcb-') && file.name.endsWith('.json'))
            file,
      ];
    } finally {
      client.close();
    }
  }

  static Future<void> restore(
    AppStore store,
    WebDavSyncConfig config,
    String name, {
    Set<String>? categories,
  }) async {
    final client = WebDavSyncClient(config: config);
    try {
      final bytes = await client.readFile(name);
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) {
        throw const FormatException('这不是一个有效的备份文件');
      }
      final bundle = Map<String, dynamic>.from(raw);
      if (categories == null) {
        await store.importBundle(bundle);
        return;
      }
      // [AppStore.importBundle] replaces every list whose key is present and
      // clears the list when the key is absent. A selective restore therefore
      // has to start from the current local dataset and overlay only the chosen
      // categories, otherwise unselected sources / history / favourites vanish.
      final picked = LcbBackup.filterBundle(bundle, categories);
      final merged = <String, dynamic>{
        ...store.exportBundle(),
        ...picked,
      };
      if (picked.containsKey('settings')) {
        // exportBundle strips device-only settings (proxy / API keys / font);
        // start from the live settings so those survive a partial settings restore.
        merged['settings'] = {
          ...store.settings.toJson(),
          ..._stringMapOf(picked['settings']),
        };
      } else {
        merged.remove('settings');
      }
      await store.importBundle(merged);
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _stringMapOf(Object? raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
}

/// Transport or protocol error, already translated into a user-facing message.
class WebDavSyncException implements Exception {
  const WebDavSyncException(this.message, {this.isNotFound = false});

  final String message;
  final bool isNotFound;

  @override
  String toString() => message;
}

/// Minimal read/write WebDAV client for backup files and the history snapshot.
///
/// The media mount in [WebDavClient] only speaks `PROPFIND` for listing;
/// backups additionally need `MKCOL`, `PUT` and `GET`. Requests go out with
/// Basic Auth on every call, and every failure becomes [WebDavSyncException]
/// with a message the settings page can print directly.
class WebDavSyncClient {
  factory WebDavSyncClient({
    required WebDavSyncConfig config,
    HttpClient? http,
    Duration timeout = const Duration(seconds: 15),
  }) {
    final uri = config.folderUri;
    if (uri == null) {
      throw const WebDavSyncException('请先填写有效的 WebDAV 服务器地址');
    }
    return WebDavSyncClient._(
      config: config,
      folderUri: uri,
      http: http ?? HttpClient(),
      ownsHttp: http == null,
      timeout: timeout,
    );
  }

  WebDavSyncClient._({
    required this.config,
    required this.folderUri,
    required HttpClient? http,
    required bool ownsHttp,
    required this.timeout,
  })  : _http = http ?? HttpClient(),
        // ignore: prefer_initializing_formals
        _ownsHttp = ownsHttp;

  final WebDavSyncConfig config;
  final Uri folderUri;
  final Duration timeout;
  final HttpClient _http;
  final bool _ownsHttp;

  void close() {
    if (_ownsHttp) _http.close(force: true);
  }

  /// Creates the configured folder (and any missing parents) if needed.
  ///
  /// `MKCOL` returns 405 on a directory that already exists on most servers,
  /// so that response is treated as success; 200/201/204 are likewise fine.
  Future<void> ensureFolder() async {
    final base = config.baseUri!;
    final segments = config.folder
        .trim()
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .map(Uri.encodeComponent)
        .toList();
    var path = '';
    for (final segment in segments) {
      path = '$path$segment/';
      await _send(
        'MKCOL',
        base.resolve(path),
        accept: (code) => code == 200 || code == 201 || code == 204 || code == 405,
        notFoundMessage: '路径不存在（404）',
      );
    }
  }

  /// Lists non-directory files directly inside [folderUri].
  Future<List<WebDavSyncFile>> listFiles() async {
    const body =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:"><d:prop>'
        '<d:displayname/><d:resourcetype/><d:getcontentlength/>'
        '<d:getlastmodified/>'
        '</d:prop></d:propfind>';

    final response = await _request(
      'PROPFIND',
      folderUri,
      body: utf8.encode(body),
      contentType: 'application/xml; charset=utf-8',
      extraHeaders: {'Depth': '1'},
      accept: (code) => code == 207 || code == 200,
    );
    final xml = utf8.decode(response.$2);
    final files = <WebDavSyncFile>[];
    final selfPath = _decodedPath(folderUri.path);
    for (final match in RegExp(
      r'<(?:[A-Za-z0-9._-]+:)?response\b[^>]*>([\s\S]*?)'
      r'</(?:[A-Za-z0-9._-]+:)?response>',
    ).allMatches(xml)) {
      final block = match.group(1) ?? '';
      final href = _leaf(block, 'href');
      if (href == null || href.isEmpty) continue;
      final path = _decodedPath(href);
      if (path == selfPath) continue;
      if (RegExp(r'<(?:[A-Za-z0-9._-]+:)?collection\b').hasMatch(block)) {
        continue;
      }
      final display = _leaf(block, 'displayname');
      final name = (display != null && display.isNotEmpty)
          ? display
          : path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
      if (name.isEmpty) continue;
      files.add(
        WebDavSyncFile(
          name: name,
          size: int.tryParse(_leaf(block, 'getcontentlength') ?? '') ?? 0,
          modified: _parseModified(_leaf(block, 'getlastmodified')),
        ),
      );
    }
    files.sort((a, b) => b.name.compareTo(a.name));
    return files;
  }

  Future<Uint8List> readFile(String name) async {
    final response = await _request(
      'GET',
      _fileUri(name),
      accept: (code) => code == 200 || code == 206,
      notFoundMessage: '远端文件不存在（404）',
    );
    return response.$2;
  }

  Future<void> writeFile(String name, List<int> bytes) async {
    await _send(
      'PUT',
      _fileUri(name),
      body: bytes,
      contentType: 'application/json; charset=utf-8',
      accept: (code) => code >= 200 && code < 300,
      notFoundMessage: '远端路径不存在（404）',
    );
  }

  Future<void> testConnection() async {
    await ensureFolder();
    await listFiles();
  }

  Uri _fileUri(String name) {
    if (name.isEmpty || name.contains('/') || name.contains('\\')) {
      throw const WebDavSyncException('无效的文件名');
    }
    return folderUri.resolve(Uri.encodeComponent(name));
  }

  /// Performs a request and returns the response bytes, translating errors.
  Future<(int, Uint8List)> _request(
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    Map<String, String>? extraHeaders,
    required bool Function(int) accept,
    String notFoundMessage = '路径不存在（404）',
  }) async {
    try {
      final request = await _http.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, config.authHeader);
      if (extraHeaders != null) {
        extraHeaders.forEach((key, value) => request.headers.set(key, value));
      }
      if (body != null) {
        request.contentLength = body.length;
        if (contentType != null) {
          request.headers.contentType = ContentType.parse(contentType);
        }
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final bytes = Uint8List.fromList(
        await response.fold<List<int>>(
          <int>[],
          (prev, chunk) => prev..addAll(chunk),
        ),
      );
      _checkStatus(
        response.statusCode,
        accept: accept,
        notFoundMessage: notFoundMessage,
      );
      return (response.statusCode, bytes);
    } on WebDavSyncException {
      rethrow;
    } on Object catch (e) {
      throw WebDavSyncException('连不上 WebDAV 服务器（$e）');
    }
  }

  Future<void> _send(
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    Map<String, String>? extraHeaders,
    required bool Function(int) accept,
    String notFoundMessage = '路径不存在（404）',
  }) async {
    await _request(
      method,
      uri,
      body: body,
      contentType: contentType,
      extraHeaders: extraHeaders,
      accept: accept,
      notFoundMessage: notFoundMessage,
    );
  }

  static void _checkStatus(
    int code, {
    required bool Function(int) accept,
    required String notFoundMessage,
  }) {
    if (accept(code)) return;
    switch (code) {
      case 401:
        throw const WebDavSyncException('账号或密码不对');
      case 403:
        throw const WebDavSyncException('服务器拒绝了这个账号（403）');
      case 404:
        throw WebDavSyncException(notFoundMessage, isNotFound: true);
      case 409:
      case 423:
        throw WebDavSyncException('无法创建或写入远端目录（$code）');
      default:
        if (code >= 500) {
          throw WebDavSyncException('WebDAV 服务器出错（$code）');
        }
        throw WebDavSyncException('WebDAV 服务器返回 $code');
    }
  }

  static DateTime? _parseModified(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    try {
      return HttpDate.parse(raw);
    } on FormatException {
      return null;
    }
  }

  static String _decodedPath(String href) {
    var path = href;
    if (!path.startsWith('/')) path = '/$path';
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return Uri.decodeFull(path);
  }

  static String? _leaf(String body, String name) {
    final match = RegExp(
      '<(?:[A-Za-z0-9._-]+:)?$name\\b[^>]*>([\\s\\S]*?)'
      '</(?:[A-Za-z0-9._-]+:)?$name>',
    ).firstMatch(body);
    if (match == null) return null;
    return _unescape(match.group(1) ?? '').trim();
  }

  static String _unescape(String value) => value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}
