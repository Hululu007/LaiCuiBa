import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import '../../core/assets.dart';
import '../network_settings.dart';
import '../source_import.dart' show appDataDirectory;
import '../store.dart';
import 'rex_decrypt.dart';
import 'widget_models.dart';
import 'widget_runtime.dart';

/// 自定义页面与组件仓库的管理中心，对应原版 `widget_center.dart`。
///
/// 页面表、仓库表、组件元数据与本机代理配置都挂在 [AppSettings] 上（原始
/// JSON），所以备份会把页面和组件一起带走；代理按原版说明只保存在本机、
/// 不随备份同步（`WidgetProxy` 存在设置里但实际不会被 exportBundle 写入）。
class WidgetCenter {
  WidgetCenter._();

  static Directory directory() {
    final dir = Directory(
      p.join(appDataDirectory().path, 'widgets'),
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  // -------------------------------------------------------------------------
  // 自定义页面
  // -------------------------------------------------------------------------

  static List<CustomPage> pages(AppStore store) => [
    for (final raw in store.settings.customPages)
      if ((raw['id'] as String?)?.isNotEmpty ?? false)
        CustomPage.fromJson(raw),
  ];

  static CustomPage? page(AppStore store, String id) {
    for (final page in pages(store)) {
      if (page.id == id) return page;
    }
    return null;
  }

  static CustomPage? homePage(AppStore store) {
    final id = store.settings.homePageId;
    return id.isEmpty ? null : page(store, id);
  }

  static Future<void> savePage(AppStore store, CustomPage page) async {
    final updated = pages(store);
    final index = updated.indexWhere((candidate) => candidate.id == page.id);
    if (index >= 0) {
      updated[index] = page;
    } else {
      updated.add(page);
    }
    await _write(store, pages: updated);
  }

  static Future<void> deletePage(AppStore store, String id) async {
    final updated = pages(store)..removeWhere((page) => page.id == id);
    final home = store.settings.homePageId == id ? '' : store.settings.homePageId;
    await _write(store, pages: updated, homePageId: home);
  }

  /// 空 id 表示回到资源自己的首页。
  static Future<void> setHomePage(AppStore store, String? id) async {
    final pageId = id == null || id.isEmpty ? '' : id;
    if (pageId.isNotEmpty && page(store, pageId) == null) return;
    await _write(store, homePageId: pageId);
    // A concrete home page retires TMDB mode; otherwise the home screen would
    // keep showing TMDB while this page is marked as the chosen home.
    await store.setTmdbHomeData(false);
  }

  // -------------------------------------------------------------------------
  // 组件仓库
  // -------------------------------------------------------------------------

  static List<WidgetRepo> repos(AppStore store) => [
    for (final raw in store.settings.widgetRepos)
      if ((raw['id'] as String?)?.isNotEmpty ?? false)
        WidgetRepo.fromJson(raw),
  ];

  static List<WidgetInfo> widgets(AppStore store) => [
    for (final raw in store.settings.widgetItems)
      if ((raw['id'] as String?)?.isNotEmpty ?? false)
        WidgetInfo.fromJson(raw),
  ];

  static WidgetInfo? widget(AppStore store, String id) {
    for (final widget in widgets(store)) {
      if (widget.id == id) return widget;
    }
    return null;
  }

  static WidgetProxy proxy(AppStore store) =>
      WidgetProxy.fromJson(store.settings.widgetProxy);

  static List<String> recentLogs(AppStore store) {
    final runtime = store.widgets;
    if (runtime == null) return const [];
    return runtime.recentLog
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
  }

  /// 导入一个脚本地址、JSON 仓库索引或本地文件。
  ///
  /// 索引里的每一项都单独导入，返回第一个仓库；任何一个脚本不是组件时整批
  /// 失败，不把半套仓库留在设置里。
  static Future<WidgetRepo?> importAddress(
    AppStore store,
    String address, {
    String? name,
  }) async {
    final input = address.trim();
    if (input.isEmpty) throw const FormatException('请输入组件地址');
    if (store.widgets == null) {
      throw const FormatException('组件运行环境没有启动起来');
    }

    final isFile = !input.contains('://') && File(input).existsSync();
    if (isFile && p.extension(input).toLowerCase() == '.json') {
      final data = jsonDecode(await File(input).readAsString());
      return _importIndex(store, data, name: name);
    }

    final bytes = isFile
        ? await File(input).readAsBytes()
        : await _fetch(input);
    if (!isFile && _looksLikeJson(bytes)) {
      final data = jsonDecode(utf8.decode(bytes));
      return _importIndex(store, data, name: name);
    }
    if (bytes.length > 8 * 1024 * 1024) {
      throw const FormatException('组件文件过大');
    }

    // REXENC 组件要先经官方在线服务解密，拿到的是普通 JS 源码后再走下面的
    // 元数据识别与落盘；服务不可用时如实报错，不把密文当成组件。
    final sourceBytes = await _decryptIfNeeded(input, bytes);
    final digest = md5.convert(sourceBytes).toString();
    final saved = File(p.join(directory().path, '$digest.js'));
    await saved.writeAsBytes(sourceBytes, flush: true);
    return _registerScript(store, saved: saved, address: input, name: name);
  }

  /// Reads a script's metadata and records it as a repo with one widget.
  /// Shared by address/file import (content-addressed copy) and built-in
  /// restore (fixed `builtin.<name>.js` file).
  static Future<WidgetRepo> _registerScript(
    AppStore store, {
    required File saved,
    required String address,
    String? name,
  }) async {
    WidgetMeta meta;
    try {
      meta = await store.widgets!.meta(saved.path);
    } on FormatException catch (error) {
      throw FormatException(error.message);
    } on Object catch (error) {
      final message = '$error';
      if (message.contains('WidgetMetadata not found')) {
        throw const FormatException('不是组件脚本：没有找到 WidgetMetadata');
      }
      throw FormatException(message);
    }

    final repoId = 'repo-${DateTime.now().microsecondsSinceEpoch}';
    final repo = WidgetRepo(
      id: repoId,
      address: address,
      name: (name ?? '').trim().isEmpty ? meta.title : name!.trim(),
      localPath: saved.path,
      widgetIds: [meta.id],
    );
    final widget = WidgetInfo(
      id: meta.id,
      repoId: repoId,
      scriptPath: saved.path,
      title: meta.title,
      description: meta.description,
      version: meta.version,
      author: meta.author,
      icon: meta.icon,
      modules: [
        for (final module in meta.modules)
          WidgetModule(
            id: module.id,
            title: module.title,
            functionName: module.functionName,
            type: module.type,
            params: module.params,
          ),
      ],
    );

    final allRepos = repos(store)
      ..removeWhere((r) => r.address == address || r.widgetIds.contains(widget.id));
    final allWidgets = widgets(store)..removeWhere((w) => w.id == widget.id);
    allRepos.add(repo);
    allWidgets.add(widget);
    await _write(store, repos: allRepos, widgetItems: allWidgets);
    return repo;
  }

  static Future<List<int>> _decryptIfNeeded(String input, List<int> bytes) async {
    final byAddress = _isRexAddress(input);
    final byContent = RexDecrypt.isEncrypted(bytes);
    if (!byAddress && !byContent) return bytes;

    final result = byAddress && input.contains('://')
        ? await RexDecrypt.decryptAddress(input)
        : await RexDecrypt.decryptContent(bytes);
    if (!result.ok) throw FormatException(result.displayMessage);
    return utf8.encode(result.plaintext!);
  }

  static bool _isRexAddress(String input) {
    final path = input.split('?').first.split('#').first;
    return p.extension(path).toLowerCase() == '.rex';
  }

  static Future<WidgetRepo?> _importIndex(
    AppStore store,
    Object? data, {
    String? name,
  }) async {
    final entries = data is Map ? data['widgets'] ?? data['repos'] : data;
    if (entries is! List || entries.isEmpty) {
      throw const FormatException('仓库索引里没有组件');
    }
    WidgetRepo? first;
    for (final entry in entries) {
      final address = entry is String
          ? entry
          : (entry is Map ? '${entry['url'] ?? entry['address'] ?? ''}' : '');
      if (address.isEmpty || address == 'null') continue;
      final entryName = entry is Map ? '${entry['name'] ?? entry['title'] ?? ''}' : '';
      final repo = await importAddress(
        store,
        address,
        name: entryName.isEmpty ? name : entryName,
      );
      first ??= repo;
    }
    if (first == null) throw const FormatException('仓库索引里没有组件');
    return first;
  }

  /// 内置组件库的脚本 id（原版 1.0.6 起随应用分发，1.1.9 仍在）。
  ///
  /// 与 `assets/widgets/` 一一对应；恢复时按这些名字读资产。顺序跟原版一致。
  static const builtinIds = <String>[
    'builtin.bangumi',
    'builtin.douban',
    'builtin.mikan',
    'builtin.tmdb',
  ];

  /// 恢复随应用分发的内置组件库，返回新导入的组件数。
  ///
  /// 已存在的组件（按 id 判定）原样跳过，所以用户删掉某个内置组件后只需
  /// 恢复它，不会覆盖本地已有的新版。内置脚本按原版固定名落到 widgets
  /// 目录（`builtin.<name>.js`），第三方导入的脚本仍是内容 md5 命名。
  static Future<int> restoreBuiltins(AppStore store) async {
    if (store.widgets == null) {
      throw const FormatException('组件运行环境没有启动起来');
    }
    final existing = {for (final widget in widgets(store)) widget.id};
    var restored = 0;
    for (final id in builtinIds) {
      if (existing.contains(id)) continue;
      final asset = LcbAssets.widgetScript(id.split('.').last);
      final bytes = await rootBundle.load(asset).then(
        (data) => data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        ),
      );
      final saved = File(p.join(directory().path, '$id.js'));
      await saved.writeAsBytes(bytes, flush: true);
      // 不传 name，让仓库显示脚本自己的标题。
      await _registerScript(store, saved: saved, address: asset);
      restored++;
    }
    return restored;
  }

  /// 旧版本内置脚本按内容 md5（更早是 `builtin-<名>.js`）存放在 widgets 目录，
  /// 原版用的是固定名 `builtin.<名>.js`。把已登记的内置脚本复制到固定名、
  /// 同步记录里的路径，并清掉不再被引用的旧脚本文件；不重建仓库，也不改
  /// 组件的标题/模块等元数据。幂等。
  static Future<int> migrateBuiltinScripts(AppStore store) async {
    final dir = directory();
    final allWidgets = widgets(store);
    final allRepos = repos(store);
    final stale = <String>{};
    var moved = 0;
    var changed = false;
    for (var i = 0; i < allWidgets.length; i++) {
      final widget = allWidgets[i];
      if (!builtinIds.contains(widget.id)) continue;
      final target = File(p.join(dir.path, '${widget.id}.js'));
      final oldPath = widget.scriptPath;
      final old = File(oldPath);
      if (p.normalize(oldPath) == p.normalize(target.path)) {
        if (target.existsSync()) continue;
      } else if (old.existsSync()) {
        if (!target.existsSync()) {
          try {
            old.copySync(target.path);
            moved++;
          } on FileSystemException {
            continue;
          }
        }
        stale.add(oldPath);
      } else if (!target.existsSync()) {
        try {
          final asset = LcbAssets.widgetScript(widget.id.split('.').last);
          final data = await rootBundle.load(asset);
          target.writeAsBytesSync(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true,
          );
          moved++;
        } on Object {
          continue;
        }
      } else {
        continue;
      }
      allWidgets[i] = widget.copyWith(scriptPath: target.path);
      for (var j = 0; j < allRepos.length; j++) {
        final repo = allRepos[j];
        if (repo.id != widget.repoId && !repo.widgetIds.contains(widget.id)) {
          continue;
        }
        allRepos[j] = WidgetRepo(
          id: repo.id,
          address: repo.address,
          name: repo.name,
          localPath: target.path,
          widgetIds: repo.widgetIds,
        );
      }
      changed = true;
    }
    // 旧脚本文件只在没有任何记录再引用它时才删：内容寻址的文件可能被
    // 别的组件共用，不能因为搬走一个内置项就删掉。
    if (stale.isNotEmpty) {
      final referenced = <String>{
        for (final widget in allWidgets) p.normalize(widget.scriptPath),
        for (final repo in allRepos)
          if (repo.localPath.isNotEmpty) p.normalize(repo.localPath),
      };
      for (final path in stale) {
        if (referenced.contains(p.normalize(path))) continue;
        final file = File(path);
        if (!file.existsSync()) continue;
        if (p.normalize(p.dirname(path)) != p.normalize(dir.path)) continue;
        try {
          file.deleteSync();
        } on FileSystemException {
          // 留着旧文件只是多占一点磁盘。
        }
      }
    }
    if (changed) {
      await _write(store, repos: allRepos, widgetItems: allWidgets);
    }
    return moved;
  }

  static Future<void> deleteRepo(AppStore store, String id) async {
    final repo = repos(store).firstWhere(
      (candidate) => candidate.id == id,
      orElse: () => const WidgetRepo(id: '', address: ''),
    );
    final remaining = repos(store)..removeWhere((r) => r.id == id);
    final items = widgets(store)
      ..removeWhere((widget) => widget.repoId == id);
    await _write(store, repos: remaining, widgetItems: items);
    if (repo.localPath.isNotEmpty &&
        !items.any((widget) => widget.scriptPath == repo.localPath)) {
      final file = File(repo.localPath);
      if (file.existsSync()) await file.delete();
    }
  }

  static Future<void> setWidgetGroup(
    AppStore store,
    String widgetId,
    String group,
  ) async {
    final items = widgets(store);
    final index = items.indexWhere((widget) => widget.id == widgetId);
    if (index < 0) return;
    items[index] = items[index].copyWith(group: group.trim());
    await _write(store, widgetItems: items);
  }

  static Future<void> setProxy(AppStore store, WidgetProxy value) async {
    await _write(store, proxy: value);
    await store.widgets?.applyProxy(value);
  }

  static Future<List<int>> _fetch(String url) async {
    final client = NetworkSettings.createHttpClient(
      connectionTimeout: const Duration(seconds: 15),
    );
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('组件地址返回 HTTP ${response.statusCode}');
      }
      return await response.fold<List<int>>(<int>[], (bytes, chunk) => bytes..addAll(chunk));
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('组件地址打不开：$error');
    } finally {
      client.close();
    }
  }

  static bool _looksLikeJson(List<int> bytes) {
    final head = utf8
        .decode(bytes.length > 64 ? bytes.sublist(0, 64) : bytes, allowMalformed: true)
        .trimLeft();
    return head.startsWith('{') || head.startsWith('[');
  }

  static Future<void> _write(
    AppStore store, {
    List<CustomPage>? pages,
    String? homePageId,
    List<WidgetRepo>? repos,
    List<WidgetInfo>? widgetItems,
    WidgetProxy? proxy,
  }) async {
    final settings = store.settings;
    await store.updateSettings(
      settings.copyWith(
        customPages: pages == null
            ? settings.customPages
            : [for (final page in pages) page.toJson()],
        homePageId: homePageId ?? settings.homePageId,
        widgetRepos: repos == null
            ? settings.widgetRepos
            : [for (final repo in repos) repo.toJson()],
        widgetItems: widgetItems == null
            ? settings.widgetItems
            : [for (final widget in widgetItems) widget.toJson()],
        // 代理按原版不进备份，所以这里只写内存设置与宿主，不写 prefs。
        widgetProxy: proxy == null ? settings.widgetProxy : proxy.toJson(),
      ),
    );
  }
}
