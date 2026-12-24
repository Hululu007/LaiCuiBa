import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// 播放日志落盘（对齐 BieCuiLe 1.1.9「每次播放单独存一个日志文件」）。
///
/// 规格取自 app.so 明文：
/// - 每次播放一个文件；日志超过 8MB 后不再记录；
/// - 最多保留最新 20 个、合计不超过 50MB，旧的自动删除；
/// - 只记地址的主机和路径，不记账号、密钥等参数；
/// - 可导出单个日志或全部日志（zip）。
///
/// 一行一行追加、当场脱敏，不把整场日志攒在内存里再写。
class PlaybackLogFile {
  PlaybackLogFile({
    required this.path,
    required this.createdAt,
    required this.bytes,
  });

  final String path;
  final DateTime createdAt;
  final int bytes;

  String get name => p.basename(path);
}

class PlaybackLogStore {
  PlaybackLogStore._();

  static const _appFolder = 'LaiCuiBa';
  static const _logFolder = 'player_logs';
  static const _mpvFolder = 'mpv';
  static const _legacyLogFolder = 'playback-logs';
  static const maxFileBytes = 8 * 1024 * 1024;
  static const maxFiles = 20;
  static const maxTotalBytes = 50 * 1024 * 1024;

  /// 测试缝：指向临时目录，绝不写用户真实日志目录。
  static Directory? overrideDirectory;

  static String _basePath() {
    final sep = Platform.pathSeparator;
    final env = Platform.environment;
    if (Platform.isWindows) {
      return '${env['APPDATA'] ?? Directory.current.path}$sep$_appFolder'
          '$sep$_appFolder';
    }
    final config =
        env['XDG_CONFIG_HOME'] ??
        '${env['HOME'] ?? Directory.current.path}$sep.config';
    return '$config${sep}lai_cui_ba';
  }

  static Directory directory() {
    final override = overrideDirectory;
    if (override != null) return override;
    return Directory(p.join(_basePath(), _logFolder, _mpvFolder));
  }

  /// 地址脱敏：只留 scheme/host/path，query（token / 签名）一律丢掉。
  static String sanitizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return '<非网络地址>';
    return '${uri.scheme}://${uri.host}${uri.path}';
  }

  /// 日志行里出现的地址同样脱敏，避免把签名写进文件。
  static String sanitize(String line) => line.replaceAllMapped(
        RegExp(r'https?://[^\s<>，。；]+'),
        (m) => sanitizeUrl(m.group(0) ?? ''),
      );

  /// 新建一次播放的日志文件。返回文件描述（用 append 追加）；文件此时就创建。
  static Future<PlaybackLogFile> start({
    required String title,
    String? url,
    Directory? directory,
  }) async {
    final dir = directory ?? PlaybackLogStore.directory();
    if (!dir.existsSync()) await dir.create(recursive: true);
    final now = DateTime.now();
    final stamp = _stamp(now);
    final safeTitle = _safeName(title);
    var file = File(p.join(dir.path, '${stamp}_$safeTitle.log'));
    var attempt = 2;
    while (file.existsSync()) {
      file = File(p.join(dir.path, '${stamp}_${safeTitle}_$attempt.log'));
      attempt++;
    }
    final header = <String>[
      'title: $title',
      if (url != null && url.isNotEmpty) 'url: ${sanitizeUrl(url)}',
      'started: ${now.toIso8601String()}',
    ];
    await file.writeAsString('${header.join('\n')}\n', flush: true);
    await prune(directory: dir);
    return PlaybackLogFile(
      path: file.path,
      createdAt: file.lastModifiedSync(),
      bytes: file.lengthSync(),
    );
  }

  /// 按 20 个 / 50MB 上限清理旧文件（最新的保留）。
  static Future<void> prune({Directory? directory}) async {
    final dir = directory ?? PlaybackLogStore.directory();
    if (!dir.existsSync()) return;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => p.extension(f.path) == '.log')
        .toList()
      ..sort(_newestFirst);
    var count = 0;
    var total = 0;
    for (final file in files) {
      count++;
      total += file.lengthSync();
      if (count > maxFiles || total > maxTotalBytes) {
        try {
          await file.delete();
        } on Object {
          // 删除失败就跳到下一个，不影响本次播放。
        }
      }
    }
  }

  /// 追加一行到已建好的日志文件（超 8MB 后静默停止）。
  static Future<void> append(PlaybackLogFile file, String line) async {
    try {
      final flat = sanitize(line.replaceAll('\n', ' ').trim());
      if (flat.isEmpty) return;
      final f = File(file.path);
      if (!f.existsSync() || f.lengthSync() >= maxFileBytes) return;
      await f.writeAsString('$flat\n', mode: FileMode.append, flush: true);
    } on Object {
      // 写日志失败绝不影响播放。
    }
  }

  /// 列出所有日志文件，最新在前。
  static List<PlaybackLogFile> list({Directory? directory}) {
    final dir = directory ?? PlaybackLogStore.directory();
    if (!dir.existsSync()) return const [];
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => p.extension(f.path) == '.log')
        .toList()
      ..sort(_newestFirst);
    return [
      for (final f in files)
        PlaybackLogFile(
          path: f.path,
          createdAt: f.lastModifiedSync(),
          bytes: f.lengthSync(),
        ),
    ];
  }

  /// 清空所有留档日志（内核设置「清空日志」动作）。只删 .log，不碰导出的 zip。
  /// 返回删掉的份数。
  static int clear({Directory? directory}) {
    final dir = directory ?? PlaybackLogStore.directory();
    if (!dir.existsSync()) return 0;
    var removed = 0;
    for (final file in dir.listSync().whereType<File>()) {
      if (p.extension(file.path) != '.log') continue;
      file.deleteSync();
      removed++;
    }
    return removed;
  }

  /// 导出单个日志，返回目标文件路径（原样 JSON/文本，不加工）。
  static Future<String> exportOne(
    PlaybackLogFile file, {
    required String targetPath,
  }) async {
    await File(file.path).copy(targetPath);
    return targetPath;
  }

  /// 导出全部日志为 zip，返回 zip 路径。
  static Future<String> exportAllZip({
    required String targetPath,
    Directory? directory,
  }) async {
    final files = list(directory: directory);
    final archive = Archive();
    for (final f in files) {
      final bytes = await File(f.path).readAsBytes();
      archive.addFile(ArchiveFile(f.name, bytes.length, bytes));
    }
    final encoded = ZipEncoder().encode(archive);
    await File(targetPath).writeAsBytes(encoded, flush: true);
    return targetPath;
  }

  /// 修改时间新的在前；同一时刻的（文件系统时间精度有限）按文件名倒序，
  /// 文件名以时间戳开头，新的那份始终排在前面，不会被清理误删。
  static int _newestFirst(File a, File b) {
    final byTime =
        b.lastModifiedSync().compareTo(a.lastModifiedSync());
    if (byTime != 0) return byTime;
    return p.basename(b.path).compareTo(p.basename(a.path));
  }

  static String _stamp(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}'
      '${t.month.toString().padLeft(2, '0')}'
      '${t.day.toString().padLeft(2, '0')}_'
      '${t.hour.toString().padLeft(2, '0')}'
      '${t.minute.toString().padLeft(2, '0')}'
      '${t.second.toString().padLeft(2, '0')}_'
      '${t.millisecond.toString().padLeft(3, '0')}';

  static final RegExp _legacyLogName =
      RegExp(r'^lcb-(\d{8})-(\d{6})-(.+)\.log$');

  /// 把旧版 `playback-logs/` 里的日志搬到 `player_logs/mpv/`，旧文件名
  /// `lcb-YYYYMMDD-HHMMSS-<标题>.log` 改名为原版格式
  /// `YYYYMMDD_HHMMSS_000_<标题>.log`。只改名，不重写内容；导出目录一并
  /// 搬到新日志目录下；幂等。
  static int migrateLegacyLogs({Directory? legacyDir, Directory? targetDir}) {
    final from = legacyDir ??
        Directory(p.join(_basePath(), _legacyLogFolder));
    final to = targetDir ?? directory();
    if (!from.existsSync()) return 0;
    if (!to.existsSync()) to.createSync(recursive: true);
    var moved = 0;
    for (final entity in from.listSync()) {
      if (entity is File && p.extension(entity.path) == '.log') {
        final oldName = p.basename(entity.path);
        final match = _legacyLogName.firstMatch(oldName);
        final newName = match == null
            ? oldName
            : '${match.group(1)}_${match.group(2)}_000_${match.group(3)}.log';
        final target = File(p.join(to.path, newName));
        if (target.existsSync()) {
          // 目标已有同名日志：内容一致才清掉旧文件，避免覆盖/丢日志。
          try {
            if (target.lengthSync() == entity.lengthSync() &&
                _sameBytes(target, entity)) {
              entity.deleteSync();
            }
          } on FileSystemException {
            // 留着旧文件，下次再处理。
          }
          continue;
        }
        try {
          entity.renameSync(target.path);
          moved++;
        } on FileSystemException {
          // 改名失败就留在原处，不影响本次播放。
        }
        continue;
      }
      if (entity is Directory && p.basename(entity.path) == 'exports') {
        final exportsDir = Directory(p.join(to.path, 'exports'));
        if (!exportsDir.existsSync()) exportsDir.createSync(recursive: true);
        for (final item in entity.listSync()) {
          if (item is! File) continue;
          final target = File(p.join(exportsDir.path, p.basename(item.path)));
          if (target.existsSync()) continue;
          try {
            item.renameSync(target.path);
          } on FileSystemException {
            // 导出文件搬不动不算失败。
          }
        }
        try {
          if (entity.listSync().isEmpty) entity.deleteSync();
        } on FileSystemException {
          // 还有文件没搬走就留着旧导出目录。
        }
      }
    }
    try {
      from.deleteSync();
    } on FileSystemException {
      // 目录里还有搬不走的东西就留着。
    }
    return moved;
  }

  static bool _sameBytes(File a, File b) {
    final ra = a.openSync();
    final rb = b.openSync();
    try {
      if (ra.lengthSync() != rb.lengthSync()) return false;
      const chunk = 64 * 1024;
      while (true) {
        final ba = ra.readSync(chunk);
        final bb = rb.readSync(chunk);
        if (ba.length != bb.length) return false;
        if (ba.isEmpty) return true;
        for (var i = 0; i < ba.length; i++) {
          if (ba[i] != bb[i]) return false;
        }
      }
    } finally {
      ra.closeSync();
      rb.closeSync();
    }
  }

  static String _safeName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_').trim();
    if (cleaned.isEmpty) return 'playback';
    return cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;
  }
}
