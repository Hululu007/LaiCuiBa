import 'dart:io';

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
}
