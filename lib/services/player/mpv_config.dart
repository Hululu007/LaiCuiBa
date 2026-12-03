/// 1.1.9「自定义 mpv.conf」的解析。
///
/// 原版明文：`一行一个，写法同 mpv.conf，例如：hwdec=mediacodec-copy /
/// video-sync=display-resample。在其它设置之后应用，可以覆盖它们。
/// # 开头的行是注释。`
///
/// 这里只做「文本 → 有序键值」这一步，应用交给播放页：
/// - 空行、`#` 注释、缺 `=`、空 key、带空格的 key 都是坏行，跳过；
/// - 后出现的同名 key 覆盖先出现的，和 mpv.conf 的覆盖语义一致；
/// - 值按原样保留（数字也是字符串），由 mpv 自己解析类型。
///
/// 不做白名单：mpv 不认识的属性会自己忽略，不能因为一行写错挡住播放。
class MpvConfig {
  const MpvConfig._();

  static Map<String, String> parse(String text) {
    final result = <String, String>{};
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq < 1) continue;
      final key = line.substring(0, eq).trim();
      if (key.isEmpty || key.contains(RegExp(r'\s'))) continue;
      final value = line.substring(eq + 1).trim();
      result[key] = value;
    }
    return result;
  }
}
