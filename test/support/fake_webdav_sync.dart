import 'dart:convert';
import 'dart:io';

/// In-memory WebDAV server implementing MKCOL / PUT / GET / PROPFIND / DELETE.
///
/// Used to judge the sync client on real request bytes rather than mocks, the
/// same approach as [FakeWebDav] in `fake_webdav.dart`.
class FakeWebDavSync {
  FakeWebDavSync._(this._server, this.username, this.password);

  final HttpServer _server;
  final String username;
  final String password;

  /// Decoded path -> file bytes. Directories are derived from these paths plus
  /// [directories], so MKCOL has an observable effect.
  final Map<String, List<int>> files = {};
  final Set<String> directories = {'/', '/dav/'};
  final List<String> requests = [];

  /// Force the next request to return a given status (for error mapping tests).
  int? statusOverride;

  static Future<FakeWebDavSync> start({
    String username = 'lxy',
    String password = 'secret',
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeWebDavSync._(server, username, password);
    server.listen(fake._handle);
    return fake;
  }

  String get url => 'http://127.0.0.1:${_server.port}/dav/';

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final path = Uri.decodeFull(request.uri.path);
    requests.add('${request.method} $path');
    if (statusOverride != null) {
      request.response.statusCode = statusOverride!;
      await request.response.close();
      return;
    }
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Basic ${base64Encode(utf8.encode('$username:$password'))}') {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }
    final dir = _dirOf(path);
    switch (request.method) {
      case 'MKCOL':
        // A missing parent is a conflict, just like a real server.
        if (!directories.contains(_parentOf(dir))) {
          request.response.statusCode = HttpStatus.conflict;
        } else if (directories.contains(dir)) {
          request.response.statusCode = 405;
        } else {
          directories.add(dir);
          request.response.statusCode = HttpStatus.created;
        }
        await request.response.close();
      case 'PUT':
        if (!directories.contains(dir)) {
          request.response.statusCode = HttpStatus.conflict;
        } else {
          final bytes = await request.fold<List<int>>(
            <int>[],
            (prev, chunk) => prev..addAll(chunk),
          );
          files[path] = bytes;
          request.response.statusCode = HttpStatus.created;
        }
        await request.response.close();
      case 'GET':
        final bytes = files[path];
        if (bytes == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.add(bytes);
        }
        await request.response.close();
      case 'PROPFIND':
        if (!directories.contains(dir)) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        request.response.statusCode = 207;
        request.response.headers.contentType = ContentType(
          'application',
          'xml',
          charset: 'utf-8',
        );
        request.response.write(_multistatus(dir));
        await request.response.close();
      case 'DELETE':
        files.remove(path);
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      default:
        request.response.statusCode = HttpStatus.methodNotAllowed;
        await request.response.close();
    }
  }

  String _multistatus(String dir) {
    final buffer = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:multistatus xmlns:d="DAV:">',
    );
    buffer.write(_response(dir, isDir: true));
    for (final sub in directories) {
      if (sub != dir && _parentOf(sub) == dir) {
        buffer.write(_response(sub, isDir: true));
      }
    }
    for (final entry in files.entries) {
      if (_dirOf(entry.key) == dir) {
        buffer.write(
          _response(
            entry.key,
            isDir: false,
            size: entry.value.length,
            name: _nameOf(entry.key),
          ),
        );
      }
    }
    buffer.write('</d:multistatus>');
    return buffer.toString();
  }

  String _response(
    String path, {
    required bool isDir,
    int size = 0,
    String? name,
  }) {
    final encoded = path
        .split('/')
        .map((s) => s.isEmpty ? s : Uri.encodeComponent(s))
        .join('/');
    final type = isDir
        ? '<d:resourcetype><d:collection/></d:resourcetype>'
        : '<d:resourcetype/>';
    final display = name == null ? '' : '<d:displayname>$name</d:displayname>';
    return '<d:response>'
        '<d:href>$encoded</d:href>'
        '<d:propstat><d:prop>'
        '$display$type'
        '<d:getcontentlength>$size</d:getcontentlength>'
        '<d:getlastmodified>Mon, 01 Jan 2024 00:00:00 GMT</d:getlastmodified>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
        '</d:response>';
  }

  static String _dirOf(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? '/' : path.substring(0, slash + 1);
  }

  static String _parentOf(String dir) {
    if (dir == '/') return '/';
    final trimmed = dir.endsWith('/') ? dir.substring(0, dir.length - 1) : dir;
    final slash = trimmed.lastIndexOf('/');
    return slash <= 0 ? '/' : trimmed.substring(0, slash + 1);
  }

  static String _nameOf(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? path : path.substring(slash + 1);
  }
}
