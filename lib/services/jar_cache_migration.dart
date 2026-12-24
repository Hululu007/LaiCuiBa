// 一次性迁移：把旧版 `tvbox/jars/remote_*` 缓存搬进 `jars/`。
//
// 旧命名（我们自己的）：`remote_<urlHash>_<md5>.jar`（声明了 md5）与
// `remote_<urlHash>.jar`（没声明）。新命名与原版一致，文件都在数据根直下的
// `jars/`：
//
//   * 配置直接写了 md5 的 -> `<md5>.jar`（内容寻址）
//   * 其余（没声明、或 md5 是远程校验文档）-> `url_<urlHash>.jar`
//
// 迁移只做改名，不重新下载；目标已存在（同一份内容已经缓存）时直接删掉旧
// 文件。认不出的文件名不碰；只有目录空了才删 `tvbox/jars` 和空的父目录。
// 幂等：迁移后的文件名不再匹配旧命名，重复执行没有变化。

import 'dart:io';

import 'package:path/path.dart' as p;

import 'jar_cache_status.dart' show jarCacheDirectory;
import 'local_script_store.dart' show appDataDirectory;

final RegExp _legacyBare = RegExp(r'^remote_([0-9a-f]{32})\.jar$');
final RegExp _legacyPinned =
    RegExp(r'^remote_([0-9a-f]{32})_([0-9a-f]{32})\.jar$');

/// 把 [legacyDir]（默认 `<appData>/tvbox/jars`）里的缓存迁到 [targetDir]
/// （默认 `<appData>/jars`）。返回处理过的文件数。
int migrateLegacyJarCaches({Directory? legacyDir, Directory? targetDir}) {
  final from = legacyDir ??
      Directory(p.join(appDataDirectory().path, 'tvbox', 'jars'));
  final to = targetDir ?? jarCacheDirectory();
  if (!from.existsSync()) return 0;

  List<FileSystemEntity> entries;
  try {
    entries = from.listSync();
  } on FileSystemException {
    return 0;
  }

  var moved = 0;
  for (final entry in entries) {
    if (entry is! File) continue;
    final name = p.basename(entry.path);

    if (name.startsWith('remote_') && name.endsWith('.part')) {
      // A download interrupted before this layout existed; not a cache.
      try {
        entry.deleteSync();
      } on FileSystemException {
        // Best effort.
      }
      continue;
    }

    String? dest;
    final pinned = _legacyPinned.firstMatch(name);
    if (pinned != null) {
      dest = '${pinned[2]}.jar';
    } else {
      final bare = _legacyBare.firstMatch(name);
      if (bare != null) dest = 'url_${bare[1]}.jar';
    }
    if (dest == null) continue;

    try {
      to.createSync(recursive: true);
      final target = File(p.join(to.path, dest));
      if (target.existsSync()) {
        // Same content address already cached: keep the target, drop this.
        entry.deleteSync();
      } else {
        entry.renameSync(target.path);
      }
      moved++;
    } on FileSystemException {
      // Leave it for the next launch rather than losing the file.
    }
  }

  try {
    if (from.existsSync() && from.listSync().isEmpty) {
      from.deleteSync();
      final parent = from.parent;
      if (parent.existsSync() && parent.listSync().isEmpty) {
        parent.deleteSync();
      }
    }
  } on FileSystemException {
    // Best effort: an empty folder costs nothing.
  }
  return moved;
}
