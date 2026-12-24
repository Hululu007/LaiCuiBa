import 'dart:convert';
import 'dart:io';

/// 本地文件协议前缀。
///
/// 原版 BieCuiLe 把「这是一个本地文件」写进源地址的 scheme 里，而不是靠
/// 「路径长不像 URL」来猜：`livefile:` / `pyfile:` / `configfile:` / `jsfile:`
/// 各自说明这个地址指向哪一类本地副本。实测原版的源记录正是这样写的：
///
///     livefile:<数据目录>/live_local/<内容md5>.txt
///     pyfile:<数据目录>/py_local/<内容md5>/spider.py
///     configfile:<数据目录>/source_packs/<内容md5>/tvbox/tvbox.json
///
/// 有了 scheme，读取端不必再猜：一个地址是远程订阅还是本地副本，看前缀就知道。
/// 这也修掉了「本地直播列表导入后读不出来」的根本原因——读取端此前只放行
/// http/https，而导入端存的是一条裸本地路径，两边对不上。
///
/// 保留旧写法（裸绝对路径、`file://` URL）的兼容：升级前落盘的源记录仍然是
/// 裸路径，不能因为换了写法就让用户的源全部失效。
class LocalFileScheme {
  const LocalFileScheme._();

  /// 本地直播列表（m3u / m3u8 / txt）。
  static const String live = 'livefile';

  /// 本地 py 蜘蛛脚本。
  static const String py = 'pyfile';

  /// 本地 TVBox 配置文件（tvbox.json 一类）。
  static const String config = 'configfile';

  /// 本地 js 蜘蛛脚本。
  static const String js = 'jsfile';

  /// 全部已知前缀。顺序固定，解析时先匹配到的胜出。
  static const List<String> all = [live, py, config, js];

  /// 拼出一条本地文件地址：`livefile:` + 绝对路径。
  ///
  /// 路径原样保留（不 URL 编码）：原版存的就是 `…\BieCuiLe\live_local/x.txt`
  /// 这种混合分隔符的裸路径，读写两端都按字面路径处理，中文目录名因此不会
  /// 被百分号编码破坏。
  static String address(String scheme, String path) {
    final trimmed = path.trim();
    return '$scheme:${trimmed.replaceAll('/', Platform.pathSeparator)}';
  }

  /// 取出地址里的 scheme，不是本地文件地址时返回 null。
  ///
  /// 只认「已知前缀 + 冒号」这一种形状：`https://…` 的 scheme 是 `https`，
  /// 不在 [_all] 里；Windows 盘符 `C:\…` 没有冒号，也取不到。
  static String? schemeOf(String address) {
    final trimmed = address.trim();
    final colon = trimmed.indexOf(':');
    if (colon <= 0) return null;
    final scheme = trimmed.substring(0, colon).toLowerCase();
    return all.contains(scheme) ? scheme : null;
  }

  /// 本地文件地址里的真实路径；不是本地文件地址时返回 null。
  static String? pathOf(String address) {
    final trimmed = address.trim();
    final scheme = schemeOf(trimmed);
    if (scheme == null) return null;
    final path = trimmed.substring(trimmed.indexOf(':') + 1).trim();
    return path.isEmpty ? null : path;
  }

  /// True when [address] is one of our local-file addresses.
  static bool isLocal(String address) => schemeOf(address) != null;

  /// A legacy local address: a bare absolute path to a file that exists.
  ///
  /// Upgrades written the imported file's own path into the source record with
  /// no scheme at all (a desktop file's full path, for instance). Those
  /// records must keep working, so the reading side still accepts them — but
  /// a bare path is only local if the file is really there, which is what
  /// separates it from a remote address.
  ///
  /// [exists] is injected so the rule can be tested without touching disk.
  static bool isLegacyLocalPath(
    String address, {
    required bool Function(String) exists,
  }) {
    final trimmed = address.trim();
    if (trimmed.isEmpty) return false;
    if (schemeOf(trimmed) != null) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) return false;
    // Any other URL scheme (`file:`, `data:`, `ftp:`) is not a bare path. A
    // scheme is at least two characters, so a Windows drive letter (`C:\…`)
    // does not count as one -- the colon there separates the drive from the
    // path, and such a path is exactly what this rule is meant to accept.
    if (_urlScheme.hasMatch(trimmed)) return false;
    return exists(trimmed);
  }

  /// A URL scheme prefix: a letter followed by at least one more scheme
  /// character and a colon.
  static final RegExp _urlScheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]+:');

  /// Reads a local file as text.
  ///
  /// UTF-8 first, then latin1: plenty of M3U lists in this market are GBK, and
  /// latin1 keeps the structure readable (one name + one address per line)
  /// even when the names come out garbled — enough to count channels and to
  /// keep the list.
  ///
  /// Returns null when the file cannot be read; the caller turns that into a
  /// message the user can act on.
  static Future<String?> readText(String path) async {
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      final bytes = await file.readAsBytes();
      try {
        return utf8.decode(bytes);
      } on FormatException {
        return latin1.decode(bytes);
      }
    } on Object {
      return null;
    }
  }
}
