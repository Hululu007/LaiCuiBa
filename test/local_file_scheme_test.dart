import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/services/config_fetcher.dart';
import 'package:lai_cui_ba/services/local_file_scheme.dart';
import 'package:lai_cui_ba/services/local_script_store.dart';

void main() {
  group('LocalFileScheme', () {
    test('round-trips a scheme and a path', () {
      final address = LocalFileScheme.address(
        LocalFileScheme.live,
        r'C:\data\live_local\abc.txt',
      );

      expect(address, startsWith('livefile:'));
      expect(LocalFileScheme.schemeOf(address), 'livefile');
      expect(LocalFileScheme.pathOf(address), r'C:\data\live_local\abc.txt');
      expect(LocalFileScheme.isLocal(address), isTrue);
    });

    test('a remote url is not a local address', () {
      expect(LocalFileScheme.schemeOf('https://example.com/a.m3u'), isNull);
      expect(LocalFileScheme.pathOf('https://example.com/a.m3u'), isNull);
      expect(LocalFileScheme.isLocal('https://example.com/a.m3u'), isFalse);
    });

    test('a windows path is not a local address until it carries a scheme', () {
      // `C:` is a drive letter, not a scheme: without the prefix the string
      // must not be mistaken for one of ours.
      expect(LocalFileScheme.schemeOf(r'C:\data\a.txt'), isNull);
      expect(LocalFileScheme.isLocal(r'C:\data\a.txt'), isFalse);
    });

    test('the scheme is matched case-insensitively', () {
      expect(LocalFileScheme.schemeOf('LIVEFILE:C:/a.txt'), 'livefile');
      expect(LocalFileScheme.pathOf('LIVEFILE:C:/a.txt'), 'C:/a.txt');
    });

    test('an empty or colonless address has no scheme', () {
      expect(LocalFileScheme.schemeOf(''), isNull);
      expect(LocalFileScheme.schemeOf('   '), isNull);
      expect(LocalFileScheme.schemeOf(':leading'), isNull);
    });

    group('isLegacyLocalPath', () {
      test('a bare path that exists counts as local', () {
        expect(
          LocalFileScheme.isLegacyLocalPath(
            r'C:\data\a.txt',
            exists: (path) => path == r'C:\data\a.txt',
          ),
          isTrue,
        );
      });

      test('a bare path that does not exist is not local', () {
        expect(
          LocalFileScheme.isLegacyLocalPath(
            r'C:\data\gone.txt',
            exists: (_) => false,
          ),
          isFalse,
        );
      });

      test('a remote url is never a bare local path', () {
        expect(
          LocalFileScheme.isLegacyLocalPath(
            'https://example.com/a.m3u',
            exists: (_) => true,
          ),
          isFalse,
        );
      });

      test('an address that already carries a scheme is not a bare path', () {
        expect(
          LocalFileScheme.isLegacyLocalPath(
            'livefile:C:/data/a.txt',
            exists: (_) => true,
          ),
          isFalse,
        );
      });

      test('a url scheme other than http is not a bare path', () {
        expect(
          LocalFileScheme.isLegacyLocalPath(
            'file:///C:/data/a.txt',
            exists: (_) => true,
          ),
          isFalse,
        );
      });
    });
  });

  group('stageLiveList', () {
    late Directory temp;
    late Directory liveDir;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('lcb_live_local_test_');
      liveDir = Directory('${temp.path}${Platform.pathSeparator}live_local');
    });

    tearDown(() async {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Future<File> writeList(String name, String body) =>
        File('${temp.path}${Platform.pathSeparator}$name')
            .writeAsBytes(body.codeUnits);

    test('copies a list into live_local and addresses it with livefile:',
        () async {
      final original = await writeList('list.txt', '#EXTM3U\n#EXTINF:-1,A\na\n');

      final staged = await stageLiveList(original.path, directory: liveDir);

      expect(staged.copied, isTrue);
      expect(staged.path, startsWith('livefile:'));
      final path = LocalFileScheme.pathOf(staged.path)!;
      expect(p.dirname(path), liveDir.path);
      expect(p.basename(path), endsWith('.txt'));
      expect(File(path).readAsStringSync(), '#EXTM3U\n#EXTINF:-1,A\na\n');
    });

    test('the copy is named after the content, so the same list is one file',
        () async {
      final first = await writeList('a.txt', 'same body\n');
      final second = await writeList('b.txt', 'same body\n');

      final one = await stageLiveList(first.path, directory: liveDir);
      final two = await stageLiveList(second.path, directory: liveDir);

      expect(one.path, two.path);
      expect(liveDir.listSync().length, 1);
    });

    test('re-staging the same list is a no-op', () async {
      final original = await writeList('list.txt', 'body\n');

      final first = await stageLiveList(original.path, directory: liveDir);
      final second = await stageLiveList(original.path, directory: liveDir);

      expect(first.copied, isTrue);
      expect(second.copied, isFalse);
      expect(second.path, first.path);
    });

    test('a list that changed gets its own file', () async {
      final original = await writeList('list.txt', 'one\n');
      final first = await stageLiveList(original.path, directory: liveDir);
      await original.writeAsString('two\n');
      final second = await stageLiveList(original.path, directory: liveDir);

      expect(second.copied, isTrue);
      expect(second.path, isNot(first.path));
      expect(liveDir.listSync().length, 2);
    });

    test('a missing file is left untouched', () async {
      final missing = '${temp.path}${Platform.pathSeparator}gone.txt';

      final staged = await stageLiveList(missing, directory: liveDir);

      expect(staged.copied, isFalse);
      expect(staged.path, missing);
    });
  });

  // The end-to-end shape of the fix: the import side writes a scheme, the
  // reading side acts on it. Before the scheme existed the importer stored a
  // bare path and the reader only accepted http/https, so an imported list was
  // counted at import time and then never loaded.
  group('读取端按前缀分流', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('lcb_scheme_e2e_');
    });

    tearDown(() async {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Future<File> write(String name, String body) => File(
          '${temp.path}${Platform.pathSeparator}$name',
        ).writeAsBytes(utf8.encode(body));

    test('fetchPlainText reads a livefile: address off disk', () async {
      final file = await write('list.txt', '#EXTM3U\n#EXTINF:-1,A\nhttp://a/1\n');
      final address = LocalFileScheme.address(LocalFileScheme.live, file.path);

      final result = await fetchPlainText(address);

      expect(result.error, isNull);
      expect(result.text, contains('#EXTINF:-1,A'));
      expect(result.latencyMs, 0);
    });

    test('fetchPlainText still reads a legacy bare path', () async {
      final file = await write('legacy.txt', 'http://a/1\nhttp://a/2\n');

      final result = await fetchPlainText(file.path);

      expect(result.error, isNull);
      expect(result.text, contains('http://a/2'));
    });

    test('fetchPlainText reports a missing local file instead of hanging',
        () async {
      final address = LocalFileScheme.address(
        LocalFileScheme.live,
        '${temp.path}${Platform.pathSeparator}gone.txt',
      );

      final result = await fetchPlainText(address);

      expect(result.text, isNull);
      expect(result.error, contains('读不到本地文件'));
    });

    test('fetchConfig reads a configfile: address off disk', () async {
      final file = await write(
        'tvbox.json',
        jsonEncode({
          'sites': [
            {'key': 'a', 'name': 'A 站', 'type': 3, 'api': 'https://a/api.php'},
          ],
        }),
      );
      final address = LocalFileScheme.address(LocalFileScheme.config, file.path);

      final result = await fetchConfig(address);

      expect(result.error, isNull);
      expect(result.sites.map((site) => site.name), ['A 站']);
    });

    test('fetchConfig still reads a legacy bare config path', () async {
      final file = await write(
        'legacy.json',
        jsonEncode({
          'sites': [
            {'key': 'b', 'name': 'B 站', 'type': 3, 'api': 'https://b/api.php'},
          ],
        }),
      );

      final result = await fetchConfig(file.path);

      expect(result.error, isNull);
      expect(result.sites.map((site) => site.name), ['B 站']);
    });

    test('a remote address is not read off disk', () async {
      // Nothing local matches this address, so the reader must fall through to
      // the network path rather than treat the string as a path.
      final result = await fetchPlainText(
        'https://example.invalid/a.m3u',
        timeout: const Duration(milliseconds: 200),
      );

      expect(result.text, isNull);
      expect(result.error, isNotNull);
    });
  });
}
