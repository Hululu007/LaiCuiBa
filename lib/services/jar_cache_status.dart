// 本地 jar 缓存的「在不在」判定。
//
// 这份判定必须和运行时**同源**：运行时在 `JarStager._download` 里按同一套
// 规则决定「这个 jar 要不要重新下」。如果 UI 用另一套规则，源卡片就会说谎
// —— 比如卡片说「已缓存」而运行时正在重下，用户以为离线可用。
//
// 所以这里的三个规则与 `jar_stager.dart` 一一对应：
//
//   * 缓存目录：`%APPDATA%/LaiCuiBa/LaiCuiBa/tvbox/jars`
//   * 文件名：URL 的 md5（+ 配置声明的 md5 时再拼一段）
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
/// 与 [JarStager] 用的是同一个目录；两边都从这里取，避免改了一处忘了另一处。
Directory jarCacheDirectory() =>
    Directory(p.join(appDataDirectory().path, 'tvbox', 'jars'));

/// 缓存文件名的另一半：URL 的 md5。
///
/// 与 `JarStager._download` 里的 `urlHash` 同一个算法与同一个输入（去掉
/// `;md5;` 后缀的地址本体）。
String jarCacheUrlHash(String url) => md5.convert(utf8.encode(url)).toString();

/// 缓存文件名。
///
/// 与 `JarStager._cacheName` 一致：声明了 md5 就 `remote_<urlHash>_<md5>.jar`，
/// 没声明就 `remote_<urlHash>.jar`。
String jarCacheFileName(String urlHash, String? wantMd5) =>
    wantMd5 == null ? 'remote_$urlHash.jar' : 'remote_${urlHash}_$wantMd5.jar';

/// 缓存目录的一次性快照。
///
/// 资源页一次要画几十张卡，每张都去列一次缓存目录是白费力气——目录里有几
/// 个文件是整页共用的。快照把目录读一次，之后每个源都在这份列表里查。
class JarCacheIndex {
  JarCacheIndex._(this._bare, this._digests);

  /// A 32-digit hex hash -- the url hash and the declared digest both.
  static final RegExp _hash = RegExp(r'^[0-9a-f]{32}$');

  /// 读一次缓存目录。
  ///
  /// [cacheDir] 给测试用；生产走 [jarCacheDirectory]。
  factory JarCacheIndex.read({Directory? cacheDir}) {
    final dir = cacheDir ?? jarCacheDirectory();
    // url 哈希 -> 裸名文件（`remote_<hash>.jar`）
    final bare = <String, String>{};
    // url 哈希 -> 带 digest 的文件名集合（`remote_<hash>_<md5>.jar`）
    final digests = <String, Set<String>>{};
    if (dir.existsSync()) {
      try {
        for (final entity in dir.listSync()) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!name.startsWith('remote_')) continue;
          // Two shapes, and only two: `remote_<32 hex>.jar` and
          // `remote_<32 hex>_<32 hex>.jar`. The hash is always exactly 32
          // digits, so it is read by position rather than by searching for
          // the dot -- the second shape's dot is at the very end, and
          // splitting on the first dot would swallow the digest into the
          // hash.
          final rest = name.substring('remote_'.length);
          if (rest.length < 32 + '.jar'.length) continue;
          final hash = rest.substring(0, 32);
          if (!_hash.hasMatch(hash)) continue;
          final tail = rest.substring(32);
          if (tail == '.jar') {
            bare[hash] = name;
            continue;
          }
          if (tail.startsWith('_')) {
            if (tail.length != 1 + 32 + '.jar'.length) continue;
            if (!_hash.hasMatch(tail.substring(1, 33))) continue;
            if (!tail.endsWith('.jar')) continue;
            (digests[hash] ??= <String>{}).add(name);
          }
        }
      } on Object {
        // 目录读不了就当什么都没缓存。
      }
    }
    return JarCacheIndex._(bare, digests);
  }

  /// url 哈希 -> 裸名缓存文件。
  final Map<String, String> _bare;

  /// url 哈希 -> 带 digest 的缓存文件。
  final Map<String, Set<String>> _digests;

  /// 某个 url 哈希对应的裸名缓存文件，没有则 null。
  ///
  /// 运行时没有声明 digest 时用的就是这个名字。
  String? bareNameOf(String urlHash) => _bare[urlHash];

  /// 某个 url 哈希对应的、带指定 digest 的缓存文件，没有则 null。
  ///
  /// 运行时声明了 digest 时用的就是这个名字：同一个 URL 声明了 digest 与
  /// 没声明，是两份不同的缓存文件。
  String? digestNameOf(String urlHash, String digest) =>
      _digests[urlHash]?.firstWhere(
        (name) => name == jarCacheFileName(urlHash, digest),
        orElse: () => '',
      );

  /// 某个 url 哈希下任意一份带 digest 的缓存文件名，没有则空串。
  String digestNameOfAny(String urlHash) {
    final names = _digests[urlHash];
    if (names == null || names.isEmpty) return '';
    return names.first;
  }

  /// 某个 url 哈希有没有任何一份带 digest 的缓存文件。
  ///
  /// 用于「digest 本身是个远程校验文档」的情形：那个文档要联网取回来才知道
  /// digest 是多少，这里只知道「这个 URL 下过一份带 digest 的」。
  bool hasAnyDigestOf(String urlHash) => (_digests[urlHash]?.isNotEmpty) ?? false;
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
  final wantMd5 = parsed.md5;

  // 声明了 digest 但 digest 本身是个远程校验文档时，文件名要等那个文档取回来
  // 才知道（`JarStager._download` 里就是这么做的）。这里不联网，所以只能判断
  // 「这个 URL 下过一份带 digest 的」——那份文件存在，就是下过。
  if (wantMd5 == null && parsed.md5Url != null) {
    if (!index.hasAnyDigestOf(urlHash)) {
      return JarRuntimeInfo(JarRuntimeState.remote, address: raw);
    }
    return JarRuntimeInfo(
      JarRuntimeState.cached,
      address: raw,
      cacheFile: index.digestNameOfAny(urlHash),
    );
  }

  // 声明了 digest：只有同名的那份才算命中。运行时按 digest 命名，
  // 拿一份裸名的旧文件去用会被它重新下一遍。
  if (wantMd5 != null) {
    final name = index.digestNameOf(urlHash, wantMd5);
    if (name == null) {
      return JarRuntimeInfo(JarRuntimeState.remote, address: raw);
    }
    return JarRuntimeInfo(
      JarRuntimeState.cached,
      address: raw,
      cacheFile: name,
    );
  }

  // 没有声明 digest：裸名的那份就是运行时用的那份。
  //
  // 这种缓存 24 小时后过期（运行时会重下）。这时卡片仍可说「已缓存」——
  // 文件确实在——但不该说「离线可用」。
  final name = index.bareNameOf(urlHash);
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
