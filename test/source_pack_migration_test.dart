import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/local_file_scheme.dart';
import 'package:lai_cui_ba/services/local_script_store.dart'
    show appDataDirectoryOverride;
import 'package:lai_cui_ba/services/source_import.dart';
import 'package:lai_cui_ba/services/source_pack_store.dart' show md5OfFile;
import 'package:lai_cui_ba/services/store.dart';

void main() {
  late Directory temp;

  setUp(() async {
    AppStore.seedSampleUserData = false;
    temp = await Directory.systemTemp.createTemp('lcb_source_pack_test_');
    appDataDirectoryOverride = temp;
  });

  tearDown(() {
    appDataDirectoryOverride = null;
    AppStore.seedSampleUserData = true;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<void> seed(List<SourceInfo> sources) async {
    SharedPreferences.setMockInitialValues({
      'seeded': true,
      'sources': jsonEncode(sources.map((s) => s.toJson()).toList()),
    });
  }

  test('a legacy imported package moves into source_packs/<md5> and records '
      'follow it', () async {
    final pkg = Directory(p.join(temp.path, 'imported', '演示包'));
    Directory(p.join(pkg.path, 'tvbox', 'lib')).createSync(recursive: true);
    final config = File(p.join(pkg.path, 'tvbox', 'tvbox.json'))
      ..writeAsStringSync('{"sites":[]}');
    final jar = File(p.join(pkg.path, 'tvbox', 'spider.jar'))
      ..writeAsStringSync('JAR');
    final helper = File(p.join(pkg.path, 'tvbox', 'lib', 'h.js'))
      ..writeAsStringSync('// helper');
    final catIndex = File(p.join(pkg.path, 'index.js'))
      ..writeAsStringSync('// cat');

    await seed([
      SourceInfo(
        id: 's1',
        type: 'js',
        name: '演示配置',
        url: LocalFileScheme.address(LocalFileScheme.config, config.path),
        spider: 'file://${jar.path}',
        sites: [
          SiteInfo(key: 'k1', name: '站', api: helper.path),
        ],
      ),
      SourceInfo(
        id: 's2',
        type: 'cat',
        name: '演示猫源',
        url: Uri.file(catIndex.path).toString(),
      ),
    ]);

    final store = await AppStore.load();

    final packsRoot = Directory(p.join(temp.path, 'source_packs'));
    final packs = packsRoot.listSync().whereType<Directory>().toList();
    expect(packs, hasLength(1));
    final packed = packs.single;
    expect(p.basename(packed.path), matches(RegExp(r'^[0-9a-f]{32}$')));
    final bundle = File(p.join(packed.path, 'bundle.zip'));
    expect(bundle.existsSync(), isTrue);
    expect(await md5OfFile(bundle), p.basename(packed.path));
    // Extracted files sit beside the archive, and the archive is rooted at
    // the package contents -- not one level up with the package name.
    expect(
      File(p.join(packed.path, 'tvbox', 'tvbox.json')).existsSync(),
      isTrue,
    );
    expect(File(p.join(packed.path, 'index.js')).existsSync(), isTrue);
    final entries = ZipDecoder()
        .decodeBytes(bundle.readAsBytesSync())
        .files
        .map((f) => f.name)
        .toList();
    expect(entries, contains('tvbox/tvbox.json'));
    expect(entries.where((n) => n.startsWith('演示包/')), isEmpty);
    expect(pkg.existsSync(), isFalse);

    final configSource = store.sources.firstWhere((s) => s.id == 's1');
    expect(
      LocalFileScheme.pathOf(configSource.url),
      p.join(packed.path, 'tvbox', 'tvbox.json'),
    );
    expect(
      File(LocalFileScheme.pathOf(configSource.url)!).existsSync(),
      isTrue,
    );
    expect(configSource.spider, startsWith('file://'));
    expect(
      File(configSource.spider.substring('file://'.length)).existsSync(),
      isTrue,
    );
    expect(p.isWithin(packed.path, configSource.sites.single.api), isTrue);
    expect(File(configSource.sites.single.api).existsSync(), isTrue);

    final catSource = store.sources.firstWhere((s) => s.id == 's2');
    final catPath = Uri.parse(catSource.url).toFilePath();
    expect(File(catPath).existsSync(), isTrue);
    expect(p.isWithin(packed.path, p.normalize(catPath)), isTrue);

    // A second launch finds the marker and leaves everything as it is.
    final again = await AppStore.load();
    expect(packsRoot.listSync().whereType<Directory>().length, 1);
    expect(
      again.sources.firstWhere((s) => s.id == 's1').url,
      configSource.url,
    );
  });

  test('the prune sweep covers source_packs and the old imported folder',
      () async {
    final packages = Directory(p.join(temp.path, 'source_packs'));
    final keptDir = Directory(p.join(packages.path, List.filled(32, 'a').join()))
      ..createSync(recursive: true);
    final keptFile = File(p.join(keptDir.path, 'tvbox.json'))
      ..writeAsStringSync('{}');
    final orphan = Directory(p.join(packages.path, List.filled(32, 'b').join()))
      ..createSync(recursive: true);
    File(p.join(orphan.path, 'bundle.zip')).writeAsStringSync('x');
    final foreign = Directory(p.join(packages.path, 'not-a-hash'))
      ..createSync(recursive: true);
    final legacyOrphan = Directory(p.join(temp.path, 'imported', '旧包'))
      ..createSync(recursive: true);
    File(p.join(legacyOrphan.path, 'x.txt')).writeAsStringSync('x');

    final sources = [
      SourceInfo(
        id: 's1',
        type: 'tvbox',
        name: '演示',
        url: LocalFileScheme.address(LocalFileScheme.config, keptFile.path),
      ),
    ];
    final removed = await AppStore.pruneUnreferencedLocalCopiesIn(sources);

    expect(removed, greaterThanOrEqualTo(2));
    expect(keptFile.existsSync(), isTrue);
    expect(orphan.existsSync(), isFalse);
    expect(foreign.existsSync(), isTrue);
    expect(legacyOrphan.existsSync(), isFalse);
  });

  test('a new zip import lands under source_packs/<md5 of the archive>',
      () async {
    final archive = Archive();
    void add(String name, String body) {
      final bytes = utf8.encode(body);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add(
      'tvbox/tvbox.json',
      '{"sites":[{"key":"k","name":"n","type":3,"api":"csp_Demo","ext":""}]}',
    );
    add('tvbox/lib/h.js', '// helper');
    final zipFile = File(p.join(temp.path, '演示包.zip'))
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    final wantDigest =
        crypto.md5.convert(zipFile.readAsBytesSync()).toString();

    final outcome = await importZipConfigs(
      zipFile.path,
      ['tvbox/tvbox.json'],
      packageName: '演示包',
    );

    final target = Directory(p.join(temp.path, 'source_packs', wantDigest));
    expect(target.existsSync(), isTrue);
    final bundle = File(p.join(target.path, 'bundle.zip'));
    expect(bundle.existsSync(), isTrue);
    expect(bundle.readAsBytesSync(), zipFile.readAsBytesSync());
    expect(
      File(p.join(target.path, 'tvbox', 'tvbox.json')).existsSync(),
      isTrue,
    );
    final source = outcome.sources.firstWhere((s) => s.type == 'tvbox');
    expect(
      LocalFileScheme.pathOf(source.url),
      p.join(target.path, 'tvbox', 'tvbox.json'),
    );

    // Importing the same archive again reuses the same folder and archive.
    await importZipConfigs(
      zipFile.path,
      ['tvbox/tvbox.json'],
      packageName: '演示包',
    );
    final dirs = Directory(p.join(temp.path, 'source_packs'))
        .listSync()
        .whereType<Directory>()
        .toList();
    expect(dirs, hasLength(1));
    expect(bundle.readAsBytesSync(), zipFile.readAsBytesSync());
  });
}
