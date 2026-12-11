import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// 数据目录的单一定义，和 `main.dart` 里传给各运行时的 `dataRoot` 完全一致。
///
/// 之前只有 main.dart 内联算过一次，导入链路要往同一处放脚本副本时只能再抄
/// 一遍，两边一旦漂移，脚本就会被复制到一个运行时永远找不到的目录。这里把
/// 定义收口，main.dart 与本文件共用。
String appDataRoot() {
  final sep = Platform.pathSeparator;
  if (Platform.isAndroid) return '${Directory.systemTemp.path}${sep}lcb_data';
  final appData = Platform.environment['APPDATA'];
  return appData != null && appData.isNotEmpty
      ? '$appData${sep}LaiCuiBa${sep}LaiCuiBa'
      : '${Directory.systemTemp.path}${sep}lcb_data';
}

/// 本地脚本副本的存放目录。
///
/// 用 `pysrc/local` 而不是 `pysrc` 根：后者是 `ScriptRuntime` 给**远程**源
/// 按 URL md5 命名的下载缓存（见 `script_runtime.dart`），本地副本混进去既
/// 容易撞名，也会让「哪些是用户导入的文件」说不清。
Directory localScriptDirectory() =>
    Directory('${appDataRoot()}${Platform.pathSeparator}pysrc'
        '${Platform.pathSeparator}local');

/// 是否是需要落一份副本到本地的脚本路径。
///
/// 必须是本地文件（不是 http 订阅地址）且文件确实存在——远程 `.py` 由
/// `ScriptRuntime` 自己下载缓存，不归这里管；已不存在的文件复制只会报错。
bool isStagedLocalScript(String url) {
  final address = url.trim();
  if (address.isEmpty) return false;
  final lower = address.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return false;
  }
  if (!lower.endsWith('.py') && !lower.endsWith('.js')) return false;
  return File(address).existsSync();
}

/// 本地脚本副本的结果：新路径 + 是否真的产生了副本。
class StagedScript {
  const StagedScript(this.path, this.copied);

  /// 副本路径；复制失败时是原路径。
  final String path;

  /// 是否新建/覆盖了副本，供调用方决定要不要写回落盘。
  final bool copied;
}

/// 把一个本地 `.py` / `.js` 文件复制进数据目录，返回应用应写入配置的路径。
///
/// 目标是「源在桌面，删了就没了」的反面：导入后 App 有自己的副本，配置指向
/// 副本，桌面原文件不再被运行时读取。副本名由**源路径** hash 加原文件名构成
/// （`影探4K_a1b2c3d4.py`）：同一路径无论内容怎么改都落到同一个文件，重新导入
/// 即更新那一份；不同目录的同名文件也不会互相覆盖。可读性来自 basename，
/// 唯一性来自路径 hash。
///
/// 反复导入是幂等的：内容一致时不重写、不算变化；内容变了才覆盖。
/// [directory] 只给测试注入临时目录，生产走 [localScriptDirectory]。
Future<StagedScript> stageLocalScript(
  String sourcePath, {
  Directory? directory,
}) async {
  final address = sourcePath.trim();
  if (!isStagedLocalScript(address)) {
    return StagedScript(address, false);
  }
  final source = File(address);
  final bytes = await source.readAsBytes();
  final contentHash = md5.convert(bytes).toString();

  final base = p.basename(address);
  final stem = p.basenameWithoutExtension(base);
  final ext = p.extension(base);
  final pathHash = md5.convert(utf8.encode(address)).toString();
  final target = File(
    p.join((directory ?? localScriptDirectory()).path,
        '${stem}_${pathHash.substring(0, 8)}$ext'),
  );
  if (target.existsSync() &&
      md5.convert(await target.readAsBytes()).toString() == contentHash) {
    return StagedScript(target.path, false);
  }
  await target.parent.create(recursive: true);
  await target.writeAsBytes(bytes, flush: true);
  return StagedScript(target.path, true);
}
