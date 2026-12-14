import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/jar_stager.dart';
import 'package:path/path.dart' as p;

/// Stands in for the guest's filesystem and `adb`, so the delivery recipe
/// (`mkdir` -> `chown`/`chmod` -> `push` -> `chown`/`chmod 400` -> `stat`) is
/// exercised without an emulator.
class _FakeAdb {
  _FakeAdb();

  final int appUid = 10135;
  final Map<String, _Entry> fs = {};
  final List<String> pushes = [];
  final List<String> log = [];

  /// Simulates a `chown` that silently does not take, which is what leaves a
  /// jar readable-by-nobody and turns into "class not found" much later.
  bool dropChown = false;

  /// Simulates a truncated `adb push`.
  bool truncatePush = false;

  /// Simulates the guest going away between the push and the listing, which is
  /// how a best-effort cleanup has to behave: the delivery still succeeded.
  bool failListing = false;

  Future<String> run(List<String> args) async {
    log.add(args.join(' '));
    if (args.first == 'push') {
      final local = File(args[1]);
      final size = local.lengthSync();
      fs[args[2]] = _Entry(
        size: truncatePush ? size - 1 : size,
        uid: 0,
        mode: 0x1a4,
      );
      pushes.add(args[2]);
      return '1 file pushed.';
    }
    final out = StringBuffer();
    for (final part in args[1].split(';')) {
      final text = _exec(part.trim());
      if (text != null) out.writeln(text);
    }
    return out.toString();
  }

  String? _exec(String cmd) {
    if (cmd.startsWith('mkdir -p ')) {
      fs.putIfAbsent(_unquote(cmd.substring(9)), () => _Entry.dir());
      return null;
    }
    if (cmd.startsWith('chown ')) {
      final rest = cmd.substring(6).split(' ');
      final target = _unquote(rest.sublist(1).join(' '));
      final entry = fs[target];
      if (entry != null && !dropChown) {
        entry.uid = int.parse(rest.first.split(':').first);
      }
      return null;
    }
    if (cmd.startsWith('chmod ')) {
      final rest = cmd.substring(6).split(' ');
      final entry = fs[_unquote(rest.sublist(1).join(' '))];
      if (entry != null) entry.mode = int.parse(rest.first, radix: 8);
      return null;
    }
    if (cmd.startsWith('ls ')) {
      if (failListing) throw StateError('adb 掉线了');
      final dir = _unquote(cmd.substring(3).split(' 2>/dev/null').first);
      final prefix = '$dir/';
      return fs.keys
          .where((k) =>
              k.startsWith(prefix) && !k.substring(prefix.length).contains('/'))
          .map((k) => k.substring(prefix.length))
          .join('\n');
    }
    if (cmd.startsWith('rm -f ')) {
      for (final path in _quoted(cmd.substring(6))) {
        fs.remove(path);
      }
      return null;
    }
    if (cmd.startsWith("stat -c '%s %u' ")) {
      final entry = fs[_target(cmd)];
      return entry == null ? 'MISSING' : '${entry.size} ${entry.uid}';
    }
    if (cmd.startsWith('stat -c %s ')) {
      final entry = fs[_target(cmd)];
      return entry == null ? 'MISSING' : '${entry.size}';
    }
    if (cmd.startsWith('stat -c %u ')) {
      final path = _target(cmd);
      if (path.endsWith('/files')) return '$appUid';
      final entry = fs[path];
      return entry == null ? '0' : '${entry.uid}';
    }
    throw StateError('fake adb does not understand: $cmd');
  }

  /// The path argument of a `stat ... || echo X` command: the last quoted
  /// segment before the `2>/dev/null` redirect.
  String _target(String cmd) {
    final head = cmd.substring(0, cmd.indexOf('2>/dev/null')).trimRight();
    final close = head.lastIndexOf("'");
    final open = head.lastIndexOf("'", close - 1);
    return _unquote(head.substring(open, close + 1));
  }

  static String _unquote(String value) {
    final text = value.trim();
    if (!text.startsWith("'")) return text;
    return text
        .substring(1, text.length - 1)
        .replaceAll(r"'\''", "'");
  }

  /// Every single-quoted argument in a `rm -f 'a' 'b'` command.
  static List<String> _quoted(String command) {
    final out = <String>[];
    var i = 0;
    while (i < command.length) {
      if (command[i] != "'") {
        i++;
        continue;
      }
      var end = i + 1;
      while (end < command.length && command[end] != "'") {
        end++;
      }
      out.add(_unquote(command.substring(i, end + 1)));
      i = end + 1;
    }
    return out;
  }
}

class _Entry {
  _Entry({required this.size, required this.uid, required this.mode});

  _Entry.dir()
      : size = 0,
        uid = 0,
        mode = 0x1c0;

  int size;
  int uid;
  int mode;
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('jar_stager_test');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<File> writeJar(String name, {int bytes = 4096}) async {
    final file = File(p.join(temp.path, name));
    await file.writeAsBytes(List<int>.filled(bytes, 7));
    return file;
  }

  JarStager stagerFor(_FakeAdb adb, {Directory? cache}) => JarStager(
        adb: adb.run,
        cacheDir: cache ?? Directory(p.join(temp.path, 'cache')),
      );

  test('pushes a local jar and leaves it readable only by the host app', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();

    final guest = await stagerFor(adb).stage('file://${jar.path}');

    expect(guest, startsWith('/data/user/0/com.langhuan.tv/files/lcb-jars/'));
    expect(guest, endsWith('.jar'));
    expect(adb.pushes, [guest]);
    expect(adb.fs[guest]!.uid, 10135);
    expect(adb.fs[guest]!.mode, 0x100, reason: 'dex 加载要求 0400');
    expect(adb.fs[guest]!.size, 4096);
  });

  test('a bare absolute path is accepted like the file:// form', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();

    final guest = await stagerFor(adb).stage(jar.path);

    expect(adb.pushes, [guest]);
  });

  test('does not push twice for the same jar', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();
    final stager = stagerFor(adb);

    final first = await stager.stage(jar.path);
    final second = await stager.stage(jar.path);

    expect(second, first);
    expect(adb.pushes, hasLength(1));
  });

  test('a fresh process reuses a jar the guest already holds', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();
    final guest = await stagerFor(adb).stage(jar.path);

    // New instance = empty in-process memo, so the skip has to come from the
    // size check against the guest.
    final again = await stagerFor(adb).stage(jar.path);

    expect(again, guest);
    expect(adb.pushes, hasLength(1));
  });

  test('an edited jar gets a new name and a new push', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();
    final first = await stagerFor(adb).stage(jar.path);

    await jar.writeAsBytes(<int>[...List<int>.filled(4096, 7), 1, 2, 3]);
    final second = await stagerFor(adb).stage(jar.path);

    expect(second, isNot(first));
    expect(adb.pushes, hasLength(2));
  });

  test('a chown that did not take is reported, not assumed', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb()..dropChown = true;

    expect(
      () => stagerFor(adb).stage(jar.path),
      throwsA(
        isA<JarStagerException>().having(
          (e) => e.message,
          'message',
          contains('属主'),
        ),
      ),
    );
  });

  test('a truncated push is reported', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb()..truncatePush = true;

    expect(
      () => stagerFor(adb).stage(jar.path),
      throwsA(
        isA<JarStagerException>().having(
          (e) => e.message,
          'message',
          contains('不完整'),
        ),
      ),
    );
  });

  test('a missing jar names the path it looked for', () async {
    final missing = p.join(temp.path, 'nope.jar');

    expect(
      () => stagerFor(_FakeAdb()).stage(missing),
      throwsA(
        isA<JarStagerException>().having(
          (e) => e.message,
          'message',
          contains(missing),
        ),
      ),
    );
  });

  test('concurrent calls for one jar push it once', () async {
    final jar = await writeJar('spider.jar');
    final adb = _FakeAdb();
    final stager = stagerFor(adb);

    final results = await Future.wait(<Future<String>>[
      stager.stage(jar.path),
      stager.stage(jar.path),
      stager.stage('file://${jar.path}'),
    ]);

    expect(results.toSet(), hasLength(1));
    expect(adb.pushes, hasLength(1));
  });

  group('stale jar cleanup', () {
    test('a re-import does not leave the guest with one copy per import',
        () async {
      final jar = await writeJar('spider.jar');
      final adb = _FakeAdb();
      final first = await stagerFor(adb).stage(jar.path);

      // Re-importing unpacks to a new directory and re-dates the file, so the
      // key changes. A restarted app has an empty memo, so the old copy is no
      // longer claimed by anyone.
      await jar.writeAsBytes(<int>[...List<int>.filled(4096, 7), 1, 2, 3]);
      final second = await stagerFor(adb).stage(jar.path);

      expect(second, isNot(first));
      expect(adb.fs.containsKey(first), isFalse, reason: '旧副本应被清掉');
      expect(adb.fs.containsKey(second), isTrue);
      expect(adb.fs['/data/user/0/com.langhuan.tv/files/lcb-jars'], isNotNull,
          reason: '目录本身不能被清掉');
    });

    test('a jar this session already staged survives a later push', () async {
      final a = await writeJar('a.jar');
      final b = await writeJar('b.jar');
      final adb = _FakeAdb();
      final stager = stagerFor(adb);

      final guestA = await stager.stage(a.path);
      final guestB = await stager.stage(b.path);

      // Two sources are open in the same session; dropping the first one would
      // only force a re-push on the next visit.
      expect(adb.fs.containsKey(guestA), isTrue);
      expect(adb.fs.containsKey(guestB), isTrue);
    });

    test('files that are not jars are left alone', () async {
      final jar = await writeJar('spider.jar');
      final adb = _FakeAdb();
      const stray = '/data/user/0/com.langhuan.tv/files/lcb-jars/notes.txt';
      adb.fs[stray] = _Entry(size: 3, uid: 10135, mode: 0x1a4);

      await stagerFor(adb).stage(jar.path);

      expect(adb.fs.containsKey(stray), isTrue);
    });

    test('a failed cleanup does not fail the delivery', () async {
      final jar = await writeJar('spider.jar');
      final adb = _FakeAdb()..failListing = true;

      final guest = await stagerFor(adb).stage(jar.path);

      expect(adb.fs[guest]!.size, 4096);
    });
  });

  group('remote jars', () {
    late HttpServer server;
    late List<int> payload;
    late int hits;

    setUp(() async {
      payload = List<int>.generate(2048, (i) => i % 251);
      hits = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        hits++;
        request.response
          ..statusCode = 200
          ..headers.contentLength = payload.length
          ..add(payload);
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('is downloaded before it is pushed', () async {
      final adb = _FakeAdb();
      final url = 'http://127.0.0.1:${server.port}/spider.jar';

      final guest = await stagerFor(adb).stage(url);

      expect(adb.pushes, [guest]);
      expect(adb.fs[guest]!.size, payload.length);
      expect(hits, 1);
    });

    test('is not re-downloaded within a day', () async {
      final adb = _FakeAdb();
      final cache = Directory(p.join(temp.path, 'cache'));
      final url = 'http://127.0.0.1:${server.port}/spider.jar';
      await stagerFor(adb, cache: cache).stage(url);
      await server.close(force: true);

      // The server is gone: a second download would fail, a cache hit will not.
      final guest = await stagerFor(adb, cache: cache).stage(url);

      expect(adb.pushes, hasLength(1));
      expect(guest, endsWith('.jar'));
    });

    test('is re-downloaded once the cached copy is stale', () async {
      final adb = _FakeAdb();
      final cache = Directory(p.join(temp.path, 'cache'));
      final url = 'http://127.0.0.1:${server.port}/spider.jar';
      await stagerFor(adb, cache: cache).stage(url);

      final stale = JarStager(
        adb: adb.run,
        cacheDir: cache,
        clock: () => DateTime.now().add(const Duration(days: 2)),
      );
      await stale.stage(url);

      // The push may or may not repeat -- the re-download lands with the same
      // size, and only its mtime differs. What must repeat is the fetch.
      expect(hits, 2);
    });

    test('a declared md5 that does not match is refused', () async {
      final adb = _FakeAdb();
      final url = 'http://127.0.0.1:${server.port}/spider.jar'
          ';md5;00000000000000000000000000000000';

      expect(
        () => stagerFor(adb).stage(url),
        throwsA(
          isA<JarStagerException>().having(
            (e) => e.message,
            'message',
            contains('md5'),
          ),
        ),
      );
      expect(adb.pushes, isEmpty);
    });
  });
}
