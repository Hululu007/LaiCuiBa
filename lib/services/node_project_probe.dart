import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 登记表单的默认值：[name] 取 `package.json` 的 `name`（没有就用目录名），
/// [entry] 取 `main`，没写就按 Node 的惯例探测常见入口文件。
class NodeProjectProbe {
  const NodeProjectProbe({required this.name, required this.entry});

  final String name;
  final String entry;
}

const _entryCandidates = <String>[
  'index.js',
  'server.js',
  'app.js',
  'main.js',
];

/// 读取 [directory] 里的 `package.json` 给登记表单填默认值。
///
/// 不做任何写操作、不跑 npm；读不了或不是 JSON 时退回目录名与空入口，
/// 由用户在表单里自己补。
Future<NodeProjectProbe> probeNodeProject(String directory) async {
  var name = '';
  var entry = '';
  final pkg = File(p.join(directory, 'package.json'));
  try {
    if (pkg.existsSync()) {
      final decoded = jsonDecode(await pkg.readAsString());
      if (decoded is Map) {
        final rawName = decoded['name'];
        if (rawName is String) name = rawName.trim();
        final main = decoded['main'];
        if (main is String) entry = main.trim();
      }
    }
  } on Object {
    // 损坏的 package.json 不阻断登记：入口由用户手填。
  }
  entry = entry.replaceAll('\\', '/');
  if (entry.startsWith('./')) entry = entry.substring(2);
  if (entry.isEmpty) {
    for (final candidate in _entryCandidates) {
      if (File(p.join(directory, candidate)).existsSync()) {
        entry = candidate;
        break;
      }
    }
  }
  if (name.isEmpty) name = p.basename(p.normalize(directory));
  return NodeProjectProbe(name: name, entry: entry);
}
