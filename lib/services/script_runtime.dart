import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'jar_address.dart';
import 'js_host.dart';
import 'local_file_scheme.dart';
import 'local_proxy.dart';
import 'network_settings.dart';
import 'py_host.dart';
import 'source_host.dart';
import 'tvbox_source.dart';

/// True when [api] names a Python source rather than a catvod bundle.
///
/// Only the extension is checked, because every runtime addresses its sources
/// the same way otherwise (`http(s)://…/main.py` is a normal TVBox api, and a
/// config written on Windows may carry a backslash path).
bool isPyApi(String api) => _extensionOf(api) == '.py';

/// The platform id an expanded child site selects through its ext, or null
/// when the ext carries no `__aggregatePlatform`.
String? aggregatePlatformOf(String ext) {
  final raw = ext.trim();
  if (!raw.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final value = '${decoded['__aggregatePlatform'] ?? ''}'.trim();
    return value.isEmpty ? null : value;
  } on FormatException {
    return null;
  }
}

/// True when [api] names a TVBox-style `.js` source.
///
/// This is *not* a 猫源: a catvod bundle is a directory exported through
/// `start(config)`, while a `.js` site is a single file of synchronous global
/// functions (`homeContent`, `req`, `pdfh`, …). See `assets/runtime/node/
/// js_site_host.js`.
///
/// `…/index.js` is excluded on purpose: that is the entry file of a catvod
/// bundle, not a single-file site. The two look identical by extension and mean
/// opposite things, and the 猫源 host already knows how to load the former.
bool isJsApi(String api) {
  if (_extensionOf(api) != '.js') return false;
  final path = api.trim().toLowerCase().split('?').first;
  return !path.endsWith('/index.js') && !path.endsWith(r'\index.js');
}

/// True when [api] names a jar-backed TVBox spider, e.g. `csp_WoGGGuard`.
///
/// The name after `csp_` is a class inside the config's `spider` jar; it is not
/// a file path, so it must never be handed to [_localFileFor]. On Android the
/// jar is dex-loaded in-process; other platforms have no DexClassLoader.
bool isCspApi(String api) => api.trim().toLowerCase().startsWith('csp_');

/// True when [api] is handled by a script runtime at all (Python or js), i.e.
/// not by the 猫源 host and not a jar.
bool isScriptApi(String api) => isPyApi(api) || isJsApi(api);

/// True when [api] is served by [ScriptRuntime] in any form -- Python, a
/// single-file js site, or a `csp_*` jar spider. The store uses this to decide
/// whether a source has sites the script/jar hosts can answer, as opposed to a
/// CMS interface, a mount or a cat bundle.
bool isRuntimeApi(String api) => isScriptApi(api) || isCspApi(api);

/// True when [url] addresses a catvod (猫源) bundle: a remote
/// `.../index.js.md5` checksum / `.../index.js` entry, or the staged local
/// `file:///.../index.js` written by ZIP / folder import.
///
/// This is the one address-shape test shared by source-type migration, the
/// add-source form and the runtime gate. Keeping a single definition matters:
/// the three must agree on what counts as a 猫源, or a migrated source would be
/// tagged `cat` while the runtime still refuses to boot it.
bool isCatBundleAddress(String url) {
  final address = url.trim().toLowerCase();
  if (address.startsWith('file:')) {
    // A locally imported catvod bundle points at its staged `index.js`.
    return address.endsWith('.md5') || address.endsWith('/index.js');
  }
  if (!address.startsWith('http://') && !address.startsWith('https://')) {
    return false;
  }
  return address.endsWith('.md5') || address.endsWith('/index.js');
}

String _extensionOf(String api) {
  final address = api.trim().toLowerCase();
  if (address.isEmpty) return '';
  final path = address.split('?').first;
  if (path.endsWith('.py')) return '.py';
  if (path.endsWith('.js')) return '.js';
  return '';
}

/// What the rest of the app asks of the script runtimes.
///
/// Kept as an interface so the store can be tested without either runtime: a
/// test hands in a fake that returns a [TvBoxSource] over a canned host.
abstract class ScriptSources {
  /// A source ready to answer `home` / `category` / `search` / `detail` /
  /// `player` for one site of [source], or null when it cannot be started.
  Future<TvBoxSource?> sourceFor({
    required SourceInfo source,
    required SiteInfo site,
  });

  /// The site list with every aggregate file expanded into the platforms its
  /// `SITES` declares, or null when nothing expanded (the caller keeps the
  /// source as it is).
  Future<List<SiteInfo>?> expandSites(SourceInfo source);

  /// Why the last [sourceFor] returned null. Null once something worked.
  String? get lastError;

  Future<void> dispose();
}

/// Owns the script runtimes (CPython and, when configured, Node), the app-side
/// proxy listener, and the sources that run on top of them.
///
/// Everything is lazy: a build that never opens a TVBox source never starts an
/// interpreter. The listener has to come up first because the port is part of
/// the host's contract (`self.getProxyUrl()` / `getProxyUrl()` point at it),
/// which is why the two are created together rather than independently.
///
/// [site]'s `api` decides which runtime serves it: a `.py` file goes to
/// [PyHost], a `.js` file to [JsHost]. Both answer the same line-JSON protocol,
/// so everything downstream sees one kind of source.
///
/// A remote file is fetched once and kept in [cacheDir] under a hash of its URL
/// (plus its own extension), so the second launch costs no download; editing
/// the URL yields a different hash and a fresh copy.
class ScriptRuntime implements ScriptSources {
  ScriptRuntime({
    required this.pythonPath,
    required this.hostScript,
    required this.cacheDir,
    this.nodePath,
    this.jsHostScript,
    this.jsDataDir,
    this.hostFactory,
    this.androidJsHost = false,
    this.jarAvailable,
    this.spiderResolver,
  });

  final String pythonPath;
  final String hostScript;
  final Directory cacheDir;

  /// `node.exe`, `js_site_host.js` and the directory the js `local` store may
  /// write to. All three are needed before a `.js` site can run; a build that
  /// only synced the Python side says so instead of failing obscurely.
  final String? nodePath;
  final String? jsHostScript;
  final String? jsDataDir;

  /// Overrides how a child is built, for tests that drive a fake host and for
  /// Android's in-process runtimes. Null means the real host for the requested
  /// runtime. [kind] is `py`, `js` or `jar`. A null return falls back to
  /// [_buildHost], so a factory only has to answer for the kinds it overrides.
  final SourceHost? Function(String kind)? hostFactory;

  /// Whether a jar runtime can exist on this platform at all. Null means
  /// "infer from [hostFactory]"; see [supportsJar].
  ///
  /// Two assemblies need this, for opposite reasons:
  /// - Android in the MIT build injects a factory that only answers `py`, so a
  ///   non-null factory there must not be read as "jar works".
  /// - Android in the GPL build injects a real in-process jar host, so the
  ///   inference is already right and this stays null.
  final bool? jarAvailable;

  /// True when `.js` sites are served by the in-process Android QuickJS host
  /// rather than a Node child process. Set through the constructor so desktop
  /// tests keep the old path and its assertions.
  final bool androidJsHost;

  /// A source file larger than this is not a source. Bounded so a URL that
  /// points at a video cannot fill the disk.
  static const maxSourceBytes = 8 * 1024 * 1024;

  /// How long a failed start is remembered before it is worth retrying. Booting
  /// a runtime that is missing fails the same way every time, and a search page
  /// fires a call per keystroke.
  static const _retryAfter = Duration(seconds: 5);

  /// One host per runtime (`py` / `js`), started on first use.
  final Map<String, SourceHost> _hosts = {};
  final Map<String, Future<SourceHost?>> _starting = {};
  final Map<String, DateTime> _failedAt = {};

  /// The host that served the most recent [sourceFor]; `/proxy` hands requests
  /// to it so a source's `localProxy` is reached without inventing a routing
  /// table the source cannot fill in.
  SourceHost? _activeHost;

  LocalProxyServer? _server;
  String? _lastError;

  /// One [TvBoxSource] per `source|site`, so the host keeps its loaded module
  /// (and the login token inside it) instead of re-running `init` every call.
  final Map<String, TvBoxSource> _sources = {};

  /// Refreshes a source's `spider` (jar) address from its subscription. Injected
  /// by the app so this runtime need not depend on the HTTP config layer; a
  /// null resolver means "no refresh available", and the stored snapshot is
  /// the only address. Returning null or empty likewise falls back to it.
  final Future<String?> Function(SourceInfo source)? spiderResolver;

  /// A subscription is re-read at most once per source in this window. Browsing
  /// opens many sites from one source; without the window every `sourceFor`
  /// would pull the whole config again. Five minutes is short enough that an
  /// author's jar update is picked up within a session.
  static const _spiderTtl = Duration(minutes: 5);
  /// A failed refresh is retried after a shorter pause, so an offline
  /// subscription falls back quickly without costing every call a timeout.
  static const _spiderFailureTtl = Duration(seconds: 30);
  /// A refresh is best-effort: the stored snapshot is always usable, so a
  /// hanging resolver must not hold the source open indefinitely.
  static const _spiderResolveTimeout = Duration(seconds: 6);
  final Map<String, ({String address, DateTime at, bool resolved})>
  _resolvedSpider = {};
  final Map<String, Future<String?>> _resolvingSpider = {};

  @override
  String? get lastError => _lastError;

  /// The port the source sees as `127.0.0.1:<port>`. 0 when not running.
  int get port => _server?.port ?? 0;

  bool get isRunning => _hosts.isNotEmpty;

  /// Whether a `.js` site can run at all.
  ///
  /// On Android the GPLv3 QuickJS runtime is bundled in the app, so there is
  /// no node.exe to probe: [hostFactory] supplies the in-process host instead.
  /// Desktop still needs the synced Node binary and js_site_host.js.
  bool get supportsJs => androidJsHost
      ? hostFactory != null
      : nodePath != null && jsHostScript != null && jsDataDir != null;

  /// True when a `csp_*` jar site can run.
  ///
  /// A non-null [hostFactory] is not enough to answer this: an assembly may
  /// inject a factory that answers only some kinds. Those assemblies pass
  /// [jarAvailable] to say so; the rest fall back to "the factory is there".
  bool get supportsJar => jarAvailable ?? hostFactory != null;

  /// The current `spider` address for [source].
  ///
  /// [SourceInfo.spider] is a snapshot taken at import/check time. A publisher
  /// can move the jar to a new address while the stored snapshot stays old,
  /// which pins the client to a stale (sometimes anti-crack) build. When a
  /// resolver is present, read the subscription at use time instead, cached
  /// briefly; any failure falls back to the stored address so an unreachable
  /// subscription never turns a working source into "no jar address".
  Future<String> _freshSpiderAddress(SourceInfo source) async {
    final snapshot = source.spider.trim();
    final resolver = spiderResolver;
    final url = source.url.trim();
    if (resolver == null || url.isEmpty) return snapshot;

    // The stored snapshot belongs in the key: when 检测/编辑 writes a new one,
    // the cached answer for the old snapshot must not outlive the edit.
    final key = '${source.id}|$url|$snapshot';
    final cached = _resolvedSpider[key];
    if (cached != null) {
      final ttl = cached.resolved ? _spiderTtl : _spiderFailureTtl;
      if (DateTime.now().difference(cached.at) < ttl) return cached.address;
    }

    // Several sites of one source bind concurrently. Share one in-flight pull
    // so a single page does not issue the same config request N times.
    var inFlight = _resolvingSpider[key];
    if (inFlight == null) {
      inFlight = Future<String?>.sync(
        () => resolver(source),
      ).timeout(_spiderResolveTimeout);
      _resolvingSpider[key] = inFlight;
    }
    String? fresh;
    try {
      fresh = await inFlight;
    } on Object {
      fresh = null;
    } finally {
      // Only the pull that installed the entry may remove it; a joiner
      // resuming after a newer request started must not clear that one.
      if (identical(_resolvingSpider[key], inFlight)) {
        _resolvingSpider.remove(key);
      }
    }

    final raw = fresh?.trim() ?? '';
    // A subscription can advertise a malformed address (for example a manual
    // edit left `;md5;abc`). Treat that like any other failed refresh so the
    // working snapshot stays usable and the bad answer gets the short failure
    // cache instead of pinning the source to an unparseable address.
    final address = raw.isEmpty || JarAddress.tryParse(raw) == null ? '' : raw;
    // An empty answer from the subscription is not proof the jar moved: keep
    // the snapshot rather than failing the source. Cache that fallback briefly
    // so repeated calls do not each wait out the resolver again.
    if (address.isEmpty) {
      _resolvedSpider[key] = (
        address: snapshot,
        at: DateTime.now(),
        resolved: false,
      );
      return snapshot;
    }
    _resolvedSpider[key] = (
      address: address,
      at: DateTime.now(),
      resolved: true,
    );
    return address;
  }

  @override
  Future<TvBoxSource?> sourceFor({
    required SourceInfo source,
    required SiteInfo site,
  }) async {
    final jarSite = isCspApi(site.api);
    final kind = jarSite ? 'jar' : isJsApi(site.api) ? 'js' : 'py';
    if (kind == 'js' && !supportsJs) {
      _lastError = '这个源是 js 站点，但内置的 Node 运行时没有同步进来';
      return null;
    }
    if (jarSite && !supportsJar) {
      // Two causes, deliberately worded apart. An assembly that passes
      // `jarAvailable: false` made a deliberate build choice -- it ships
      // without a jar runtime and the user needs to know where that runtime
      // comes from instead. A null factory means this build has no jar host at
      // all, which is a platform statement, not a packaging one.
      _lastError = jarAvailable == false
          ? '这个源是 jar 站点（${site.api}），本版不含 jar 运行时'
                '（Windows 端由 TVBox 兼容环境插件提供）'
          : '这个源是 jar 站点（${site.api}），当前平台不支持 jar 运行时';
      return null;
    }

    // A `csp_*` api is a spider class inside the config's `spider` jar, not a
    // file. Its "path" is the jar address on the source; the Java host downloads
    // and dex-caches it. Without the address the config was imported from a
    // client that dropped `spider`, so say so instead of forging a local path.
    final String path;
    if (jarSite) {
      final jar = await _freshSpiderAddress(source);
      if (jar.isEmpty) {
        _lastError = '这个源缺少 jar 地址（配置里的 spider 字段），请重新导入配置';
        return null;
      }
      // Resolved here, before `bind`, not inside one platform's host: both
      // the desktop stager and Android's JarBridge receive this same address.
      path = jar;
    } else {
      final local = await _localFileFor(site.api);
      if (local == null) return null;
      path = local;
    }
    final host = await _ensureHost(kind);
    if (host == null) return null;

    final key = '${source.id}|${site.key}';
    final api = site.api.trim();
    final existing = _sources[key];
    if (existing != null && existing.path == path && existing.api == api) {
      if (jarSite) host.bind(key, jar: path, api: site.api.trim());
      _activeHost = host;
      return existing;
    }
    // The jar address or api changed under the same key: the loaded module is
    // the old one, so release it first. Binding before releasing would lose
    // the new api: both jar hosts drop their Dart-side binding in [release].
    if (existing != null) await existing.host.release(key);
    if (jarSite) {
      host.bind(key, jar: path, api: site.api.trim());
    }

    final created = TvBoxSource(
      host: host,
      key: key,
      path: path,
      api: api,
      ext: site.ext,
      siteKey: site.key,
    );
    _sources[key] = created;
    _activeHost = host;
    _lastError = null;
    return created;
  }

  @override
  Future<List<SiteInfo>?> expandSites(SourceInfo source) async {
    // New expansions carry an explicit marker holding the source-level ext
    // captured before expansion, so folding back is deterministic rather than
    // inferred from the children's ext shape. Only pre-marker configs fall
    // back to the heuristic below.
    final markedExt = source.expandedExt;
    if (markedExt != null && _allAggregateChildren(source)) {
      final pristine = SiteInfo(
        key: source.id,
        name: source.name,
        api: source.url,
        ext: markedExt,
      );
      final probe = await _probePlatforms(pristine);
      if (!probe.ok) return null;
      if (probe.platforms.isNotEmpty) return null;
      return [pristine];
    }
    final legacy = _legacyExpandedSource(source);
    if (legacy != null) {
      // 旧版把「只导出 SITES 元数据、没有 call/wrap」的源也展开了，之后每次
      // 请求都报「不支持平台展开」。带上去掉平台选择器的原 ext 重探一次文件：
      // 仍是真正的聚合源就保持现状，否则折叠回单站点，恢复普通 py 源行为。
      // 探测失败（文件读不到、宿主起不来、模块 import 出错）时无法判断，
      // 必须保持原配置：把真聚合源误折叠成单站点比暂时不修复更糟。
      final probe = await _probePlatforms(legacy);
      if (!probe.ok) return null;
      if (probe.platforms.isNotEmpty) return null;
      return [legacy];
    }
    final declared = source.sites.isNotEmpty
        ? source.sites
        : source.type == 'py'
        ? [SiteInfo(key: source.id, name: source.name, api: source.url)]
        : const <SiteInfo>[];
    if (declared.isEmpty) return null;

    var changed = false;
    final out = <SiteInfo>[];
    for (final site in declared) {
      final probe = await _probePlatforms(site);
      if (!probe.ok || probe.platforms.isEmpty) {
        out.add(site);
        continue;
      }
      changed = true;
      for (final platform in probe.platforms) {
        out.add(
          SiteInfo(
            key: _uniqueKey(out, platform.key, site.key),
            name: platform.name,
            api: site.api,
            ext: _platformExt(site.ext, platform),
            enabled: site.enabled,
          ),
        );
      }
    }
    return changed ? out : null;
  }

  /// Result for a site whose file could not be read or whose host failed.
  static const _probeFailed = (ok: false, platforms: <SourceSubSite>[]);

  /// The single pristine site an earlier auto-expansion started from, when
  /// [source]'s sites are all children of that expansion (every site carries
  /// `__aggregatePlatform` and points at the source's own script). Returns null
  /// for anything else, including real expanded aggregate sources -- those stay
  /// untouched when re-probed.
  static bool _allAggregateChildren(SourceInfo source) =>
      source.sites.isNotEmpty &&
      source.sites.every(
        (site) => aggregatePlatformOf(site.ext) != null && site.api == source.url,
      );

  static SiteInfo? _legacyExpandedSource(SourceInfo source) {
    if (source.type != 'py' || source.sites.isEmpty) return null;
    if (!_allAggregateChildren(source)) return null;
    return SiteInfo(
      key: source.id,
      name: source.name,
      api: source.url,
      ext: _stripAggregatePlatform(source.sites),
    );
  }

  /// Drops the platform selector and any per-platform parameters from the
  /// expanded children, keeping only the source-level ext fields every child
  /// was built from (same key and value across all of them). Per-platform
  /// extras added by `SITES` differ between children, so they are dropped
  /// rather than leaking the first platform's settings into the single site.
  static String _stripAggregatePlatform(List<SiteInfo> children) {
    final merged = <Map<String, dynamic>>[];
    for (final child in children) {
      final raw = child.ext.trim();
      if (!raw.startsWith('{')) return '';
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return '';
        merged.add(
          Map<String, dynamic>.from(decoded)..remove('__aggregatePlatform'),
        );
      } on FormatException {
        return '';
      }
    }
    if (merged.isEmpty) return '';
    final base = <String, dynamic>{};
    for (final entry in merged.first.entries) {
      final signature = jsonEncode(entry.value);
      final shared = merged.every(
        (ext) =>
            ext.containsKey(entry.key) &&
            jsonEncode(ext[entry.key]) == signature,
      );
      if (shared) base[entry.key] = entry.value;
    }
    return base.isEmpty ? '' : jsonEncode(base);
  }

  /// The platforms [site]'s file declares. [ok] is false when the file could
  /// not be read or the host failed (in which case 检测 reports the real
  /// failure elsewhere); an ordinary source is `ok` with no platforms.
  ///
  /// Python only. A `.js` site's `SITES` would need the js host to forward calls
  /// per platform the way `py_host.py` does for `spider.call()`, and TVBox's js
  /// ecosystem does not even agree on what `SITES` means — expanding one there
  /// would promise routing we cannot deliver, so it stays a single site.
  ///
  /// A site already carrying `__aggregatePlatform` is one of its own children:
  /// asking again would expand it forever.
  Future<({bool ok, List<SourceSubSite> platforms})> _probePlatforms(
    SiteInfo site,
  ) async {
    if (!isPyApi(site.api)) {
      return (ok: true, platforms: const <SourceSubSite>[]);
    }
    if (aggregatePlatformOf(site.ext) != null) {
      return (ok: true, platforms: const <SourceSubSite>[]);
    }
    if (!_injectableExt(site.ext)) {
      return (ok: true, platforms: const <SourceSubSite>[]);
    }
    final path = await _localFileFor(site.api);
    if (path == null) return _probeFailed;
    final host = await _ensureHost('py');
    if (host == null) return _probeFailed;
    try {
      return (ok: true, platforms: await host.sites(path: path));
    } on Object {
      return _probeFailed;
    }
  }

  /// The `ext` a child platform is called with: the site's own parameters plus
  /// the platform selector, plus whatever `SITES` attached to that platform.
  static String _platformExt(String ext, SourceSubSite platform) {
    final base = <String, dynamic>{};
    final raw = ext.trim();
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) base.addAll(Map<String, dynamic>.from(decoded));
      } on FormatException {
        // Unreachable: [_injectableExt] already rejected it.
      }
    }
    base['__aggregatePlatform'] = platform.key;
    final extra = platform.ext;
    if (extra is Map) base.addAll(Map<String, dynamic>.from(extra));
    return jsonEncode(base);
  }

  /// Site keys are how history rows and detail lookups find their way back, so
  /// two files offering the same platform name must not collide.
  static String _uniqueKey(List<SiteInfo> taken, String key, String file) {
    final used = taken.map((site) => site.key).toSet();
    if (!used.contains(key)) return key;
    var candidate = '$file:$key';
    var suffix = 2;
    while (used.contains(candidate)) {
      candidate = '$file:$key#${suffix++}';
    }
    return candidate;
  }

  /// Whether `ext` can carry the platform selector: empty, or a JSON object.
  /// A non-empty free-form string is some source's own `init` parameter, and
  /// overwriting it to inject ours would break that source.
  static bool _injectableExt(String ext) {
    final raw = ext.trim();
    if (raw.isEmpty) return true;
    if (!raw.startsWith('{')) return false;
    try {
      return jsonDecode(raw) is Map;
    } on FormatException {
      return false;
    }
  }

  /// Drops a site's loaded module, e.g. after its api was edited.
  Future<void> forget(String sourceId, String siteKey) async {
    final key = '$sourceId|$siteKey';
    final source = _sources.remove(key);
    if (source == null) return;
    await source.host.release(key);
  }

  /// Restarts the runtimes. Called by 检测, which is the user saying "I fixed
  /// something, try again" after a failure was remembered.
  Future<void> restart() async {
    await dispose();
    _failedAt.clear();
    _lastError = null;
  }

  Future<SourceHost?> _ensureHost(String kind) async {
    final running = _hosts[kind];
    if (running != null) return running;
    final failedAt = _failedAt[kind];
    if (failedAt != null && DateTime.now().difference(failedAt) < _retryAfter) {
      return null;
    }
    return _starting[kind] ??= _startHost(kind);
  }

  Future<SourceHost?> _startHost(String kind) async {
    final host = hostFactory?.call(kind) ?? _buildHost(kind);
    if (host == null) {
      final runtime = kind == 'js' ? 'Node' : kind == 'jar' ? 'jar' : 'Python';
      _lastError = '没有可用的 $runtime 运行时';
      _failedAt[kind] = DateTime.now();
      _starting.remove(kind);
      return null;
    }
    LocalProxyServer? ownServer;
    try {
      // One listener serves every runtime. It routes /proxy through
      // [_activeHost], which is shared, so a second runtime needs no port of
      // its own -- and starting one used to overwrite [_server], leaving the
      // previous listener bound and unreachable: nothing stopped it until the
      // process exited, and `port` reported 0 while a host was still running.
      final running = _server;
      final LocalProxyServer server;
      if (running != null && running.isRunning) {
        server = running;
      } else {
        ownServer = LocalProxyServer(hostProvider: () => _activeHost ?? host);
        // The listener must be up before the host is told its port; a source
        // that caches `getProxyUrl()` during `init` would otherwise keep a dead
        // one.
        await ownServer.start();
        _server = ownServer;
        server = ownServer;
      }
      _hosts[kind] = host;
      await host.start(dartPort: server.port);
      _failedAt.remove(kind);
      return host;
    } on Object catch (e) {
      _lastError = '$e';
      _failedAt[kind] = DateTime.now();
      _hosts.remove(kind);
      await host.stop();
      // Only a listener this call opened is closed here: a failure of the
      // second runtime must not take the first runtime's proxy down with it.
      final own = ownServer;
      if (own != null) {
        await own.stop();
        if (identical(_server, own)) _server = null;
      }
      _starting.remove(kind);
      return null;
    }
  }

  SourceHost? _buildHost(String kind) {
    // A jar host can only come from the injected factory: Android uses the
    // in-process DexClassLoader host, desktop the compat guest's RPC. Neither
    // is reachable from here, so this build has no local jar fallback.
    if (kind == 'jar') return null;
    if (kind == 'js') {
      final node = nodePath;
      final script = jsHostScript;
      final data = jsDataDir;
      if (node == null || script == null || data == null) return null;
      return JsHost(nodePath: node, hostScript: script, dataDir: data);
    }
    return PyHost(pythonPath: pythonPath, hostScript: hostScript);
  }

  /// Resolves a site's `api` to a file on disk, downloading a remote one once.
  ///
  /// A local address may carry a scheme (`pyfile:` / `jsfile:`) or be a bare
  /// absolute path from an older build; both name a file that is already on
  /// disk. Only the file path is handed to the host -- the scheme is an
  /// addressing convention for the source record, not something the runtime
  /// understands.
  Future<String?> _localFileFor(String api) async {
    final address = api.trim();
    if (address.isEmpty) {
      _lastError = '这个站点没有给出源地址';
      return null;
    }
    final local = _localPathFor(address);
    if (local != null) {
      if (File(local).existsSync()) return local;
      _lastError = '源文件不存在：$local';
      return null;
    }
    final lower = address.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      if (File(address).existsSync()) return address;
      _lastError = '源文件不存在：$address';
      return null;
    }

    final digest = md5.convert(utf8.encode(address)).toString();
    // The extension is kept because both runtimes pick their child by it, and a
    // downloaded `.js` stored as `.py` would be handed to the interpreter.
    final extension = isJsApi(address) ? 'js' : 'py';
    final target = File(p.join(cacheDir.path, '$digest.$extension'));
    if (target.existsSync() && target.lengthSync() > 0) return target.path;
    return _download(address, target);
  }

  /// The file behind a local `api`, or null when the address is remote.
  String? _localPathFor(String api) {
    final schemePath = LocalFileScheme.pathOf(api);
    if (schemePath != null) return schemePath;
    final lower = api.toLowerCase();
    if (lower.startsWith('file:')) {
      try {
        return Uri.parse(api).toFilePath();
      } on Object {
        return null;
      }
    }
    return null;
  }

  Future<String?> _download(String url, File target) async {
    final client = NetworkSettings.createHttpClient(
      connectionTimeout: const Duration(seconds: 12),
    );
    File? partial;
    IOSink? sink;
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        NetworkSettings.userAgent(
          'LaiCuiBa/1.0 (Windows NT 10.0; Win64; x64)',
        ),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        _lastError = '下载源文件失败（HTTP ${response.statusCode}）';
        return null;
      }

      await target.parent.create(recursive: true);
      partial = File('${target.path}.part');
      sink = partial.openWrite();
      var bytes = 0;
      var tooBig = false;
      await for (final chunk in response) {
        bytes += chunk.length;
        if (bytes > maxSourceBytes) {
          tooBig = true;
          break;
        }
        sink.add(chunk);
      }
      await sink.close();
      sink = null;
      if (tooBig) {
        _lastError = '源文件超过 ${maxSourceBytes ~/ (1024 * 1024)} MB，拒绝使用';
        await partial.delete();
        return null;
      }
      if (bytes == 0) {
        _lastError = '源文件是空的';
        await partial.delete();
        return null;
      }
      await partial.rename(target.path);
      partial = null;
      return target.path;
    } on Object catch (e) {
      _lastError = '下载源文件失败：$e';
      return null;
    } finally {
      await sink?.close().catchError((Object _) {});
      if (partial != null && partial.existsSync()) {
        await partial.delete().catchError((Object _) => partial!);
      }
      client.close(force: true);
    }
  }

  @override
  Future<void> dispose() async {
    _sources.clear();
    _resolvedSpider.clear();
    _resolvingSpider.clear();
    final hosts = _hosts.values.toList();
    final server = _server;
    _hosts.clear();
    _starting.clear();
    _server = null;
    _activeHost = null;
    for (final host in hosts) {
      await host.stop();
    }
    await server?.stop();
  }
}
