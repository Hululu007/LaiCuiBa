import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'core/app_info.dart';
import 'core/platform_info.dart' show lcbIsMobilePlatform;
import 'core/store_scope.dart';
import 'core/theme.dart';
import 'services/android_jar_host.dart';
import 'services/android_quickjs_host.dart';
import 'services/chaquopy_py_host.dart';
import 'services/cat_bundle.dart' show CatBundle;
import 'services/cat_message_bridge.dart' show CatMessageBridge, CatPanelMessages;
import 'services/config_fetcher.dart';
import 'services/custom_fonts.dart';
import 'services/data_locale.dart';
import 'services/jar_address.dart';
import 'services/jar_cache_migration.dart';
import 'services/local_script_store.dart'
    show appDataRoot, dataRootPlacementProblem;
import 'services/github_mirrors.dart';
import 'services/image_disk_cache.dart' show migrateLegacyImageCache;
import 'services/mirror_probe.dart';
import 'services/network_settings.dart';
import 'services/node_channel.dart';
import 'services/node_project_android.dart';
import 'services/node_project_http.dart';
import 'services/node_project_manager.dart';
import 'services/player/playback_log_store.dart';
import 'services/script_runtime.dart';
import 'services/runtime_paths.dart';
import 'services/short_drama_startup.dart';
import 'services/spider_session.dart';
import 'services/store.dart';
import 'services/tvbox_controller.dart'
    show tvboxAutostartKey, tvboxController;
import 'services/tmdb.dart';
import 'services/tvbox_engine_layout.dart' show migrateLegacyEngineLayout;
import 'services/ui_locale.dart';
import 'services/system_browser.dart' show openInSystemBrowser;
import 'services/user_agreement.dart' show UserAgreementStore;
import 'services/widgets/widget_center.dart';
import 'services/widgets/widget_models.dart';
import 'services/widgets/widget_runtime.dart';
import 'ui/cat_panel_launcher.dart' show openCatPanel;
import 'ui/shell.dart';
import 'ui/widgets/cat_netdisk_login_dialog.dart' show isCatNetdiskLoginMessage;
import 'ui/widgets/cat_panel_qr_card.dart' show openCatPanelInApp;
import 'ui/widgets/focus_ring.dart';
import 'ui/widgets/update_dialog.dart' show showUpdateDialog;
import 'services/app_update.dart' show AppUpdateChecker;

/// 隐藏状态栏用沉浸式（状态栏与导航栏收起，从边缘划出可临时显示）；
/// 关闭时回到 edge-to-edge，系统栏重新可见且内容仍然铺到屏幕边缘。
/// 抽成纯映射是为了让测试不依赖平台通道。
SystemUiMode statusBarModeFor(bool hide) => hide
    ? SystemUiMode.immersiveSticky
    : SystemUiMode.edgeToEdge;

typedef StatusBarApplier = Future<void> Function(bool hide);

/// Android 上把「隐藏状态栏」写进系统 UI；Windows 自绘无边框窗口没有系统
/// 状态栏，调用也没有意义，直接跳过。
Future<void> applyStatusBarPreference(bool hide) async {
  if (!Platform.isAndroid) return;
  await SystemChrome.setEnabledSystemUIMode(statusBarModeFor(hide));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // window_manager is desktop-only; calling it on Android throws
  // MissingPluginException before the first frame.
  if (!Platform.isAndroid) {
    await windowManager.ensureInitialized();
  }

  // Initialise the libmpv backend shipped by media_kit_libs_video. No external
  // libmpv is passed, so the plugin's own stable build is used.
  MediaKit.ensureInitialized();

  // Load persisted state before the first frame so the pages open populated.
  final store = await AppStore.load();
  // 首页片单缓存从 SharedPreferences 的 `homeFeedCache` 大字段搬进原版的
  // `home_cache/<md5>.json`。冷启动先读目录铺第一帧，旧字段一次性拆成文件。
  // 放在启动入口而不是 AppStore.load()，理由同下面的迁移：load() 被单测
  // 大量调用，不能在那里读写磁盘。
  try {
    await store.homeFeed.restore();
  } on Object catch (error) {
    debugPrint('LcbHome: home cache restore skipped: $error');
  }
  // TVBox 环境插件旧布局是固定 `tvbox-android/engine/`，原版是按版本建
  // `engine-<ts>/` 并用 `active.json` 指过去。启动时先把旧目录收编成版本
  // 目录（只改名，不碰 AVD 用户数据）；之后升级只切指针、不原地覆盖。
  final engineMoved = migrateLegacyEngineLayout();
  if (engineMoved > 0) {
    debugPrint('LcbTvBox: adopted legacy engine folder');
  }
  // 旧版网络海报缓存在数据根 `image_cache/<md5>.img`；对齐原版后数据根只留
  // `libCachedImageData.json` / `tmdbImages.json` 两份索引，实体放到系统临时
  // 目录。旧 .img 没有反推 URL 的信息，启动时直接清掉旧目录。
  if (migrateLegacyImageCache()) {
    debugPrint('LcbImageCache: removed legacy image_cache folder');
  }
  // Sweep the local copies no source points at any more (a deleted source, or
  // the previous copy of a source that was imported again after its file
  // changed). This runs here rather than inside AppStore.load() on purpose:
  // load() is called by the test suite, and deleting files from the real
  // data directory would be the test suite's business, not the app's.
  unawaited(store.pruneUnreferencedLocalCopies());
  NetworkSettings.apply(store.settings);
  TmdbConfig.apply(store.settings);
  // 上次测速得到的最佳镜像只在 24 小时内有效；随后把用户选择交给运行时。
  await MirrorProbe.restore();
  GitHubMirrors.apply(store.settings.githubMirror);
  DataLocale.apply(store.settings);
  // 界面语言表在首帧前加载；切到非简体时才读资源，zh 用户零成本。
  await UiLocale.load(store.settings.uiLanguage);
  await applyStatusBarPreference(store.settings.hideStatusBar);

  // 原版「自定义字体」：把用户导入并选中的字体在首帧前加载进引擎。字体只在本机，
  // 文件丢了就当没选，回退系统字体，不让启动失败。
  var initialFontFamily = '';
  final wanted = store.settings.customFontFamily;
  if (wanted.trim().isNotEmpty) {
    for (final font in store.customFonts) {
      if (font.family != wanted) continue;
      try {
        await CustomFonts().load(font);
        initialFontFamily = font.family;
      } on Object {
        // 文件丢失 / 损坏：静默回退，字体索引里那条留给设置页删。
      }
      break;
    }
  }

  // Wire the catvod runtime when node.exe + cat_host.js are present, so search
  // and detail reach the real source. Absent binaries leave nothing to answer
  // spider requests, and the pages report that instead of showing samples.
  final sep = Platform.pathSeparator;
  // Android has neither APPDATA nor a meaningful resolvedExecutable. Use the
  // app's own files dir for caches there; desktop keeps its known layout.
  final dataRoot = appDataRoot();
  // 数据根落在应用私有目录之外时先报出来：debug 下直接断言，release 只留日志
  // ——这里报错也不能让壳应用起不来，退一步仍按算出的路径继续。
  final placementProblem = dataRootPlacementProblem(
    isAndroid: Platform.isAndroid,
    dataRoot: dataRoot,
    currentDirectory: Directory.current.path,
    systemTemp: Directory.systemTemp.path,
  );
  if (placementProblem != null) {
    debugPrint('LcbDataRoot: $placementProblem');
  }
  assert(placementProblem == null, placementProblem);
  final executableDir = Platform.isAndroid
      ? dataRoot
      : File(Platform.resolvedExecutable).parent.path;

  final runtime = RuntimePaths.resolve(executableDir: executableDir);
  if (Platform.isAndroid) {
    // The Node host runs inside the app via JNI on Android; SpiderSession only
    // needs the CatControl seam. Whether libnode.so is installed is checked on
    // first use (state()), so an uninstalled runtime shows an honest message.
    final bridge = CatMessageBridge(session: store.catPanelSession);
    store.spider = SpiderSession(
      nodePath: '',
      hostScript: '',
      bundleRoot: Directory('$dataRoot${sep}cat'),
      hostFactory: () => AndroidCatHost(bridge: bridge),
      messageBridge: bridge,
    );
    debugPrint('LcbSpider: android in-process host');
  } else if (runtime != null && runtime.available) {
    store.spider = SpiderSession(
      nodePath: runtime.node,
      hostScript: runtime.hostScript,
      bundleRoot: Directory('$dataRoot${sep}cat'),
      messageBridge: CatMessageBridge(session: store.catPanelSession),
    );
    debugPrint('LcbSpider: runtime ready (${runtime.node})');
  } else {
    debugPrint('LcbSpider: runtime absent, spider features unavailable');
  }

  // Bundle caches used to be named with an 8-hex hash of their address. Adopt
  // the folders the source list still names before any page opens, so an
  // upgrade keeps using the bundle already on disk instead of downloading it
  // again, and the old copies and empty leftovers are cleared. Same reasoning
  // as the prune above: this runs from the app entry point, not from
  // AppStore.load(), because load() is called by the test suite.
  final catRoot = Directory('$dataRoot${sep}cat');
  final catAddresses = <String>[
    for (final source in store.sources)
      if (store.spiderAddressOf(source) case final address?) address,
  ];
  unawaited(
    Future(() {
      final moved = CatBundle.migrateLegacyDirs(catRoot, catAddresses);
      if (moved > 0) {
        debugPrint('LcbCat: adopted $moved legacy bundle folders');
      }
    }),
  );

  // Cached jars used to live under `tvbox/jars/` with an address-derived name.
  // Adopt them into the original's `jars/` layout (content-addressed when the
  // config pins a digest) by renaming only, so nothing is downloaded again.
  // Same reasoning as above: this belongs to the app entry point, not to
  // AppStore.load().
  unawaited(
    Future(() {
      final moved = migrateLegacyJarCaches();
      if (moved > 0) {
        debugPrint('LcbJar: adopted $moved cached jars');
      }
    }),
  );

  // Playback logs used to sit in `playback-logs/` with an `lcb-` prefix.
  // Move them into the original's `player_logs/mpv/` and rename to its
  // timestamp_title pattern; the files themselves are not rewritten.
  unawaited(
    Future(() {
      final moved = PlaybackLogStore.migrateLegacyLogs();
      if (moved > 0) {
        debugPrint('LcbLog: moved $moved playback logs');
      }
    }),
  );

  // Built-in widgets used to be saved under content-addressed names; the
  // original keeps them as `builtin.<name>.js`. Rename the registered ones so
  // the widgets folder reads the same way. Same launch-only reasoning as the
  // migrations above: AppStore.load() is exercised by the test suite.
  unawaited(
    Future(() async {
      try {
        final moved = await WidgetCenter.migrateBuiltinScripts(store);
        if (moved > 0) {
          debugPrint('LcbWidget: adopted $moved builtin scripts');
        }
      } on Object catch (error) {
        debugPrint('LcbWidget: builtin script migration skipped: $error');
      }
    }),
  );

  // The TVBox script runtimes: CPython serves `.py` sites, Node (desktop) or
  // the bundled GPLv3 QuickJS runtime (Android) serves `.js` sites. Either can
  // be missing without disabling the other. Sources pulled from a config are
  // fetched once and kept under `pysrc/`.
  //
  // A `csp_*` jar site always needs a host from the injected factory: Android
  // uses the in-process catvod DexClassLoader host, desktop the TVBox compat
  // guest's RPC. This build has no jar fallback of its own, so both platforms
  // must answer `jar` here -- `supportsJar` reads that factory.
  final pyPaths = PyRuntimePaths.resolve(executableDir: executableDir);
  final jsAvailable = runtime != null && runtime.jsAvailable;
  // On Android both Python and js run in-process: Chaquopy for `.py`, the
  // QuickJS/catvod runtime bundled in the APK for single-file `.js` sites.
  // Neither needs node.exe, so js is always available on Android.
  final pyReady = Platform.isAndroid || pyPaths.available;
  final jsReady = Platform.isAndroid || jsAvailable;
  if (pyReady || jsReady) {
    store.scripts = ScriptRuntime(
      pythonPath: pyPaths.python,
      hostScript: pyPaths.hostScript,
      cacheDir: Directory('$dataRoot${sep}pysrc'),
      nodePath: jsAvailable && !Platform.isAndroid ? runtime.node : null,
      jsHostScript: jsAvailable && !Platform.isAndroid
          ? runtime.jsSiteHost
          : null,
      jsDataDir:
          jsAvailable && !Platform.isAndroid ? '$dataRoot${sep}jssrc' : null,
      // Android answers all three kinds in-process, so `jarAvailable` is left
      // null and `supportsJar` infers "yes" from this factory. The MIT build
      // has to pass `jarAvailable: false` here instead, because its factory
      // only answers `py`.
      androidJsHost: Platform.isAndroid,
      hostFactory: Platform.isAndroid
          ? (kind) => kind == 'jar'
              ? AndroidJarHost()
              : kind == 'js'
              ? AndroidQuickJsHost()
              : ChaquopyPyHost()
          : (kind) => kind == 'jar' ? tvboxController.host.jarHost() : null,
      // Resolve the current `spider` from the subscription at use time: the
      // stored snapshot is taken at import/check and goes stale when the
      // author moves the jar. Both platforms share this one resolver. The
      // refresh is best-effort and time-boxed: an unreachable subscription must
      // not hold a source open for the full config timeout.
      spiderResolver: (source) async {
        final url = source.url.trim();
        final lower = url.toLowerCase();
        if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
          return null;
        }
        try {
          final fetched = await fetchConfig(
            url,
            timeout: const Duration(seconds: 4),
          ).timeout(const Duration(seconds: 8));
          var spider = fetched.spider.trim();
          if (spider.isEmpty) return null;
          // Relative jar addresses resolve against the subscription, matching
          // how import freezes them for a config file. Malformed declarations
          // are treated as a failed refresh so the snapshot stays usable.
          final parsed = JarAddress.tryParse(spider);
          if (parsed == null) return null;
          if (parsed.isRelative) {
            spider = parsed.resolveAgainstUrl(url).toAddress();
          }
          return spider;
        } on Object {
          return null;
        }
      },
    );
    debugPrint(
      'LcbScript: python=$pyReady js=$jsReady',
    );
  } else {
    debugPrint('LcbScript: runtime absent, TVBox sources unavailable');
  }

  // CapyPlayer / Forward 组件宿主，跟 js 站点共用 node.exe 但要自己的桥。
  if (runtime != null && runtime.widgetAvailable) {
    store.widgets = WidgetRuntime(
      nodePath: runtime.node,
      hostScript: runtime.widgetHost,
      tmdbApiKey: store.settings.tmdbApiKey,
      tmdbBaseUrl: TmdbConfig.apiBase,
      // 组件自己的键值存储，与原版同名的数据根文件。
      storagePath: '$dataRoot${sep}widget_storage.json',
    );
    await store.widgets!.applyProxy(
      WidgetProxy.fromJson(store.settings.widgetProxy),
    );
  }

  // 本机 Node.js 项目（IPTV 面板、导出 M3U 的本地服务）：桌面用自带
  // node.exe 直接托管登记过的项目，不跑 npm 安装，入口与依赖由项目自带；
  // Android 由原生 runner（libnode_runner.so）以独立进程运行，复用设置页
  // 安装的 nodejs-mobile 运行环境。
  if (Platform.isAndroid) {
    store.attachNodeProjects(
      NodeProjectManager(
        dataRoot: dataRoot,
        backend: AndroidNodeProjectBackend(),
        verifyPort: nodeProjectPathReachable,
      ),
    );
  } else {
    store.attachNodeProjects(
      NodeProjectManager(
        dataRoot: dataRoot,
        nodePath: runtime?.node ?? '',
        verifyPort: nodeProjectPathReachable,
      ),
    );
  }
  unawaited(store.nodeProjects!.load());

  const options = WindowOptions(
    size: Size(1360, 860),
    minimumSize: Size(1040, 640),
    center: true,
    title: LcbAppInfo.name,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
  );

  if (!Platform.isAndroid) {
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  // 首次使用（或协议更新）必须先完整阅读用户协议，再进入主界面。读取放在
  // 启动入口而不是 AppStore.load()：load() 被测试大量调用，不能混进偏好门禁。
  final agreementAccepted = await const UserAgreementStore().isAccepted();
  runApp(
    LcbApp(
      store: store,
      initialFontFamily: initialFontFamily,
      initialAgreementAccepted: agreementAccepted,
    ),
  );
}

class LcbApp extends StatefulWidget {
  const LcbApp({
    super.key,
    required this.store,
    this.statusBarApplier,
    this.initialFontFamily = '',
    this.platformBrightness,
    this.initialAgreementAccepted = true,
    this.agreementStore = const UserAgreementStore(),
    this.agreementExit,
  });

  final AppStore store;

  /// Injection point for tests: production applies the Android platform mode,
  /// widget tests observe the requested `hide` value instead of the channel.
  final StatusBarApplier? statusBarApplier;

  /// 启动时已由 FontLoader 加载好的字体族名；空则用系统字体。设置页切换字体
  /// 后由 [_onStoreChanged] 即时加载并更新。
  final String initialFontFamily;

  /// 测试注入的平台亮度；生产留空走系统值，用于「跟随系统」外观模式。
  final Brightness? platformBrightness;

  /// 已完整阅读并同意当前版本用户协议；false 时首页内容区显示协议视图。
  /// 默认 true 让仅测业务页面的 widget test 不必处理启动协议。
  final bool initialAgreementAccepted;

  /// 协议接受状态的读写；测试可替换为假实现，不碰 SharedPreferences。
  final UserAgreementStore agreementStore;

  /// 「不同意并退出」的退出动作；测试可注入记录器，生产走平台退出。
  final Future<void> Function()? agreementExit;

  @override
  State<LcbApp> createState() => _LcbAppState();
}

class _LcbAppState extends State<LcbApp> with WidgetsBindingObserver {
  late double _fontScale;
  late String _fontFamily;
  late bool _hideStatusBar;
  late int _accent;
  late String _themeMode;
  late String _tvMode;
  late Brightness _platformBrightness;
  late bool _agreementAccepted;
  bool _postAgreementTasksStarted = false;
  bool _declining = false;
  Timer? _updateTimer;
  Timer? _tvboxAutostartTimer;
  Timer? _startupHistorySyncTimer;
  Timer? _historySyncTimer;
  StreamSubscription<String>? _catPanelMessageSub;

  // This State owns MaterialApp, so its own context sits ABOVE the Navigator.
  // A dialog must be shown with a context from inside the Navigator subtree.
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _fontScale = widget.store.settings.fontScale;
    _fontFamily = widget.initialFontFamily;
    _hideStatusBar = widget.store.settings.hideStatusBar;
    // 强调色与外观模式是全局色板，启动时先落到 LcbColors，构造首帧 ThemeData 前就绪。
    _accent = widget.store.settings.customAccent;
    _themeMode = widget.store.settings.themeMode;
    _tvMode = widget.store.settings.tvMode;
    _platformBrightness =
        widget.platformBrightness ?? WidgetsBinding.instance.platformDispatcher.platformBrightness;
    LcbColors.applyTheme(
      themeMode: _themeMode,
      platformBrightness: _platformBrightness,
      accent: _accent,
    );
    applyTvMode(_tvMode);
    widget.store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    // 猫源配置面板/播放过程通过 messageToDart 发来的提示（例如网盘登录失效，
    // 请前往【配置】站源重新扫码）要在 App 里看得到，而不是被静默丢掉。
    _catPanelMessageSub = CatPanelMessages.instance.stream.listen(
      _onCatPanelMessage,
    );
    final session = widget.store.catPanelSession;
    session.onOpenPanelRequest = _onOpenCatPanelRequest;
    session.onPanelChanged = _onCatPanelChanged;
    session.onBackupRestored = _onCatBackupRestored;
    _agreementAccepted = widget.initialAgreementAccepted;
    if (_agreementAccepted) _startPostAgreementTasks();
  }

  /// 协议尚未阅读完时不跑启动后的同步、更新弹窗与 TVBox 自启，避免弹窗
  /// 盖在协议视图上或抢先触发后续流程。
  void _startPostAgreementTasks() {
    if (_postAgreementTasksStarted) return;
    _postAgreementTasksStarted = true;
    // 1.1.9「每次启动后台检查，发现更新后显示红点」。一次性静默检查，不是
    // 常驻后台服务；有追更记录时会请求源接口，放在协议通过之后避免未同意
    // 就先触网。
    unawaited(checkShortDramaOnStartup(widget.store));
    // 打开应用时同步一次观看历史与收藏/追更；延迟一秒避开首帧和首页片单加载。
    _startupHistorySyncTimer = Timer(
      const Duration(seconds: 1),
      _kickCollectionSyncs,
    );
    _startHistorySyncTimer();
    // 原版启动时检查更新并弹窗。延迟到首帧后，避免拖慢启动；widget test
    // 通常在几十毫秒内结束，dispose 会取消这个 timer，不会打网络。
    _updateTimer = Timer(const Duration(seconds: 2), _startupUpdateCheck);
    // TVBox 兼容环境按「自动启动」偏好静默拉起。比更新检查再晚一点，
    // 让首帧与设置页先就绪；仅桌面端（Android 原生支持 TVBox，不走环境）。
    if (!Platform.isAndroid) {
      _tvboxAutostartTimer = Timer(
        const Duration(seconds: 4),
        _startupTvBoxAutostart,
      );
    }
  }

  Future<void> _acceptAgreement() async {
    await widget.agreementStore.accept();
    if (!mounted) return;
    setState(() => _agreementAccepted = true);
    _startPostAgreementTasks();
  }

  Future<void> _declineAgreement() async {
    // 退出只应发起一次；重复点击不应反复关窗或弹系统返回。
    if (_declining) return;
    _declining = true;
    if (widget.agreementExit != null) {
      await widget.agreementExit!();
      return;
    }
    try {
      if (Platform.isAndroid) {
        await SystemNavigator.pop();
      } else {
        await windowManager.close();
      }
    } on Object {
      exit(0);
    }
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    _tvboxAutostartTimer?.cancel();
    _startupHistorySyncTimer?.cancel();
    _historySyncTimer?.cancel();
    _catPanelMessageSub?.cancel();
    final session = widget.store.catPanelSession;
    if (session.onOpenPanelRequest == _onOpenCatPanelRequest) {
      session.onOpenPanelRequest = null;
    }
    if (session.onPanelChanged == _onCatPanelChanged) {
      session.onPanelChanged = null;
    }
    if (session.onBackupRestored == _onCatBackupRestored) {
      session.onBackupRestored = null;
    }
    widget.store.removeListener(_onStoreChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onCatPanelMessage(String message) {
    final context = _navigatorKey.currentContext;
    if (context == null) return;
    // 网盘登录失效必须给可操作的引导（打开配置网页 / 已登录重试播放），
    // 而不是一闪而过的 SnackBar 或手机端裸报 401。
    if (isCatNetdiskLoginMessage(message)) {
      unawaited(widget.store.catPanelSession.promptNetdiskLogin(message));
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 关闭窗口/退出应用前先停掉本机 Node.js 项目：子进程不会自动跟着父进程
  /// 退出，留着会占住端口和项目目录。
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await widget.store.nodeProjects?.shutdown();
    return AppExitResponse.exit;
  }

  /// 源仓库「导入/更新」成功或应用内配置网页关闭后立即同步站点，
  /// 不必等下一次前后台切换，也不必让用户滑到底部点「保存」。
  void _onCatPanelChanged() => unawaited(_syncCatPanel());

  Future<void> _syncCatPanel() async {
    final session = widget.store.catPanelSession;
    await session.syncIfNeeded(widget.store);
    final reason = session.lastError;
    final context = _navigatorKey.currentContext;
    if (reason != null && context != null && context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  /// 面板里恢复备份后，原版提示「请重启服务以完整生效」。App 自己管理猫源
  /// 运行时，因此直接卸载重载当前猫源并重同步站点，再把结果告诉用户。
  Future<void> _onCatBackupRestored() async {
    final session = widget.store.catPanelSession;
    final ok = await session.reloadAfterRestore(widget.store);
    if (!mounted) return;
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    final reason = session.lastError;
    final message = ok
        ? (reason ?? '备份已恢复，猫源已重新加载并同步站点')
        : (reason ?? '备份已恢复，但猫源重新加载失败');
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  /// 猫源经 messageToDart(openInternalWebview) 请求打开配置页：统一走
  /// [openCatPanel]（代理 + 同步标记），手机端用应用内 WebView。
  void _onOpenCatPanelRequest(Uri uri) {
    final context = _navigatorKey.currentContext;
    final isPanel = (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.path.startsWith('/website');
    if (context == null || !isPanel) {
      unawaited(openInSystemBrowser(uri));
      return;
    }
    unawaited(
      openCatPanel(
        context,
        store: widget.store,
        preferInApp: lcbIsMobilePlatform,
        inAppOpener: (ctx, uri) => openCatPanelInApp(
          ctx,
          uri,
          session: widget.store.catPanelSession,
        ),
      ),
    );
  }

  void _kickCollectionSyncs() {
    widget.store.historySync.kick();
    widget.store.collectionSync.kick();
  }

  /// 前台开着应用时每 3 分钟同步一次观看历史与收藏/追更；
  /// 未配置或未开启时 kick 直接跳过。
  void _startHistorySyncTimer() {
    _historySyncTimer?.cancel();
    _historySyncTimer = Timer.periodic(
      const Duration(minutes: 3),
      (_) => _kickCollectionSyncs(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _startHistorySyncTimer();
        _kickCollectionSyncs();
        // 从猫源配置网页切回来后，把面板里新启用/导入的站点同步到 App。
        unawaited(_syncCatPanel());
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _historySyncTimer?.cancel();
        _kickCollectionSyncs();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// 「跟随系统」模式必须响应系统深浅色变化，否则切换系统主题后界面不更新。
  @override
  void didChangePlatformBrightness() {
    if (widget.platformBrightness != null || !mounted) return;
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (brightness == _platformBrightness) return;
    setState(() => _platformBrightness = brightness);
  }

  Future<void> _startupUpdateCheck() async {
    if (!mounted) return;
    final settings = widget.store.settings;
    if (!settings.autoCheckUpdate) return;
    final result = await AppUpdateChecker().check();
    if (!mounted || !result.hasUpdate) return;
    if (settings.skippedUpdateVersion == result.release!.version) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    await showUpdateDialog(
      navigator.context,
      result,
      skippedVersion: settings.skippedUpdateVersion,
      onSkip: (version) async {
        await widget.store.updateSettings(
          widget.store.settings.copyWith(skippedUpdateVersion: version),
        );
      },
    );
  }

  /// 静默自动启动 TVBox 兼容环境。偏好默认开启；未安装插件、已在运行
  /// 或启动失败都由控制器吞掉，绝不弹窗打断用户。
  Future<void> _startupTvBoxAutostart() async {
    if (!mounted) return;
    final enabled =
        widget.store.settings.extra[tvboxAutostartKey] as bool? ?? true;
    await tvboxController.autostartIfEnabled(enabled: enabled);
  }

  /// Only a font-scale change needs a new ThemeData; rebuilding for every
  /// store notification (playback clock, favourites...) would rebuild the
  /// whole app for nothing.
  void _onStoreChanged() {
    // UA / 代理 / 资料语言没有 UI 反馈，但下一次请求就该用新值，不能等重启。
    NetworkSettings.apply(widget.store.settings);
    GitHubMirrors.apply(widget.store.settings.githubMirror);
    DataLocale.apply(widget.store.settings);
    TmdbConfig.apply(widget.store.settings);
    // 组件宿主的 TMDB Key / 接口地址来自进程环境变量：设置一改就重启宿主
    // 带上新值，不必等下次启动。
    final widgets = widget.store.widgets;
    if (widgets is WidgetRuntime) {
      unawaited(
        widgets.updateTmdb(
          apiKey: widget.store.settings.tmdbApiKey,
          baseUrl: TmdbConfig.apiBase,
        ),
      );
    }
    final wantedLocale = widget.store.settings.uiLanguage;
    if (wantedLocale != UiLocale.currentCode) {
      unawaited(UiLocale.load(wantedLocale));
    }
    final hideStatusBar = widget.store.settings.hideStatusBar;
    if (hideStatusBar != _hideStatusBar) {
      _hideStatusBar = hideStatusBar;
      unawaited(
        (widget.statusBarApplier ?? applyStatusBarPreference)(hideStatusBar),
      );
    }
    final scale = widget.store.settings.fontScale;
    final wantedFont = widget.store.settings.customFontFamily;
    final accent = widget.store.settings.customAccent;
    final themeMode = widget.store.settings.themeMode;
    final tvMode = widget.store.settings.tvMode;
    // 强调色/外观模式与字体一样需要新 ThemeData：色板是运行时 getter，
    // ColorScheme 只在 buildBclTheme 里生成一次，切换时必须重建整棵 MaterialApp。
    final accentChanged = accent != _accent;
    final themeModeChanged = themeMode != _themeMode;
    final tvModeChanged = tvMode != _tvMode;
    if (accentChanged || themeModeChanged) {
      _accent = accent;
      _themeMode = themeMode;
    }
    // 电视模式改的是全局焦点框策略，apply 后随本次（或下次）重建生效。
    if (tvModeChanged) {
      _tvMode = tvMode;
      applyTvMode(tvMode);
    }
    if (scale == _fontScale &&
        wantedFont == _fontFamily &&
        !accentChanged &&
        !themeModeChanged &&
        !tvModeChanged) {
      return;
    }
    // 选中的字体已在设置页加载过，这里只切换 theme 指向它；清空则回系统字体。
    if (mounted) {
      setState(() {
        _fontScale = scale;
        _fontFamily = wantedFont;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return StoreScope(
      store: widget.store,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        title: LcbAppInfo.name,
        debugShowCheckedModeBanner: false,
        theme: buildBclTheme(
          fontScale: _fontScale,
          fontFamily: _fontFamily,
          accent: _accent,
          themeMode: _themeMode,
          platformBrightness: _platformBrightness,
        ),
        // Windows 的 AXTree 桥在热重启/视频输出尺寸变化时会对已移除的语义节点
        // 反复报错。这个客户端没有读屏语义需求，整个 Navigator（含对话框）都
        // 不进语义树；播放页自己也包了一层，双保险。
        builder: (context, child) =>
            ExcludeSemantics(child: child ?? const SizedBox.shrink()),
        // 协议按 1.1.9 挂在首页内容区，侧栏保持可见可切；切走不写已接受标记，
        // 未确认时下次启动回到首页仍会重新展示。
        home: Shell(
          agreementAccepted: _agreementAccepted,
          onAgreementAccept: _acceptAgreement,
          agreementExit: _declineAgreement,
        ),
      ),
    );
  }
}
