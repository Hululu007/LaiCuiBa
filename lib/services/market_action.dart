/// 应用市场类源（`csp_MarketCAT`）给条目下发的动作指令解析。
///
/// 原版缓存里这类条目的 `action` 有三种取值：
///   - zip 直链（如 `http://host/仅供测试/小虎斑.zip/小虎斑.zip`）→ 下载并更新本地源包；
///   - `说明-<url>` → 用系统浏览器打开网站；
///   - 纯文字（如 `更新提示开关`）→ 应用内开关动作。
/// 没有 action 的条目是普通影视卡片，照常进详情页。
library;

import 'dart:convert' show utf8;
import 'dart:io';

import 'package:dio/dio.dart' show Options;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'idna_host.dart' show normalizeUriHost;
import 'network_settings.dart' show NetworkSettings;

/// 一个市场条目动作的种类。
enum MarketActionKind {
  /// 没有动作指令，按普通影视卡片处理。
  none,

  /// 下载 zip 包并更新本地源。
  localUpdate,

  /// 打开外部网站。
  website,

  /// 切换更新提示开关。
  noticeToggle,
}

class MarketAction {
  const MarketAction(this.kind, [this.value]);

  final MarketActionKind kind;

  /// website / localUpdate 的 URL，其余为 null。
  final String? value;
}

/// 把源下发的 action 字符串归一成一个动作。`说明-` 是原版标记网站的前缀，
/// zip 以 http(s) 开头且路径含 `.zip`，纯文字 `更新提示开关` 是应用内动作。
MarketAction parseMarketAction(String? raw) {
  final action = raw?.trim() ?? '';
  if (action.isEmpty) return const MarketAction(MarketActionKind.none);

  if (action.startsWith('说明-')) {
    final url = action.substring('说明-'.length).trim();
    if (url.isNotEmpty) {
      return MarketAction(MarketActionKind.website, url);
    }
  }

  final lower = action.toLowerCase();
  if ((lower.startsWith('http://') || lower.startsWith('https://')) &&
      lower.contains('.zip')) {
    return MarketAction(MarketActionKind.localUpdate, action);
  }

  if (action == '更新提示开关') {
    return const MarketAction(MarketActionKind.noticeToggle);
  }

  return const MarketAction(MarketActionKind.none);
}

/// 市场包服务器会在同一个 keep-alive 连接上对跳转目标继续回 302，形成死循环；
/// 换一条新连接请求同一地址则正常 200。因此这里关闭 dio 的自动跳转，逐跳用
/// 全新 dio（也就是全新 HttpClient/连接）请求，并在跳转间删掉上一跳的 302 正文。
const _marketRedirectLimit = 6;

/// 服务端把中文直接写进 Location（未按 RFC 百分号编码），Dio 会按 Latin-1
/// 解成 `ä»ä¾æµè¯`。按 UTF-8 还原字节，百分号编码部分保持原样。
String decodeMarketLocation(String value) {
  if (value.codeUnits.any((code) => code > 0xff)) return value;
  try {
    return utf8.decode(value.codeUnits);
  } on FormatException {
    return value;
  }
}

/// 解析一跳 Location：支持绝对/相对地址，并对新 host 再做一次 IDNA 规范化。
Uri marketRedirectUri(Uri current, String location) =>
    normalizeUriHost(current.resolve(decodeMarketLocation(location)));

/// 下载到本地用的文件名。URL path 里的中文常是百分号编码，直接拿来当文件名
/// 会让导入弹框的包名显示成 `%E5%B0%8F...`，这里先还原。
String marketDownloadName(Uri uri) {
  final name = p.basename(uri.path);
  if (name.isEmpty || name == '/') return 'market.zip';
  try {
    return Uri.decodeComponent(name);
  } on Object {
    return name;
  }
}

/// 下载一个市场 zip 包到应用临时目录，返回本地路径。
///
/// 走 [NetworkSettings] 的 dio，继承用户的代理/UA 设置；域名先做 IDNA 规范化
/// （市场包地址常带中文域名）。成功返回文件路径，任何失败返回 null，由调用方
/// 给出用户可见的提示。
Future<File?> downloadMarketZip(String url) async {
  try {
    var uri = normalizeUriHost(Uri.parse(url));
    final safeName = marketDownloadName(uri);
    final dir = await Directory.systemTemp.createTemp('lcb_market_');
    final target = File(p.join(dir.path, safeName));
    final seen = <Uri>{uri};

    for (var hop = 0; hop < _marketRedirectLimit; hop++) {
      // 每跳都新建 dio：复用连接会让本站的 302 无限回跳，实测换连接即 200。
      final dio = NetworkSettings.createDio(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 60),
      );
      try {
        final response = await dio.downloadUri(
          uri,
          target.path,
          options: Options(
            followRedirects: false,
            validateStatus: (status) =>
                status != null && status >= 200 && status < 400,
          ),
        );

        final status = response.statusCode ?? 0;
        if (status >= 200 && status < 300) {
          return target.existsSync() && target.lengthSync() > 0 ? target : null;
        }

        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.isEmpty) return null;
        final next = marketRedirectUri(uri, location);
        if (!seen.add(next)) return null;
        uri = next;
        if (target.existsSync()) await target.delete();
      } finally {
        dio.close(force: true);
      }
    }
    return null;
  } on Object {
    return null;
  }
}

const _kMarketNotice = 'marketUpdateNotice';

/// 「更新提示开关」是否开启，默认开。独立键，不动应用自身的版本更新检查设置。
bool marketNoticeEnabled(SharedPreferences prefs) =>
    prefs.getBool(_kMarketNotice) ?? true;

/// 翻转更新提示开关，返回翻转后的值。
Future<bool> toggleMarketNotice(SharedPreferences prefs) async {
  final next = !marketNoticeEnabled(prefs);
  await prefs.setBool(_kMarketNotice, next);
  return next;
}
