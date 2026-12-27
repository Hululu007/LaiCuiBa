import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/services/cat_bundle.dart';
import 'package:lai_cui_ba/services/script_runtime.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lcb-cat-local-');
  });

  tearDown(() {
    if (root.existsSync()) {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold a handle briefly; %TEMP% is fine.
      }
    }
  });

  test('a staged file:// bundle is recognised without a network address', () {
    final index = File(p.join(root.path, 'index.js'))
      ..writeAsStringSync('var a={meta:{key:"a",name:"A",type:3},api:"x"};');
    final url = Uri.file(index.path).toString();

    expect(isCatBundleAddress(url), isTrue);
  });

  test('CatBundle loads a local bundle and parses its sites offline', () async {
    final bundle = Directory(p.join(root.path, '猫源'))..createSync();
    final index = File(p.join(bundle.path, 'index.js'))
      ..writeAsStringSync(
        'var a={meta:{key:"duoduo",name:"D",type:3},api:"x"};',
      );
    File(p.join(bundle.path, 'index.config.js')).writeAsStringSync('({})');
    final cache = Directory(p.join(root.path, 'unused-cache'))..createSync();

    final bundleResult = await CatBundle(rootDir: cache).ensure(
      Uri.file(index.path).toString(),
    );
    expect(bundleResult.ok, isTrue);
    expect(bundleResult.note, '本地猫源包');
    expect(p.normalize(bundleResult.dir), p.normalize(bundle.path));
    expect(cache.listSync(), isEmpty); // nothing downloaded into the cache

    final sites = await CatBundle(rootDir: cache).resolveSites(
      Uri.file(index.path).toString(),
    );
    expect(sites.ok, isTrue);
    expect(sites.sites.single.key, 'nodejs_duoduo');
  });

  test('a missing local index.js reports instead of fetching', () async {
    final cache = Directory(p.join(root.path, 'unused-cache'))..createSync();
    final url = Uri.file(p.join(root.path, 'index.js')).toString();

    final result = await CatBundle(rootDir: cache).ensure(url);

    expect(result.ok, isFalse);
    expect(result.error, contains('本地猫源包缺少 index.js'));
  });

  test('a proxy error page is not mistaken for a checksum', () async {
    // A dead mirror answers 200 with its own HTML page. Without the 32-hex
    // check that body is taken for the checksum and the failure surfaces as
    // "checksum mismatch", which points at the wrong culprit.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.write('<html>gateway error</html>');
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final result = await CatBundle(rootDir: root)
        .ensure('http://127.0.0.1:${server.port}/demo/index.js.md5');

    expect(result.ok, isFalse);
    expect(result.error, contains('不是 md5'));
  });

  test('a failing candidate falls through to the next one', () async {
    const js = 'var a={meta:{key:"a",name:"A",type:3},api:"x"};';
    final jsBytes = utf8.encode(js);
    final md5 = crypto.md5.convert(jsBytes).toString();

    Future<HttpServer> serve({required bool broken}) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (broken) {
          req.response.statusCode = 500;
        } else if (req.uri.path.endsWith('.md5')) {
          req.response.write(md5);
        } else {
          req.response.add(jsBytes);
        }
        await req.response.close();
      });
      addTearDown(() async => server.close());
      return server;
    }

    final bad = await serve(broken: true);
    final good = await serve(broken: false);

    // Two candidates, the first one refusing: the bundle must still land, which
    // is the whole point of trying mirrors before the original address.
    final bundle = CatBundle(
      rootDir: root,
      candidates: (url) {
        final path = Uri.parse(url).path;
        return [
          'http://127.0.0.1:${bad.port}$path',
          'http://127.0.0.1:${good.port}$path',
        ];
      },
    );
    final result = await bundle.ensure(
      'https://example.invalid/demo/index.js.md5',
    );

    expect(result.ok, isTrue, reason: result.error);
    expect(
      parseCatSites(File(p.join(result.dir, 'index.js')).readAsStringSync()),
      hasLength(1),
    );
  });

  test('a remote http subscription still downloads and md5-verifies', () async {
    // Non-GitHub addresses must be fetched exactly once, never sent through a
    // public mirror. This guards the mirror-retry change in _fetchBytes.
    const js = 'var a={meta:{key:"a",name:"A",type:3},api:"x"};';
    final jsBytes = utf8.encode(js);
    final md5 = crypto.md5.convert(jsBytes).toString();
    var jsHits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/index.js.md5') {
        req.response.write(md5);
      } else if (req.uri.path == '/index.js') {
        jsHits++;
        req.response.add(jsBytes);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final url = 'http://127.0.0.1:${server.port}/index.js.md5';
    final result = await CatBundle(rootDir: root).ensure(url);

    expect(result.ok, isTrue, reason: result.error);
    expect(jsHits, 1);
    expect(
      parseCatSites(File(p.join(result.dir, 'index.js')).readAsStringSync())
          .single.key,
      'nodejs_a',
    );
  });

  test('a bundle above 16 MiB still downloads under the 32 MiB cap', () async {
    const chunks = 17;
    final chunk = Uint8List(1024 * 1024)..fillRange(0, 1024 * 1024, 0x20);
    final collector = _DigestCollector();
    final hash = crypto.md5.startChunkedConversion(collector);
    for (var i = 0; i < chunks; i++) {
      hash.add(chunk);
    }
    hash.close();
    final md5 = collector.value.toString();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/index.js.md5') {
        req.response.write(md5);
      } else if (req.uri.path == '/index.js') {
        for (var i = 0; i < chunks; i++) {
          req.response.add(chunk);
        }
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final url = 'http://127.0.0.1:${server.port}/index.js.md5';
    final result = await CatBundle(rootDir: root).ensure(url);

    expect(result.ok, isTrue, reason: result.error);
    expect(
      File(p.join(result.dir, 'index.js')).lengthSync(),
      chunks * 1024 * 1024,
    );
  });

  test('a bundle above 32 MiB is rejected with the limit in the error', () async {
    final chunk = Uint8List(1024 * 1024)..fillRange(0, 1024 * 1024, 0x20);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/index.js.md5') {
        req.response.write('0' * 32);
      } else if (req.uri.path == '/index.js') {
        for (var i = 0; i < 33; i++) {
          req.response.add(chunk);
        }
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final result = await CatBundle(rootDir: root).ensure(
      'http://127.0.0.1:${server.port}/index.js.md5',
    );

    expect(result.ok, isFalse);
    expect(result.error, '内容超过 32 MB');
  });

  test('a bundle directory is named after its index.js URL, not its bytes',
      () async {
    // Same rule as the original app: `cat/<md5(base + '/index.js')>/`.
    const js = 'var a={meta:{key:"a",name:"A",type:3},api:"x"};';
    final jsBytes = utf8.encode(js);
    final md5 = crypto.md5.convert(jsBytes).toString();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path.endsWith('.md5')) {
        req.response.write(md5);
      } else {
        req.response.add(jsBytes);
      }
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final base = 'http://127.0.0.1:${server.port}/douer';
    final result = await CatBundle(rootDir: root).ensure('$base/index.js.md5');

    expect(result.ok, isTrue, reason: result.error);
    final wantId = crypto.md5.convert(utf8.encode('$base/index.js')).toString();
    expect(p.basename(result.dir), wantId);
    expect(wantId, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(File(p.join(result.dir, 'index.js.md5')).readAsStringSync().trim(),
        md5);
  });

  test('a pre-md5 cache directory is renamed instead of downloaded again',
      () async {
    const js = 'var a={meta:{key:"a",name:"A",type:3},api:"x"};';
    final jsBytes = utf8.encode(js);
    final md5 = crypto.md5.convert(jsBytes).toString();
    var jsHits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path.endsWith('.md5')) {
        req.response.write(md5);
      } else if (req.uri.path.endsWith('/index.js')) {
        jsHits++;
        req.response.add(jsBytes);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    addTearDown(() async => server.close());

    final base = 'http://127.0.0.1:${server.port}/douer';
    // The 8-hex FNV folder the previous version wrote.
    final legacyId = _fnv1a(base);
    final legacy = Directory(p.join(root.path, legacyId))
      ..createSync(recursive: true);
    File(p.join(legacy.path, 'index.js')).writeAsBytesSync(jsBytes);

    final result = await CatBundle(rootDir: root).ensure('$base/index.js.md5');

    expect(result.ok, isTrue, reason: result.error);
    expect(jsHits, 0, reason: 'a renamed cache copy needs no download');
    expect(p.basename(result.dir),
        crypto.md5.convert(utf8.encode('$base/index.js')).toString());
    expect(legacy.existsSync(), isFalse);
  });

  group('cat bundle cache migration at launch', () {
    const base = 'https://example.invalid/douer';
    String md5Id(String b) => crypto.md5.convert(utf8.encode('$b/index.js')).toString();

    test('a legacy folder is adopted before its source is ever opened', () {
      final legacy = Directory(p.join(root.path, _fnv1a(base)))
        ..createSync(recursive: true);
      File(p.join(legacy.path, 'index.js')).writeAsStringSync('// cached');
      File(p.join(legacy.path, 'index.config.js')).writeAsStringSync('({})');
      Directory(p.join(legacy.path, 'data')).createSync();
      File(p.join(legacy.path, 'data', 'keep.txt')).writeAsStringSync('x');

      final moved = CatBundle.migrateLegacyDirs(root, ['$base/index.js.md5']);

      expect(moved, 1);
      final current = Directory(p.join(root.path, md5Id(base)));
      expect(current.existsSync(), isTrue);
      expect(File(p.join(current.path, 'index.js')).readAsStringSync(),
          '// cached');
      expect(File(p.join(current.path, 'data', 'keep.txt')).existsSync(),
          isTrue);
      expect(legacy.existsSync(), isFalse);
    });

    test('both address shapes point at the same folder and repeat runs no-op',
        () {
      final legacy = Directory(p.join(root.path, _fnv1a(base)))
        ..createSync(recursive: true);
      File(p.join(legacy.path, 'index.js')).writeAsStringSync('// cached');
      const addresses = ['$base/index.js.md5', '$base/index.js'];

      expect(CatBundle.migrateLegacyDirs(root, addresses), 1);
      expect(CatBundle.migrateLegacyDirs(root, addresses), 0);
      expect(Directory(p.join(root.path, md5Id(base))).existsSync(), isTrue);
    });

    test('a legacy folder superseded by a current one is removed', () {
      final current = Directory(p.join(root.path, md5Id(base)))
        ..createSync(recursive: true);
      File(p.join(current.path, 'index.js')).writeAsStringSync('// new');
      final legacy = Directory(p.join(root.path, _fnv1a(base)))
        ..createSync(recursive: true);
      File(p.join(legacy.path, 'index.js')).writeAsStringSync('// old');

      expect(CatBundle.migrateLegacyDirs(root, ['$base/index.js']), 1);
      expect(current.existsSync(), isTrue);
      expect(legacy.existsSync(), isFalse);
      expect(File(p.join(current.path, 'index.js')).readAsStringSync(), '// new');
    });

    test('an empty legacy folder goes, an unmatched non-empty one stays', () {
      final empty = Directory(p.join(root.path, _fnv1a('$base/empty')))
        ..createSync(recursive: true);
      final orphan = Directory(p.join(root.path, _fnv1a('$base/orphan')))
        ..createSync(recursive: true);
      File(p.join(orphan.path, 'index.js')).writeAsStringSync('// still here');

      expect(CatBundle.migrateLegacyDirs(root, const []), 1);
      expect(empty.existsSync(), isFalse);
      expect(orphan.existsSync(), isTrue);
    });

    test('current folders and unrelated entries are left alone', () {
      final current = Directory(p.join(root.path, md5Id(base)))
        ..createSync(recursive: true);
      File(p.join(current.path, 'index.js')).writeAsStringSync('// cached');
      final unrelated = Directory(p.join(root.path, 'native_crashes'))
        ..createSync(recursive: true);
      File(p.join(unrelated.path, 'dummy.txt')).writeAsStringSync('x');

      expect(CatBundle.migrateLegacyDirs(root, ['$base/index.js.md5']), 0);
      expect(File(p.join(current.path, 'index.js')).readAsStringSync(),
          '// cached');
      expect(File(p.join(unrelated.path, 'dummy.txt')).existsSync(), isTrue);
    });

    test('stale .tmp download folders are swept, fresh ones are kept', () {
      final bundle = Directory(p.join(root.path, md5Id(base)))
        ..createSync(recursive: true);
      File(p.join(bundle.path, 'index.js')).writeAsStringSync('// cached');
      final staleStamp = DateTime.now()
          .subtract(const Duration(hours: 2))
          .millisecondsSinceEpoch;
      final stale = Directory(p.join(bundle.path, '.tmp-$staleStamp'))
        ..createSync(recursive: true);
      File(p.join(stale.path, 'index.js')).writeAsStringSync('// half');
      final freshStamp = DateTime.now().millisecondsSinceEpoch;
      final fresh = Directory(p.join(bundle.path, '.tmp-$freshStamp'))
        ..createSync(recursive: true);
      File(p.join(fresh.path, 'index.js')).writeAsStringSync('// in progress');

      expect(CatBundle.migrateLegacyDirs(root, const []), 1);
      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(File(p.join(fresh.path, 'index.js')).existsSync(), isTrue);
    });
  });
}

/// The pre-md5 directory hash, kept here so the migration can be tested
/// without exposing it from production code.
String _fnv1a(String value) {
  var hash = 0x811c9dc5;
  for (final b in utf8.encode(value)) {
    hash ^= b;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

class _DigestCollector implements Sink<crypto.Digest> {
  crypto.Digest? _value;

  crypto.Digest get value => _value!;

  @override
  void add(crypto.Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
