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

  /// 项目对外提供的地址（如 `http://127.0.0.1:1905/interface.m3u`）。
  /// 空表示只有进程、没有可打开的页面。
  final String address;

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
