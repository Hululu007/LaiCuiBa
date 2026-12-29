import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/models/node_project.dart';
import 'package:lai_cui_ba/services/node_project_manager.dart';
import 'package:lai_cui_ba/services/runtime_paths.dart';
import 'package:lai_cui_ba/services/store.dart';

Future<AppStore> _emptyStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await store.removeSources([for (final source in store.sources) source.id]);
  return store;
}

NodeProject _project(
  String id, {
  String name = 'IPTV 面板',
  String address = '/interface.m3u',
  String directory = '',
  String entry = 'index.js',
}) => NodeProject(
  id: id,
  name: name,
  directory: directory.isEmpty ? 'C:/managed/$id' : directory,
  entry: entry,
  address: address,
);

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('等待超时');
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

void main() {
  setUp(() {
    AppStore.seedSampleUserData = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('项目输出自动注入直播源', () {
    test('首次启动新建 live 源，重复启动只更新同一张卡片', () async {
      final store = await _emptyStore();
      final project = _project(
        'p1',
        address: 'http://127.0.0.1:1905/interface.m3u',
      );
      await store.syncNodeSource(project, create: true);
      expect(store.sources, hasLength(1));
      final created = store.sources.single;
      expect(created.type, 'live');
      expect(created.name, 'IPTV 面板');
      expect(created.url, 'http://127.0.0.1:1905/interface.m3u');
      expect(created.nodeProjectId, 'p1');

      await store.syncNodeSource(
        _project(
          'p1',
          name: '改名后的面板',
          address: 'http://127.0.0.1:1906/live.m3u',
        ),
        create: true,
      );
      expect(store.sources, hasLength(1));
      expect(store.sources.single.id, created.id);
      expect(store.sources.single.name, '改名后的面板');
      expect(store.sources.single.url, 'http://127.0.0.1:1906/live.m3u');
    });

    test('地址为空或格式无效不注入；只有路径但端口未知时也不注入', () async {
      final store = await _emptyStore();
      await store.syncNodeSource(_project('p2', address: ''), create: true);
      await store.syncNodeSource(
        _project('p3', address: 'ftp://example.com/a.m3u'),
        create: true,
      );
      await store.syncNodeSource(
        _project('p4', address: '/interface.m3u'),
        create: true,
      );
      expect(store.sources, isEmpty);

      await store.syncNodeSource(
        _project('p1', address: 'http://127.0.0.1:1905/interface.m3u'),
        create: true,
      );
      await store.syncNodeSource(
        _project('p1', name: '只改名', address: ''),
        create: true,
      );
      expect(store.sources, hasLength(1));
      expect(store.sources.single.name, '只改名');
      expect(store.sources.single.url, 'http://127.0.0.1:1905/interface.m3u');
    });

    test('编辑同步（create:false）不会凭空新建源', () async {
      final store = await _emptyStore();
      await store.syncNodeSource(_project('never-started', name: '新名字'));
      expect(store.sources, isEmpty);

      await store.syncNodeSource(
        _project('p1', address: 'http://127.0.0.1:1905/interface.m3u'),
        create: true,
      );
      await store.syncNodeSource(
        _project('p1', name: '新名字', address: 'http://127.0.0.1:1907/x.m3u'),
      );
      expect(store.sources, hasLength(1));
      expect(store.sources.single.name, '新名字');
      expect(store.sources.single.url, 'http://127.0.0.1:1907/x.m3u');
    });

    test('删除项目连带删除关联源，普通源不受影响并回到可用的当前源', () async {
      final store = await _emptyStore();
      await store.syncNodeSource(
        _project('p1', address: 'http://127.0.0.1:1905/interface.m3u'),
        create: true,
      );
      final linked = store.sources.single;
      await store.addSource(
        const SourceInfo(
          id: 'plain-live',
          type: 'live',
          name: '手动直播',
          url: 'https://example.com/live.m3u',
        ),
      );
      await store.selectSource(linked.id);
      expect(store.currentSourceId, linked.id);

      await store.removeNodeSources('p1');
      expect(store.sources.map((source) => source.id), ['plain-live']);
      expect(store.currentSourceId, 'plain-live');
      // 别的项目不受影响：没有关联源时是空操作。
      await store.removeNodeSources('not-there');
      expect(store.sources, hasLength(1));
    });

    test('输出路径按运行时检测到的端口拼地址，旧完整链接原样保留', () {
      expect(nodeOutputSpecOf('/interface.m3u'), '/interface.m3u');
      expect(nodeOutputSpecOf(' /interface.m3u '), '/interface.m3u');
      expect(
        nodeOutputSpecOf('http://127.0.0.1:1905/interface.m3u'),
        'http://127.0.0.1:1905/interface.m3u',
      );
      expect(nodeOutputSpecOf(' https://example.com/a.m3u '),
          'https://example.com/a.m3u');
      expect(nodeOutputSpecOf(''), '');
      expect(nodeOutputSpecOf('interface.m3u'), '');
      expect(nodeOutputSpecOf('127.0.0.1:1905/interface.m3u'), '');
      expect(nodeOutputSpecOf('ftp://example.com/a.m3u'), '');
      expect(nodeOutputSpecOf('http://'), '');
      expect(nodeOutputSpecOf('/bad path'), '');

      expect(
        nodeResolveOutputUrl('/interface.m3u', 1905),
        'http://127.0.0.1:1905/interface.m3u',
      );
      expect(nodeResolveOutputUrl('/interface.m3u', null), '');
      expect(
        nodeResolveOutputUrl('http://127.0.0.1:1905/i.m3u', null),
        'http://127.0.0.1:1905/i.m3u',
      );
      expect(
        _project('p', address: '/interface.m3u').liveOutputUrlFor(1905),
        'http://127.0.0.1:1905/interface.m3u',
      );
      expect(_project('p', address: '').liveOutputUrlFor(1905), '');
    });

    test('nodeProjectId 只在与源关联时落盘，旧数据没有该字段也能读', () {
      const linked = SourceInfo(
        id: 'x',
        type: 'live',
        name: 'n',
        url: 'http://127.0.0.1:1905/i.m3u',
        nodeProjectId: 'p1',
      );
      final restored = SourceInfo.fromJson(linked.toJson());
      expect(restored.nodeProjectId, 'p1');

      const plain = SourceInfo(
        id: 'y',
        type: 'live',
        name: 'n',
        url: 'https://example.com/a.m3u',
      );
      expect(plain.toJson().containsKey('nodeProjectId'), isFalse);
      expect(SourceInfo.fromJson(plain.toJson()).nodeProjectId, '');
    });
  });

  group('首页按需拉起关联项目', () {
    test('当前源关联的项目不存在时，首页给出明确原因', () async {
      final store = await _emptyStore();
      final root = Directory.systemTemp.createTempSync('lcb-node-src-');
      final manager = NodeProjectManager(dataRoot: root.path, nodePath: '');
      addTearDown(() {
        manager.dispose();
        try {
          root.deleteSync(recursive: true);
        } on Object {
          // 临时目录清理是尽力而为。
        }
      });
      store.attachNodeProjects(manager);
      await store.removeSources([for (final s in store.sources) s.id]);
      await store.addSource(
        const SourceInfo(
          id: 'ghost-src',
          type: 'live',
          name: '幽灵项目',
          url: 'http://127.0.0.1:1905/interface.m3u',
          nodeProjectId: 'missing',
        ),
      );
      await store.selectSource('ghost-src');

      final feed = await store.liveCatalogue();
      expect(feed, isNotNull);
      expect(feed!.ok, isFalse);
      expect(feed.error, contains('已被删除'));
    });

    test('项目没有可用运行时：首页失败信息来自项目启动失败原因', () async {
      final store = await _emptyStore();
      final root = Directory.systemTemp.createTempSync('lcb-node-src-');
      final manager = NodeProjectManager(dataRoot: root.path, nodePath: '');
      addTearDown(() {
        manager.dispose();
        try {
          root.deleteSync(recursive: true);
        } on Object {
          // 临时目录清理是尽力而为。
        }
      });
      final id = await manager.add(
        _project(
          'p-no-rt',
          directory: root.path,
          address: 'http://127.0.0.1:1905/interface.m3u',
        ),
      );
      store.attachNodeProjects(manager);
      await store.syncNodeSource(manager.byId(id)!, create: true);
      await store.selectSource(store.sources.single.id);

      final feed = await store.liveCatalogue();
      expect(feed!.ok, isFalse);
      expect(feed.error, contains('Node.js 运行时'));

      final report = await store.probeLiveSource(store.sources.single);
      expect(report.error, contains('Node.js 运行时'));
    });

    test('真项目：首页自动启动关联项目并读出直播频道', () async {
      final runtime = RuntimePaths.resolve();
      if (runtime == null || !File(runtime.node).existsSync()) return;
      final store = await _emptyStore();
      final root = Directory.systemTemp.createTempSync('lcb-node-src-');
      final projectDir = Directory(p.join(root.path, 'panel'))
        ..createSync(recursive: true);
      File(
        p.join(projectDir.path, 'index.js'),
      ).writeAsStringSync('setInterval(() => {}, 1000);\n');
      final manager = NodeProjectManager(
        dataRoot: root.path,
        nodePath: runtime.node,
      );
      addTearDown(() async {
        await manager.shutdown();
        manager.dispose();
        try {
          root.deleteSync(recursive: true);
        } on Object {
          // 临时目录清理是尽力而为。
        }
      });
      store.attachNodeProjects(manager);
      store.nodeProjectReachProbe = (url) async => true;
      store.liveTextStub = (url) async => (
        text: '#EXTM3U\n'
            '#EXTINF:-1 group-title="自建",面板频道\n'
            'http://127.0.0.1:1905/ch1.m3u8\n',
        latencyMs: 5,
        error: null,
      );
      await store.removeSources([for (final s in store.sources) s.id]);
      final id = await manager.add(
        _project(
          'p-live',
          directory: projectDir.path,
          address: 'http://127.0.0.1:1905/interface.m3u',
        ),
      );
      store.attachNodeProjects(manager);
      await store.syncNodeSource(manager.byId(id)!, create: true);
      await store.selectSource(store.sources.single.id);

      expect(manager.isActive(id), isFalse);
      final feed = await store.liveCatalogue();
      expect(feed, isNotNull);
      expect(feed!.ok, isTrue, reason: feed.error);
      expect(manager.isActive(id), isTrue, reason: '首页应自动拉起项目');
      expect(feed.sections, isNotEmpty);
      expect(
        feed.sections.expand((section) => section.items).map((item) => item.title),
        contains('面板频道'),
      );
    });

    test('真项目：运行中补填输出路径立即补建关联源，端口来自运行时检测', () async {
      final runtime = RuntimePaths.resolve();
      if (runtime == null || !File(runtime.node).existsSync()) return;
      final store = await _emptyStore();
      final root = Directory.systemTemp.createTempSync('lcb-node-src-');
      final projectDir = Directory(p.join(root.path, 'panel'))
        ..createSync(recursive: true);
      File(p.join(projectDir.path, 'index.js')).writeAsStringSync(
        "const http = require('node:http');\n"
        "http.createServer((req, res) => res.end('ok'))"
        ".listen(0, '127.0.0.1');\n",
      );
      final manager = NodeProjectManager(
        dataRoot: root.path,
        nodePath: runtime.node,
      );
      addTearDown(() async {
        await manager.shutdown();
        manager.dispose();
        try {
          root.deleteSync(recursive: true);
        } on Object {
          // 临时目录清理是尽力而为。
        }
      });
      store.attachNodeProjects(manager);
      await store.removeSources([for (final s in store.sources) s.id]);

      final id = await manager.add(
        _project('p-edit', directory: projectDir.path, address: ''),
      );
      await manager.start(id);
      await _waitFor(() => manager.portOf(id) != null);
      expect(store.sources, isEmpty, reason: '没填路径时启动不建源');

      final running = manager.byId(id)!;
      await manager.update(running.copyWith(address: '/interface.m3u'));
      await _waitFor(
        () => store.sources.any((source) => source.nodeProjectId == id),
      );
      final injected = store.sources.singleWhere(
        (source) => source.nodeProjectId == id,
      );
      final port = manager.portOf(id)!;
      expect(injected.name, 'IPTV 面板');
      expect(injected.url, 'http://127.0.0.1:$port/interface.m3u');
    });

    test('真项目：检测到端口后自动生成关联直播源，删除项目连带删源', () async {
      final runtime = RuntimePaths.resolve();
      if (runtime == null || !File(runtime.node).existsSync()) return;
      final store = await _emptyStore();
      final root = Directory.systemTemp.createTempSync('lcb-node-src-');
      final projectDir = Directory(p.join(root.path, 'panel'))
        ..createSync(recursive: true);
      File(p.join(projectDir.path, 'index.js')).writeAsStringSync(
        "const http = require('node:http');\n"
        "http.createServer((req, res) => res.end('ok'))"
        ".listen(0, '127.0.0.1');\n",
      );
      final manager = NodeProjectManager(
        dataRoot: root.path,
        nodePath: runtime.node,
      );
      addTearDown(() async {
        await manager.shutdown();
        manager.dispose();
        try {
          root.deleteSync(recursive: true);
        } on Object {
          // 临时目录清理是尽力而为。
        }
      });
      store.attachNodeProjects(manager);
      await store.removeSources([for (final s in store.sources) s.id]);

      final id = await manager.add(
        _project('p-run', directory: projectDir.path),
      );
      await manager.start(id);
      await _waitFor(
        () =>
            manager.portOf(id) != null &&
            store.sources.any((source) => source.nodeProjectId == id),
      );
      final injected = store.sources.singleWhere(
        (source) => source.nodeProjectId == id,
      );
      final port = manager.portOf(id)!;
      expect(injected.type, 'live');
      expect(injected.name, 'IPTV 面板');
      expect(injected.url, 'http://127.0.0.1:$port/interface.m3u');

      // 停止项目保留关联源（收藏/历史按 sourceId 引用，不能断），
      // 本次检测到的端口随进程结束清空。
      await manager.stop(id);
      expect(manager.portOf(id), isNull);
      expect(
        store.sources.any((source) => source.nodeProjectId == id),
        isTrue,
      );

      await manager.remove(id);
      await _waitFor(
        () => store.sources.every((source) => source.nodeProjectId != id),
      );
      expect(store.sources, isEmpty);
    });
  });
}
