import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/services/jar_cache_migration.dart';

void main() {
  late Directory temp;
  late Directory legacy;
  late Directory target;

  final urlHash = '1' * 32;
  final digest = 'a' * 32;
  final otherDigest = 'b' * 32;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('lcb_jar_migration_');
    legacy = Directory(p.join(temp.path, 'tvbox', 'jars'))
      ..createSync(recursive: true);
    target = Directory(p.join(temp.path, 'jars'));
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  File touch(Directory dir, String name) =>
      File(p.join(dir.path, name))..writeAsStringSync('jar');

  test('旧命名分别搬到内容寻址与地址派生的名字', () {
    final pinned = touch(legacy, 'remote_${urlHash}_$digest.jar');
    final bare = touch(legacy, 'remote_$urlHash.jar');
    final part = touch(legacy, 'remote_${urlHash}_$digest.jar.part');

    final moved = migrateLegacyJarCaches(
      legacyDir: legacy,
      targetDir: target,
    );

    expect(moved, 2);
    expect(pinned.existsSync(), isFalse);
    expect(bare.existsSync(), isFalse);
    expect(part.existsSync(), isFalse);
    expect(File(p.join(target.path, '$digest.jar')).existsSync(), isTrue);
    expect(
      File(p.join(target.path, 'url_$urlHash.jar')).existsSync(),
      isTrue,
    );
  });

  test('目标已有同一份内容时删掉旧文件，重复执行无变化', () {
    target.createSync(recursive: true);
    touch(target, '$digest.jar');
    final old = touch(legacy, 'remote_${urlHash}_$digest.jar');

    final first = migrateLegacyJarCaches(legacyDir: legacy, targetDir: target);

    expect(first, 1);
    expect(old.existsSync(), isFalse);
    expect(File(p.join(target.path, '$digest.jar')).existsSync(), isTrue);

    // 新位置没有旧命名的文件，再跑一遍什么都不做。
    expect(
      migrateLegacyJarCaches(legacyDir: legacy, targetDir: target),
      0,
    );
  });

  test('全部搬完后删掉空的 tvbox/jars 与空的 tvbox', () {
    touch(legacy, 'remote_${urlHash}_$otherDigest.jar');

    migrateLegacyJarCaches(legacyDir: legacy, targetDir: target);

    expect(legacy.existsSync(), isFalse);
    expect(legacy.parent.existsSync(), isFalse);
  });

  test('认不出的文件名不碰，目录保留', () {
    final foreign = touch(legacy, 'notes.txt');
    final stray = touch(legacy, 'remote_short.jar');

    final moved = migrateLegacyJarCaches(
      legacyDir: legacy,
      targetDir: target,
    );

    expect(moved, 0);
    expect(foreign.existsSync(), isTrue);
    expect(stray.existsSync(), isTrue);
    expect(legacy.existsSync(), isTrue);
  });

  test('旧目录不存在时什么都不做', () {
    legacy.deleteSync(recursive: true);

    expect(
      migrateLegacyJarCaches(legacyDir: legacy, targetDir: target),
      0,
    );
    expect(target.existsSync(), isFalse);
  });
}
