import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/local_file_scheme.dart';
import 'package:lai_cui_ba/services/local_script_store.dart'
    show appDataDirectoryOverride;
import 'package:lai_cui_ba/services/store.dart';

/// The sweep that removes the local copies no source points at any more.
///
/// A copy ends up unreferenced in two ways: its source was deleted, or the
/// same source was imported again after its file changed. Nothing reads those
/// afterwards, so they only take up space.
void main() {
  late Directory temp;

  // Names the app itself gives its content-addressed copies.
  const hashA = '0123456789abcdef0123456789abcdef';
  const hashB = 'fedcba9876543210fedcba9876543210';

  setUp(() {
    temp = Directory.systemTemp.createTempSync('lcb_prune_test_');
    appDataDirectoryOverride = temp;
  });

  tearDown(() {
    appDataDirectoryOverride = null;
    if (temp.existsSync()) {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows occasionally holds a handle for a moment; %TEMP% is fine.
      }
    }
  });

  String inTemp(String relative) =>
      '${temp.path}${Platform.pathSeparator}'
      '${relative.replaceAll('/', Platform.pathSeparator)}';

  File writeFile(String relative, String body) {
    final file = File(inTemp(relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(body);
    return file;
  }

  test('被引用的副本留着', () async {
    final script = writeFile('py_local/$hashA/spider.py', 'x = 1\n');
    final list = writeFile('live_local/$hashB.txt', 'http://a/1\n');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn([
      SourceInfo(
        id: 'py-1',
        type: 'py',
        name: '源',
        url: LocalFileScheme.address(LocalFileScheme.py, script.path),
      ),
      SourceInfo(
        id: 'live-1',
        type: 'live',
        name: '列表',
        url: LocalFileScheme.address(LocalFileScheme.live, list.path),
      ),
    ]);

    expect(removed, 0);
    expect(script.existsSync(), isTrue);
    expect(list.existsSync(), isTrue);
  });

  test('没人引用的副本删掉', () async {
    final orphan = writeFile('py_local/$hashA/spider.py', 'x = 1\n');
    final orphanList = writeFile('live_local/$hashB.txt', 'http://a/1\n');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn([
      const SourceInfo(
        id: 'other',
        type: 'tvbox',
        name: '远端',
        url: 'https://example.com/c.json',
      ),
    ]);

    expect(removed, 2);
    expect(orphan.existsSync(), isFalse);
    expect(orphanList.existsSync(), isFalse);
  });

  test('源被删掉之后它的副本跟着清掉', () async {
    final script = writeFile('py_local/$hashA/spider.py', 'x = 1\n');
    expect(script.existsSync(), isTrue);

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn(const []);

    expect(removed, 1);
    expect(script.existsSync(), isFalse);
  });

  test('包目录里还有一个文件被引用，整个包都留着', () async {
    final config = writeFile('imported/包名/tvbox/tvbox.json', '{}');
    final extra = writeFile('imported/包名/lib/helper.js', '// x');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn([
      SourceInfo(
        id: 'cfg-1',
        type: 'tvbox',
        name: '配置',
        url: LocalFileScheme.address(LocalFileScheme.config, config.path),
      ),
    ]);

    expect(removed, 0);
    expect(config.existsSync(), isTrue);
    expect(extra.existsSync(), isTrue);
  });

  test('站点 api 指向包里的本地文件时，整个包都留着', () async {
    // 配置本身已经不在了，但还有一个站点的 api 指着包里的 js——
    // 那个文件还被用着，整个包就不能删。
    final helper = writeFile('imported/另一个包/lib/helper.js', '// x');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn([
      SourceInfo(
        id: 'cfg-2',
        type: 'tvbox',
        name: '配置',
        url: 'https://example.com/c.json',
        sites: [
          SiteInfo(key: 'a', name: 'A', api: helper.path),
        ],
      ),
    ]);

    expect(removed, 0);
    expect(helper.existsSync(), isTrue);
  });

  test('远程下载缓存不在这轮清理范围内', () async {
    // `pysrc/` 是运行时给远程源下载的缓存，它有自己的过期规则，
    // 不能因为「没有源记录直接指向」就被删掉。
    final cache = writeFile('pysrc/deadbeef.js', '// cache');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn(const []);

    expect(removed, 0);
    expect(cache.existsSync(), isTrue);
  });

  test('不是内容寻址命名的条目不动', () async {
    // 保险：只清理这个 App 自己按内容寻址命名的条目。
    final stray = writeFile('py_local/不是哈希/spider.py', 'x = 1\n');

    final removed = await AppStore.pruneUnreferencedLocalCopiesIn(const []);

    expect(removed, 0);
    expect(stray.existsSync(), isTrue);
  });
}
