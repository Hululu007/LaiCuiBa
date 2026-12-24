import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:lai_cui_ba/services/player/playback_log_store.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lcb-log-test');
    PlaybackLogStore.overrideDirectory = dir;
  });

  tearDown(() async {
    PlaybackLogStore.overrideDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('地址脱敏只留主机和路径', () {
    expect(
      PlaybackLogStore.sanitizeUrl('https://cdn.example.com/v/1.m3u8?token=SECRET&k=1'),
      'https://cdn.example.com/v/1.m3u8',
    );
    expect(
      PlaybackLogStore.sanitize('error from https://a.b/x?token=ABC 失败'),
      'error from https://a.b/x 失败',
    );
    expect(PlaybackLogStore.sanitizeUrl('/local/file.mkv'), '<非网络地址>');
  });

  test('日志文件名与原版一致：日期_时间_毫秒_标题.log', () async {
    final w = await PlaybackLogStore.start(title: '示例剧集 第01集');
    expect(
      p.basename(w.path),
      matches(RegExp(r'^\d{8}_\d{6}_\d{3}_示例剧集_第01集\.log$')),
    );
  });

  test('旧 playback-logs 目录与 lcb- 文件名迁进 player_logs/mpv', () async {
    final legacy = Directory(p.join(dir.path, 'playback-logs'))..createSync();
    final target = Directory(p.join(dir.path, 'player_logs', 'mpv'));
    File(p.join(legacy.path, 'lcb-20261220-151916-示例剧集.log'))
        .writeAsStringSync('title: 示例剧集\ntick 1\n');
    final exports = Directory(p.join(legacy.path, 'exports'))..createSync();
    File(p.join(exports.path, 'one.zip')).writeAsBytesSync(const [1, 2]);

    expect(
      PlaybackLogStore.migrateLegacyLogs(
        legacyDir: legacy,
        targetDir: target,
      ),
      1,
    );
    final moved = File(p.join(target.path, '20261220_151916_000_示例剧集.log'));
    expect(moved.existsSync(), isTrue);
    expect(moved.readAsStringSync(), contains('tick 1'));
    expect(
      File(p.join(target.path, 'exports', 'one.zip')).existsSync(),
      isTrue,
    );
    expect(legacy.existsSync(), isFalse);
    // 幂等：再跑一次没有可搬的东西。
    expect(
      PlaybackLogStore.migrateLegacyLogs(
        legacyDir: legacy,
        targetDir: target,
      ),
      0,
    );
  });

  test('每次播放单独文件，逐行追加并脱敏', () async {
    final w = await PlaybackLogStore.start(title: '测试/剧集', url: 'https://a.b/x?k=1');
    await PlaybackLogStore.append(w, 'tick pos=1');
    await PlaybackLogStore.append(w, 'open https://a.b/seg.ts?sign=SECRET');
    final file = File(w.path);
    final content = await file.readAsString();
    expect(content, contains('title: 测试/剧集'));
    expect(content, contains('url: https://a.b/x'));
    expect(content, contains('tick pos=1'));
    expect(content, contains('https://a.b/seg.ts'));
    expect(content, isNot(contains('SECRET')));
    expect(content, isNot(contains('?k=1')));
  });

  test('超过 8MB 后不再写入', () async {
    final w = await PlaybackLogStore.start(title: 'big');
    // 32KB 一行、288 次 ≈ 9MB：足够越过 8MB 上限，又不用做近万次落盘，
    // 避免在全量测试并行时被默认 30 秒超时误伤（实现是逐行 flush 的）。
    const lineBytes = 32 * 1024;
    final big = 'x' * lineBytes;
    for (var i = 0; i < 9 * 32; i++) {
      await PlaybackLogStore.append(w, '$i $big');
    }
    final len = File(w.path).lengthSync();
    expect(len, lessThanOrEqualTo(PlaybackLogStore.maxFileBytes + lineBytes));
  });

  test('只保留最新 20 个日志', () async {
    for (var i = 0; i < 25; i++) {
      final w = await PlaybackLogStore.start(title: 'ep$i');
      await PlaybackLogStore.append(w, 'tick $i');
      // 错开修改时间，保证排序稳定。
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final list = PlaybackLogStore.list();
    expect(list.length, 20);
  });

  test('导出全部日志为 zip', () async {
    final w = await PlaybackLogStore.start(title: 'one');
    await PlaybackLogStore.append(w, 'hello');
    final zipPath = p.join(dir.path, 'all.zip');
    await PlaybackLogStore.exportAllZip(targetPath: zipPath);
    final bytes = File(zipPath).readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(bytes);
    expect(archive.files, hasLength(1));
    final content = utf8.decode(archive.files.first.content as List<int>);
    expect(content, contains('hello'));
  });

  test('没有日志时导出空 zip', () async {
    final zipPath = p.join(dir.path, 'empty.zip');
    await PlaybackLogStore.exportAllZip(targetPath: zipPath);
    final archive = ZipDecoder().decodeBytes(File(zipPath).readAsBytesSync());
    expect(archive.files, isEmpty);
  });
}
