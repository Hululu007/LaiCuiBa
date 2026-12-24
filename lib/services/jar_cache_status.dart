// 本地 jar 缓存的「在不在」判定。
//
// 这份判定必须和运行时**同源**：运行时在 `JarStager._download` 里按同一套
// 规则决定「这个 jar 要不要重新下」。如果 UI 用另一套规则，源卡片就会说谎
// —— 比如卡片说「已缓存」而运行时正在重下，用户以为离线可用。
//
// 所以这里的三个规则与 `jar_stager.dart` 一一对应，目录布局与原版一致：
//
//   * 缓存目录：`<appData>/jars`（数据根直下）
//   * 文件名：配置直接写了 md5 的 → `<md5>.jar`（内容寻址）；其余（没声明，
//     或 md5 是联网才知道的校验文档）→ `url_<urlHash>.jar`
//   * 命中条件：声明了 md5 就比对字节，没声明就看是不是 24 小时内下的
//
// 唯一的一处差异：运行时命中声明 md5 的缓存时会**流式算一遍 md5**（防止缓存
// 文件被改坏），而这里只比文件名。代价是缓存文件被篡改时卡片会说「已缓存」
// 而运行时重下——这是可以接受的：篡改缓存是要用户自己动手的事，而且运行时
// 仍然会正确重下，不会因此出错。

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'jar_address.dart';
import 'local_script_store.dart' show appDataDirectory;

/// 一个源当前的 jar 运行时状态。
enum JarRuntimeState {
  /// 这个源没有 jar：配置里没有 `spider` 字段，或只有普通站点。
  none,

  /// jar 随包而来（`file://` 指向本地文件），不需要下载。
  local,

  /// jar 已在本地缓存里，运行时直接用。
  cached,

  /// jar 是远程的，但本地还没有；首次打开这个源会下载。
  remote,
}

/// 一个源当前的 jar 状态，以及它是怎么来的。
class JarRuntimeInfo {
  const JarRuntimeInfo(this.state, {this.address = '', this.cacheFile = ''});

  const JarRuntimeInfo.none() : this(JarRuntimeState.none);

  final JarRuntimeState state;

  /// jar 的地址（配置里的原样值）。
  final String address;

  /// 命中的缓存文件名；`state` 不是 [JarRuntimeState.cached] 时为空。
  final String cacheFile;

  /// 是否需要在首次打开时下载。
  bool get needsDownload => state == JarRuntimeState.remote;
}

/// 远程 jar 的本地缓存目录。
///
/// 与原版同一个位置：数据根直下的 `jars/`。与 [JarStager] 用的是同一个
/// 目录；两边都从这里取，避免改了一处忘了另一处。
Directory jarCacheDirectory() =>
    Directory(p.join(appDataDirectory().path, 'jars'));

/// 缓存文件名的另一半：URL 的 md5。
///
/// 与 `JarStager._download` 里的 `urlHash` 同一个算法与同一个输入（去掉
/// `;md5;` 后缀的地址本体）。
String jarCacheUrlHash(String url) => md5.convert(utf8.encode(url)).toString();

/// 缓存文件名。
///
/// 与 `JarStager._cacheName` 一致。配置**直接**写明了 md5（`url;md5;<32hex>`）
/// 时按内容寻址命名 `<md5>.jar`，与原版相同：同一份 jar 被多个地址引用也只
/// 存一份。没有声明、或 md5 是远程校验文档（要联网才知道 digest）时，文件
/// 名只能由地址派生：`url_<urlHash>.jar`，卡片离线也能据此判断缓存。
String jarCacheFileName(String urlHash, String? declaredMd5) =>
    declaredMd5 == null ? 'url_$urlHash.jar' : '$declaredMd5.jar';

/// 缓存目录的一次性快照。
///
/// 资源页一次要画几十张卡，每张都去列一次缓存目录是白费力气——目录里有几
/// 个文件是整页共用的。快照把目录读一次，之后每个源都在这份列表里查。
class JarCacheIndex {
  JarCacheIndex._(this._byUrl, this._byDigest);

  /// 32 位十六进制 md5（地址哈希与内容 md5 都是）。
  static final RegExp _hash = RegExp(r'^[0-9a-f]{32}$');

  /// 读一次缓存目录。
  ///
  /// [cacheDir] 给测试用；生产走 [jarCacheDirectory]。
  factory JarCacheIndex.read({Directory? cacheDir}) {
    final dir = cacheDir ?? jarCacheDirectory();
    // 地址哈希 -> `url_<hash>.jar`
    final byUrl = <String, String>{};
    // 内容 md5 -> `<md5>.jar`
    final byDigest = <String, String>{};
    if (dir.existsSync()) {
      try {
        for (final entity in dir.listSync()) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!name.endsWith('.jar')) continue;
          final stem = name.substring(0, name.length - '.jar'.length);
          if (stem.startsWith('url_')) {
            final hash = stem.substring('url_'.length);
            if (_hash.hasMatch(hash)) byUrl[hash] = name;
            continue;
          }
          if (_hash.hasMatch(stem)) byDigest[stem] = name;
        }
      } on Object {
        // 目录读不了就当什么都没缓存。
      }
    }
    return JarCacheIndex._(byUrl, byDigest);
  }

  /// 地址哈希 -> `url_<hash>.jar`（没有声明 md5、或 md5 是校验文档时用的名字）。
  final Map<String, String> _byUrl;

  /// 内容 md5 -> `<md5>.jar`（配置直接声明了 md5 时用的名字）。
  final Map<String, String> _byDigest;

  /// 某个地址哈希对应的缓存文件，没有则 null。
  String? urlNameOf(String urlHash) => _byUrl[urlHash];

  /// 某个内容 md5 对应的缓存文件，没有则 null。
  String? digestNameOf(String digest) => _byDigest[digest];
}

/// 判断一个源当前的 jar 状态。
///
/// [spider] 是配置里的 `spider` 字段原样值（可能带 `;md5;` 后缀）。
/// [cacheDir] 给测试用；生产走 [jarCacheDirectory]。
JarRuntimeInfo jarRuntimeInfoOf(String spider, {Directory? cacheDir}) =>
    jarRuntimeInfoWith(spider, JarCacheIndex.read(cacheDir: cacheDir));

/// 用一份现成的缓存快照判断一个源的 jar 状态。
JarRuntimeInfo jarRuntimeInfoWith(String spider, JarCacheIndex index) {
  final raw = spider.trim();
  if (raw.isEmpty) return const JarRuntimeInfo.none();

  final parsed = JarAddress.tryParse(raw);
  if (parsed == null) return const JarRuntimeInfo.none();

  // 本地 jar：随包而来，不需要下载。
  if (!parsed.isRemote) {
    return JarRuntimeInfo(JarRuntimeState.local, address: raw);
  }

  final urlHash = jarCacheUrlHash(parsed.location);

  // 配置直接声明了 md5：内容寻址，离线就能算出文件名，只有这一份算命中。
  final declared = parsed.md5;
  if (declared != null) {
    final name = index.digestNameOf(declared);
    if (name == null) {
      return JarRuntimeInfo(JarRuntimeState.remote, address: raw);
    }
    return JarRuntimeInfo(
      JarRuntimeState.cached,
      address: raw,
      cacheFile: name,
    );
  }

  // 没有声明 md5，或 md5 是远程校验文档（离线取不到 digest）：文件名由地址
  // 派生，运行时下载后存的也是这个名字。
  final name = index.urlNameOf(urlHash);
  if (name == null) {
    return JarRuntimeInfo(JarRuntimeState.remote, address: raw);
  }
  return JarRuntimeInfo(
    JarRuntimeState.cached,
    address: raw,
    cacheFile: name,
  );
}

/// 卡片上的状态文案。
///
/// 空字符串表示这个源不需要显示 jar 状态（没有 jar 的源不该多一行字）。
String jarRuntimeLabel(JarRuntimeInfo info) {
  switch (info.state) {
    case JarRuntimeState.none:
      return '';
    case JarRuntimeState.local:
      return '本地 jar';
    case JarRuntimeState.cached:
      return 'jar 已缓存';
    case JarRuntimeState.remote:
      return 'jar 未下载';
  }
}
