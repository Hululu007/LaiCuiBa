// TVBox 环境插件的版本目录布局，对齐原版 BieCuiLe：
//
//   environment_plugins/tvbox-android/
//     active.json                     {"folder":"engine-<ts>"}
//     engine-<ts>/                    mirror/ sdk/ avd-template/ tvbox-runtime.json
//
// 旧版 LaiCuiBa 只用一个固定的 `engine/` 目录原地覆盖。升级一旦中途失败
// （磁盘满、进程被杀），引擎就只剩半个目录。版本化之后，新引擎先解压到
// 暂存区、校验通过后才落成新目录并原子切换 active.json；旧目录等指针切完
// 再删。这样任何时刻 active.json 指向的都是完整可用的那一份。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 数据根：Windows 是 `%APPDATA%/LaiCuiBa/LaiCuiBa`，无 APPDATA 时退回当前
/// 目录（测试/开发环境不走这条，只用于兜底）。
String tvboxDataBase() {
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      return p.join(appData, 'LaiCuiBa', 'LaiCuiBa');
    }
  }
  return Directory.current.path;
}

/// 插件根目录。对齐原版 `environment_plugins/tvbox-android/`。
Directory defaultTvBoxPluginRoot() {
  final base = tvboxDataBase();
  if (base == Directory.current.path) {
    return Directory(p.join(base, '.tvbox-plugin'));
  }
  return Directory(p.join(base, 'environment_plugins', 'tvbox-android'));
}

const String tvboxActiveFileName = 'active.json';

/// 版本目录名规则：只认 `engine-<数字>`，防止 active.json 被手动改成
/// 越界路径（`..`、绝对路径）时把读写带出插件目录。
final RegExp engineVersionFolder = RegExp(r'^engine-[0-9]+$');

/// `active.json` 当前指向的版本目录名；文件缺失、JSON 损坏、名字不合法或
/// 目录不存在时返回 null，由调用方决定回退到旧布局还是按未安装处理。
String? activeEngineFolder(Directory pluginRoot) {
  try {
    final file = File(p.join(pluginRoot.path, tvboxActiveFileName));
    if (!file.existsSync()) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map) return null;
    final folder = decoded['folder'];
    if (folder is! String || !engineVersionFolder.hasMatch(folder)) {
      return null;
    }
    if (!Directory(p.join(pluginRoot.path, folder)).existsSync()) return null;
    return folder;
  } on Object {
    return null;
  }
}

/// 原子写 active.json：先写 `.tmp` 再改名，避免写到一半留个空文件把指针
/// 弄丢。返回是否成功。
bool writeActiveEngine(Directory pluginRoot, String folder) {
  try {
    pluginRoot.createSync(recursive: true);
    final target = File(p.join(pluginRoot.path, tvboxActiveFileName));
    final tmp = File('${target.path}.tmp');
    tmp.writeAsStringSync(jsonEncode({'folder': folder}));
    tmp.renameSync(target.path);
    return true;
  } on Object {
    return false;
  }
}

/// 把旧版固定目录 `tvbox-android/engine/` 收编成 `engine-<ts>/` + active.json。
///
/// - 已有合法 active 指针：旧 `engine/` 只是残留，删掉释放磁盘（旧引擎
///   每个 4GB 级）。
/// - 否则把 `engine/` 改名为 `engine-<mtime微秒>/`，写 active.json；改名后
///   指针写失败就把目录改回去，保持旧布局可用。
/// - 旧版另写的 `version.json` 在清单存在时删掉——版本已经从清单
///   `tvbox-runtime.json` 读，保持目录形态与原版一致。
///
/// 幂等：迁移成功后不再有 `engine/`，重复执行返回 0。
int migrateLegacyEngineLayout({Directory? pluginRoot}) {
  final root = pluginRoot ?? defaultTvBoxPluginRoot();
  final legacy = Directory(p.join(root.path, 'engine'));
  if (!legacy.existsSync()) return 0;

  if (activeEngineFolder(root) != null) {
    try {
      legacy.deleteSync(recursive: true);
    } on Object {
      return 0;
    }
    return 1;
  }

  var micros = legacy.statSync().modified.microsecondsSinceEpoch;
  while (Directory(p.join(root.path, 'engine-$micros')).existsSync()) {
    micros++;
  }
  final folder = 'engine-$micros';
  try {
    legacy.renameSync(p.join(root.path, folder));
  } on Object {
    return 0;
  }

  final moved = Directory(p.join(root.path, folder));
  final hasManifest =
      File(p.join(moved.path, 'tvbox-runtime.json')).existsSync() ||
          File(p.join(moved.path, 'manifest.json')).existsSync();
  if (hasManifest) {
    try {
      final oldVersion = File(p.join(moved.path, 'version.json'));
      if (oldVersion.existsSync()) oldVersion.deleteSync();
    } on Object {
      // 多留一个旧文件不影响布局；失败就下次再说。
    }
  }

  if (!writeActiveEngine(root, folder)) {
    try {
      moved.renameSync(legacy.path);
    } on Object {
      // 回退失败时至少 active 仍可能指向别的目录，保持现状。
    }
    return 0;
  }
  return 1;
}

/// 指针切到 [keep] 之后清掉其它引擎目录（旧版本与残留的 legacy `engine/`）。
/// 只删看起来像引擎的目录名，不碰插件根下的用户其它文件；失败不抛。
void pruneOtherEngineVersions(Directory pluginRoot, {required String keep}) {
  List<FileSystemEntity> entries;
  try {
    entries = pluginRoot.listSync();
  } on Object {
    return;
  }
  for (final entity in entries) {
    if (entity is! Directory) continue;
    final name = p.basename(entity.path);
    if (name == keep) continue;
    if (name != 'engine' && !engineVersionFolder.hasMatch(name)) continue;
    try {
      entity.deleteSync(recursive: true);
    } on Object {
      // 删不掉只占磁盘，不影响 active 指向的新引擎。
    }
  }
}
