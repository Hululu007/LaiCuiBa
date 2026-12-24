/// 规范化项目声明的输出路径。
///
/// 接受两种写法：
/// - 路径：`/interface.m3u`（必须以 `/` 开头，不含空白）；端口由运行时
///   检测后拼成 `http://127.0.0.1:<端口>/interface.m3u`；
/// - 完整链接：`http://...` / `https://...`（带主机名），按原样使用，
///   兼容旧数据与需要固定端口的项目。
///
/// 空串或其他写法一律返回空串。
String nodeOutputSpecOf(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return '';
  if (text.startsWith('http://') || text.startsWith('https://')) {
    final uri = Uri.tryParse(text);
    if (uri != null && uri.host.isNotEmpty) return text;
    return '';
  }
  if (text.contains('://') || !text.startsWith('/')) return '';
  return text;
}

/// 把项目登记的输出路径和运行时检测到的 [port] 拼成可访问的地址。
///
/// 路径写法在端口未知（或进程未运行）时返回空串；完整链接不受端口影响。
String nodeResolveOutputUrl(String raw, int? port) {
  final spec = nodeOutputSpecOf(raw);
  if (spec.isEmpty) return '';
  if (!spec.startsWith('/')) return spec;
  if (port == null || port <= 0 || port > 65535) return '';
  return 'http://127.0.0.1:$port$spec';
}

/// 一个登记在本机、由自带 Node.js 运行时托管的项目（如 IPTV 面板、导出 M3U
/// 的本地服务）。
///
/// 和 [SourceInfo] 刻意分开存：源是可切换、可检测的内容入口，项目是一个
/// 有进程生命周期的本地目录，两者只有「都显示在资源页」这一层交集。
class NodeProject {
  const NodeProject({
    required this.id,
    required this.name,
    required this.directory,
    required this.entry,
    this.args = const [],
    this.address = '',
    this.createdAt = 0,
  });

  final String id;
  final String name;

  /// 项目根目录的绝对路径。运行时以此作为工作目录。
  final String directory;

  /// 入口脚本，相对 [directory] 的路径（如 `dsp-start.js`）。
  final String entry;

  /// 启动时追加到入口脚本后的命令行参数。
  final List<String> args;

  /// 输出路径（如 `/interface.m3u`）或完整地址，登记时必填。端口在项目
  /// 启动后由运行时自动检测。
  final String address;

  /// 规范化后的输出路径/完整链接；无效时为空串。
  String get outputSpec => nodeOutputSpecOf(address);

  /// 结合运行时检测到的监听端口 [port] 得到的访问地址；端口未知时为空串。
  String liveOutputUrlFor(int? port) => nodeResolveOutputUrl(address, port);

  final int createdAt;

  NodeProject copyWith({
    String? id,
    String? name,
    String? directory,
    String? entry,
    List<String>? args,
    String? address,
    int? createdAt,
  }) =>
      NodeProject(
        id: id ?? this.id,
        name: name ?? this.name,
        directory: directory ?? this.directory,
        entry: entry ?? this.entry,
        args: args ?? this.args,
        address: address ?? this.address,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'directory': directory,
    'entry': entry,
    if (args.isNotEmpty) 'args': args,
    if (address.isNotEmpty) 'address': address,
    'createdAt': createdAt,
  };

  factory NodeProject.fromJson(Map<String, dynamic> json) => NodeProject(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    directory: '${json['directory'] ?? ''}',
    entry: '${json['entry'] ?? ''}',
    args: [
      for (final arg in (json['args'] as List? ?? const [])) '$arg',
    ],
    address: '${json['address'] ?? ''}',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
  );
}
