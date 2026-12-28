import 'dart:async' show Timer, unawaited;
import 'dart:io' show Directory, HttpClient, Platform, Process;

import 'package:file_selector/file_selector.dart'
    show XTypeGroup, getSaveLocation, openFile;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, DeviceOrientation, SystemChrome;
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_info.dart' show LcbAppInfo;
import '../../core/nav.dart'
    show
        lcbThirdPartyEnvSub,
        lcbMineTabFavorites,
        lcbMineTabFollow,
        lcbMineTabHistory,
        lcbMineTabLabel,
        lcbNavEntryMedia,
        lcbNavEntryMine,
        lcbNavEntrySettings,
        lcbNavEntrySource;
import '../../core/platform_info.dart';
import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart'
    show AppSettings, MediaItem, PlayerButtonLayout, SourceInfo;
import '../../services/ai/subtitle_translate.dart' show AiTranslationConfig;
import '../../services/app_icons.dart' show loadAppIconPackName, loadAppIcons;
import '../../services/app_update.dart' show AppUpdateChecker;
import '../../services/badge_images.dart';
import '../../services/badge_rule.dart';
import '../../services/background_images.dart';
import '../../services/collection_sync.dart' show CollectionSyncStatus;
import '../../services/credential_backup.dart'
    show CredentialBackup, CredentialDecryptException;
import '../../services/custom_fonts.dart';
import '../../services/danmaku/danmaku_api.dart';
import '../../services/data_locale.dart';
import '../../services/github_mirrors.dart';
import '../../services/history_sync.dart' show HistorySyncStatus;
import '../../services/ui_locale.dart';
import '../../services/icon_packs.dart';
import '../../services/image_cache_stats.dart';
import '../../services/local_script_store.dart' show appDataRoot;
import '../../services/node_channel.dart';
import '../../services/node_release.dart';
import '../../services/player/playback_log_store.dart';
import '../../services/short_drama_preload.dart';
import '../../services/store.dart';
import '../../services/system_browser.dart' show openInSystemBrowser;
import '../../services/tmdb_cache.dart';
import '../../services/track_choice.dart';
import '../../services/tv_lan_control_session.dart'
    show TvLanControlSession, TvLanDevice;
import '../../services/tv_lan_host.dart' show TvLanHost;
import '../../services/tv_lan_input_session.dart'
    show TvLanInputDevice, TvLanInputSession;
import '../../services/tv_lan_input_settings.dart' show TvLanInputSettings;
import '../../services/tv_lan_pairing.dart'
    show
        TvLanAction,
        TvLanActionType,
        TvLanClient,
        TvLanException,
        TvLanMode,
        TvLanPairingServer,
        lanIpv4Addresses,
        pairExpiredMessage;
import '../../services/tv_mirror.dart' show TvLanBridge;
import '../../services/tvbox_controller.dart' show tvboxController;
import '../../services/webdav_sync.dart'
    show WebDavBackup, WebDavSyncClient, WebDavSyncConfig, WebDavSyncException;
import '../../services/widgets/widget_center.dart';
import '../widgets/ai_model_settings.dart' show AiModelSettingsContent;
import '../widgets/push_recognition.dart' show PushRecognitionPage;
import '../widgets/third_party_env.dart'
    show TvBoxEnvRows, thirdPartyEnvRows, tvboxPluginStatusLabel;
import '../../services/widgets/widget_models.dart' show CustomPage;
import '../page_header.dart';
import '../cat_panel_launcher.dart' show openCatPanel;
import '../widgets/cat_source_picker.dart' show showCatSourcePicker;
import '../widgets/tv_pairing_dialog.dart'
    show showTvReceiveDialog, showTvSendFlow;
import '../widgets/badge_pack_import_dialog.dart'
    show showBadgePackImportDialog;
import '../widgets/choice_dialog.dart' show showLcbChoiceDialog;
import '../widgets/danmaku_source_dialogs.dart'
    show
        DanmakuPluginAction,
        showDandanSourceDialog,
        showDanmakuPluginDialog,
        showLogVarSourceDialog;
import '../widgets/input_dialog.dart' show showLcbInputDialog;
import '../widgets/qr_scanner_page.dart'
    show LcbQrScanConfig, showLcbQrScanner;
import '../widgets/input_number_dialog.dart' show showLcbNumberInputDialog;
import '../widgets/key_capture_dialog.dart' show showLcbKeyCaptureDialog;
import '../widgets/mirror_settings_dialog.dart' show showGitHubMirrorDialog;
import '../widgets/media_badges.dart'
    show BadgePng, MediaBadgeLocation, MediaBadgeRow;
import '../widgets/notice_dialog.dart' show showLcbNoticeDialog;
import '../widgets/slider_dialog.dart' show showLcbSliderDialog;
import '../widgets/text_area_dialog.dart' show showLcbTextAreaDialog;
import '../widgets/user_agreement_content.dart' show UserAgreementContent;
import '../widgets/confirm_dialog.dart' show showLcbConfirmDialog;
import '../../services/player/shortcut_binding.dart' show ShortcutBinding;
import 'settings_search_view.dart' show SettingsSearchView, SettingsSearchEntry;
import '../custom/page_editor.dart'
    show PageEditorContent, PageEditorController;
import '../custom/widgets_settings_page.dart';
import '../../services/backup.dart' show BackupItem, LcbBackup;
import '../widgets/lcb_dialog_shell.dart'
    show LcbDialogButton, LcbDialogField, LcbDialogShell;
import '../widgets/account_settings.dart'
    show
        AccountSettingsContent,
        AccountSubtitleSitesContent,
        ProxySettingsContent,
        ShortDramaSettingsContent,
        TmdbSettingsContent;
import '../widgets/kernel_dialog.dart';
import '../widgets/playback_logs_dialog.dart' show showPlaybackLogsDialog;
import '../widgets/subtitle_sites_settings.dart';
import '../widgets/update_dialog.dart' show showUpdateDialog;
import '../widgets/subtitle_style.dart';
import 'package:lai_cui_ba/ui/widgets/remote_dialog_scope.dart';

import '../widgets/l10n_text.dart';
import '../widgets/shell_bottom_nav.dart';
import '../widgets/remote_focusable.dart';

/// 打开加群链接的方式。测试注入假实现，避免真的拉起浏览器。
typedef ContactLauncher = Future<bool> Function(Uri uri);

@visibleForTesting
ContactLauncher? contactLauncherOverride;

/// 1.1.9「设置 → 关于 → 联系我们」的点击行为：先把邀请链接交给系统，
/// 打不开时如实兜底——复制群号，由调用方提示。返回是否已成功打开。
Future<bool> openContactGroup() async {
  final uri = Uri.tryParse(LcbAppInfo.qqInviteUrl);
  if (uri == null) return false;
  final opened = await (contactLauncherOverride ?? openInSystemBrowser)(uri);
  if (opened) return true;
  await Clipboard.setData(const ClipboardData(text: LcbAppInfo.qqGroupNumber));
  return false;
}

/// 长按行为：只复制群号，提示文案由调用方给出。
Future<void> copyContactGroupNumber() =>
    Clipboard.setData(const ClipboardData(text: LcbAppInfo.qqGroupNumber));

/// Settings root + the sub-pages reachable from it.
///
/// Structure, wording and metrics come from the original 1.0.6 build. The root
/// lists the top-level groups; tapping a row pushes a sub-page (外观, 首页与导航,
/// 搜索与输入, 播放, 媒体徽章 …). Rows are 70px tall with a 36px tinted icon
/// disc, a 17px title and a 13.5px subtitle. Sub-page rows are structural
/// placeholders — the wording mirrors the original's i18n keys but the toggles
/// and pickers are not wired yet.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.initialSub});

  /// Sub-page to open on mount. Used by the home page's Node.js install guide
  /// so it lands on the row that actually installs the runtime, not on the
  /// root list.
  final String? initialSub;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

/// 1.1.9「组件」页固定列出的四个内置仓库，顺序与截图一致。
/// 版本号与数据源数取自随应用分发的 `assets/widgets/*.js` 的 WidgetMetadata。
const _builtinWidgetCatalogue =
    <({String id, String title, String version, int sources})>[
      (id: 'builtin.douban', title: '豆瓣', version: '1.0.0', sources: 16),
      (id: 'builtin.tmdb', title: 'TMDB', version: '1.0.0', sources: 8),
      (
        id: 'builtin.bangumi',
        title: 'Bangumi 番组计划',
        version: '1.0.0',
        sources: 5,
      ),
      (id: 'builtin.mikan', title: '蜜柑计划', version: '1.0.0', sources: 4),
    ];

class _SettingsPageState extends State<SettingsPage> {
  static const _title = '设置';

  /// Null on the root list; otherwise the id of the active sub-page.
  String? _sub;

  /// 上一级 sub 页，最外层压着 null（根列表）。
  ///
  /// 原版的设置是逐级 push 的：播放 → 字幕 的返回该回到「播放」，而不是一步
  /// 跳回根列表。只有一个 `_sub` 时做不到这一点。
  final List<String?> _parents = [];

  /// 与 [_parents] 等长：进入子页时记下当前聚焦行的 debugLabel，返回时把焦点
  /// 送回打开这一页的那一行（TV 遥控器返回后不用重新从第一行找）。
  final List<String?> _focusReturnLabels = [];

  final ShortDramaPreloader _preloadCache = ShortDramaPreloader();
  final ImageCacheStats _imageCache = ImageCacheStats();
  final TmdbCache _tmdbCache = TmdbCache();

  LcbPageHeader? _headerController;
  bool _initialSubApplied = false;

  /// 「组件」页的局部状态：搜索框默认收起，点页头放大镜才展开。
  bool _widgetSearching = false;
  final TextEditingController _widgetQuery = TextEditingController();
  final FocusNode _widgetSearchFocus = FocusNode();

  /// 1.1.9 页面编辑器是设置里的子页，右上 ✓ 保存。
  final PageEditorController _pageEditorController = PageEditorController();
  CustomPage? _editingPage;

  /// 源图标包页的页头「+」要调用子页自己的导入流程，用 key 取状态。
  final GlobalKey<_IconPacksSectionState> _iconPacksKey =
      GlobalKey<_IconPacksSectionState>();

  @override
  void initState() {
    super.initState();
    // The shell hands the home-page Node.js guide straight to this sub-page.
    // Starting here (instead of opening it after the first build) keeps the
    // install row and the header title in the same frame.
    _sub = widget.initialSub;
    // Prime the shared install status on Android so the plugin-list row shows
    // the real state as soon as Settings opens, even if the Node sub-page was
    // never visited this session (e.g. a runtime installed in an earlier one).
    if (detectLcbPlatform() == LcbPlatform.android) {
      _primeNodeStatus();
    } else {
      // 桌面端：TVBox 环境插件的探测原本只在详情页发生，导致设置首页和
      // 中间入口页首帧先显示「未安装」，进入详情页后才刷新成「已安装」。
      // 这里在设置页初始化时同步探测一次，两页首帧就是真实状态。
      tvboxController.refresh();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final header = LcbPageHeaderScope.of(context);
    if (_headerController == header) return;
    _headerController = header;
    // The magnifier's onTap reads onTitleAction at tap time; binding without a
    // notify keeps this safe from the build phase.
    header.setTitleAction(_openSettingsSearch);
    if (!_initialSubApplied && widget.initialSub != null) {
      _initialSubApplied = true;
      // push() notifies the header's inherited notifier. Doing that from
      // didChangeDependencies would dirty an ancestor while it is still being
      // built, so apply the deep-linked title on the next frame instead.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _headerController == header) {
          header.push(widget.initialSub!, _back, showSearch: false);
          _focusAfterSubChange(sub: _sub);
        }
      });
    }
  }

  @override
  void dispose() {
    // Don't leave a stale action behind for the next root page's magnifier.
    _headerController?.setTitleAction(null);
    _headerController?.clearSecondAction();
    _headerController?.clearInlineAction();
    _widgetQuery.dispose();
    _widgetSearchFocus.dispose();
    super.dispose();
  }

  /// The original opens 搜索设置 inside the settings content area with the
  /// sidebar/bottom nav fixed, driven by the same ← title as every sub-page.
  /// So this is a normal settings sub-page, not a Navigator route.
  void _openSettingsSearch() => _open(_searchSub);

  static const _searchSub = '搜索设置';

  void _onSearchPick(SettingsSearchEntry entry) {
    if (entry.subPage.isEmpty) {
      _back();
    } else {
      // Results carry the exact owning sub id. Pop the search sub-page first
      // so the back stack stays coherent, then open the target.
      if (_parents.isNotEmpty && _parents.last == _searchSub) {
        _parents.removeLast();
        if (_focusReturnLabels.isNotEmpty) _focusReturnLabels.removeLast();
      }
      _open(entry.subPage);
    }
    // Root entries open their sub-page at the top; sub-page entries scroll the
    // owning row into view after the list has been rebuilt.
    if (!entry.fromRoot || entry.subPage.isEmpty) _revealSearchTarget(entry);
  }

  /// 1.1.9：点搜索结果不是只打开所在子页，还要滚到并停在那一行，停稳后
  /// 让那一行高亮闪一下，提示用户匹配的是哪一项。
  void _revealSearchTarget(SettingsSearchEntry entry) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _findSettingRowContext(entry);
      if (target == null) return;
      final row = target is StatefulElement && target.state is _RowState
          ? target.state as _RowState
          : null;
      // 遥控器选中搜索结果时也把焦点落到那一行，随后回车即可直接打开。
      RemoteFocusRegistry.focusByDebugLabel(
        'settings-row:${entry.title}',
        alignment: 0.3,
      );
      Scrollable.ensureVisible(
        target,
        alignment: 0.3,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ).then((_) {
        if (row != null && row.mounted) row.flashReveal();
      });
    });
  }

  BuildContext? _findSettingRowContext(SettingsSearchEntry entry) {
    BuildContext? found;
    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is _Row &&
          widget.title == entry.title &&
          (entry.subtitle == null || widget.subtitle == entry.subtitle)) {
        found = element;
        return;
      }
      element.visitChildElements(visit);
    }

    (context as Element).visitChildElements(visit);
    return found;
  }

  /// Build the searchable index from the very same row builders the settings
  /// page renders, so a row can never appear in settings but be missing from
  /// search (or the other way round). Each `_GroupLabel` sets the breadcrumb's
  /// last segment; each `_Row` becomes one entry pointing at its owning sub.
  /// Root rows whose title opens a real sub-page. The search index stores the
  /// owning sub-page so a tap jumps there instead of merely closing search.
  static const _rootSearchTargets = {
    '外观': '外观',
    '首页与导航': '首页与导航',
    '组件': '组件',
    '搜索与输入': '搜索与输入',
    '播放': '播放',
    '媒体徽章': '媒体徽章',
    '账号管理': '账号管理',
    'AI 大模型': 'AI 大模型',
    'TV友好功能': 'TV友好功能',
    '推送识别': '推送识别',
    '第三方环境插件配置': lcbThirdPartyEnvSub,
    '数据与存储': '数据与存储',
    '用户协议': '用户协议',
  };

  List<SettingsSearchEntry> _buildSearchIndex(AppStore store) {
    final result = <SettingsSearchEntry>[];

    void collect(List<Widget> rows, String sub, String group) {
      for (final row in rows) {
        if (row is _GroupLabel) {
          group = row.text;
        } else if (row is _Group) {
          for (final child in row.rows) {
            result.add(
              SettingsSearchEntry(
                title: child.title,
                subtitle: child.subtitle,
                path: sub.isEmpty ? '设置 › $group' : '设置 › $sub › $group',
                subPage: sub.isEmpty
                    ? (_rootSearchTargets[child.title] ?? '')
                    : sub,
                fromRoot: sub.isEmpty,
              ),
            );
          }
        }
      }
    }

    collect(_rootRows(store), '', '');
    for (final sub in _indexedSubs) {
      collect(_subRows(sub, store), sub, '');
    }
    // De-duplicate by title+sub: a few rows are intentionally reachable from
    // two places (e.g. 弹幕源) and should not produce two identical results.
    final seen = <String>{};
    return result.where((e) => seen.add('${e.subPage}|${e.title}')).toList();
  }

  /// Sub-pages whose rows are real settings rows (as opposed to the plugin
  /// pages like 组件/字幕网站 that expose no [_Row]s to index).
  static const _indexedSubs = [
    '外观',
    '首页与导航',
    '导航栏',
    '搜索与输入',
    '播放',
    '字幕',
    '弹幕源',
    '媒体徽章',
    '内置徽章',
    '数据与存储',
    '下载管理',
    '账号管理',
    'AI 大模型',
    // 版本更新页里的「GitHub 下载镜像」是唯一可调的网络线路项，纳入索引后
    // 设置搜索（如搜「镜像」「GitHub」）才能定位到它。
    '版本更新',
  ];

  ({int files, int bytes}) _preloadStats = (files: 0, bytes: 0);
  int _imageCacheBytes = 0;
  ({int files, int bytes}) _tmdbStats = (files: 0, bytes: 0);

  /// Cache size is read from disk, not invented: entering 播放 refreshes it and
  /// clearing it refreshes again, so the row never claims "0 KB" with files
  /// still sitting in the cache directory.
  void _refreshPreloadCache() {
    final stats = _preloadCache.stats();
    if (mounted &&
        (stats.files != _preloadStats.files ||
            stats.bytes != _preloadStats.bytes)) {
      setState(() => _preloadStats = stats);
    } else {
      _preloadStats = stats;
    }
  }

  /// 网络海报走 Flutter 的 imageCache；进「数据与存储」时读一次真实占用，
  /// 清完再读一次，不能一直摆着 0 KB。
  void _refreshImageCache() {
    final bytes = _imageCache.bytes;
    if (mounted && bytes != _imageCacheBytes) {
      setState(() => _imageCacheBytes = bytes);
    } else {
      _imageCacheBytes = bytes;
    }
  }

  /// TMDB 缓存按真实文件统计：进「数据与存储」读一次，清完再读一次。
  void _refreshTmdbCache() {
    final stats = _tmdbCache.stats();
    if (mounted &&
        (stats.files != _tmdbStats.files || stats.bytes != _tmdbStats.bytes)) {
      setState(() => _tmdbStats = stats);
    } else {
      _tmdbStats = stats;
    }
  }

  Future<void> _clearTmdbCache() async {
    if (_tmdbStats.files == 0) {
      _refreshTmdbCache();
      _toast('当前没有可清除的 TMDB 缓存');
      return;
    }
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清理 TMDB 缓存？',
      message: '网络挂载的海报缓存会在下次打开时重新扫描和刮削。',
      confirmLabel: '清理',
    );
    if (confirmed != true) return;
    _tmdbCache.clear();
    _refreshTmdbCache();
    _toast('TMDB 缓存已清理');
  }

  Future<void> _clearImageCache() async {
    if (_imageCache.count == 0) {
      _refreshImageCache();
      _toast('当前没有可清除的图片缓存');
      return;
    }
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清除图片缓存？',
      message:
          '当前缓存 ${_imageCache.count} 张图片、'
          '${_cacheSizeLabel(_imageCache.bytes)}。清除后海报和头像会重新从网络获取。',
      confirmLabel: '清除',
    );
    if (confirmed != true) return;
    _imageCache.clear();
    _refreshImageCache();
    _toast('图片缓存已清除');
  }

  /// Probe the real install state once when Settings opens on Android, so the
  /// plugin-list row never shows a stale 未安装 for a runtime installed in an
  /// earlier session. Failure keeps the old value; the sub-page probes again.
  Future<void> _primeNodeStatus() async {
    try {
      nodeStatus.value = await NodeChannel().state();
    } on Object catch (_) {
      // Keep the previous value; the Node.js sub-page re-probes on entry.
    }
  }

  String? _focusedSettingsRowLabel() {
    final label = FocusManager.instance.primaryFocus?.debugLabel;
    if (label != null && label.startsWith('settings-row:')) return label;
    return null;
  }

  /// 设置页在子页之间切换后把遥控器焦点放到合理位置：
  /// 进入子页 → 新子页的第一项；返回 → 刚才打开这一页的那一行，找不到时
  /// 退回当前页第一项。搜索子页自带 autofocus 的输入框，不抢焦点。
  void _focusAfterSubChange({required String? sub, String? returnLabel}) {
    if (sub == _searchSub) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sub != sub) return;
      if (returnLabel != null &&
          RemoteFocusRegistry.focusByDebugLabel(returnLabel)) {
        return;
      }
      RemoteFocusRegistry.focusContent();
    });
  }

  void _open(String sub) {
    if (sub == '播放') _refreshPreloadCache();
    if (sub == '数据与存储') {
      _refreshImageCache();
      _refreshTmdbCache();
    }
    _parents.add(_sub);
    _focusReturnLabels.add(_focusedSettingsRowLabel());
    setState(() => _sub = sub);
    _focusAfterSubChange(sub: sub);
    final header = LcbPageHeaderScope.of(context);
    header.push(sub, _back, showSearch: false);
    if (sub == '组件') {
      _bindWidgetHeaderActions();
      return;
    }
    if (sub == '新页面' || sub == '编辑页面') {
      header.setTitleAction(_openSettingsSearch);
      header.clearSecondAction();
      header.setSubtitle('${_editingPage?.sections.length ?? 0} 个组件');
      header.setExtraAction(
        icon: CupertinoIcons.checkmark_circle,
        action: () => _pageEditorController.save?.call(),
      );
      return;
    }
    header.setTitleAction(_openSettingsSearch);
    header.clearSecondAction();
    header.clearInlineAction();
    header.clearExtra2Action();
    if (sub == '播放页按钮布局') {
      header.setInlineAction(
        label: '恢复默认',
        action: _confirmResetPlayerButtonLayout,
      );
    }
    if (sub == '下载管理') {
      header.setExtraAction(
        icon: CupertinoIcons.slider_horizontal_3,
        action: () => _open('下载设置'),
      );
      header.setExtra2Action(
        icon: CupertinoIcons.folder,
        semanticLabel: '打开本机目录',
        action: _openLocalFolder,
      );
    } else if (sub == '弹幕源') {
      // 1.1.9 页头「+」直接进三选一，和空态里的「添加弹幕源」同一入口。
      header.setExtraAction(
        icon: CupertinoIcons.plus,
        action: _addDanmakuSource,
      );
    } else if (sub == '字体与字号') {
      header.setExtraAction(
        icon: Icons.add,
        action: () => _importFont(StoreScope.of(context)),
      );
    } else if (sub == '源图标包') {
      header.setExtraAction(
        icon: CupertinoIcons.plus,
        action: () {
          _iconPacksKey.currentState?.importPacks();
        },
      );
    } else if (sub == '媒体徽章') {
      header.setExtraAction(
        icon: CupertinoIcons.plus,
        action: _importBadgePack,
      );
    } else {
      header.clearExtraAction();
    }
  }

  Future<void> _openLocalFolder() async {
    final path = LcbBackup.directory().path;
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', <String>[path]);
      } else if (Platform.isMacOS) {
        await Process.run('open', <String>[path]);
      } else {
        await Process.run('xdg-open', <String>[path]);
      }
    } on Object {
      if (mounted) _toast('本机目录：$path');
    }
  }

  void _back() {
    if (!mounted) return;
    final parent = _parents.isEmpty ? null : _parents.removeLast();
    final returnLabel = _focusReturnLabels.isEmpty
        ? null
        : _focusReturnLabels.removeLast();
    setState(() => _sub = parent);
    _focusAfterSubChange(sub: parent, returnLabel: returnLabel);
    final header = LcbPageHeaderScope.of(context);
    header.clearExtraAction();
    header.clearExtra2Action();
    header.clearSecondAction();
    header.clearInlineAction();
    header.setTitleAction(_openSettingsSearch);
    if (parent == null) {
      header.reset(_title, showSearch: false);
    } else {
      header.push(parent, _back, showSearch: false);
      if (parent == '组件') _bindWidgetHeaderActions();
      if (parent == '下载管理') {
        header.setExtraAction(
          icon: CupertinoIcons.slider_horizontal_3,
          action: () => _open('下载设置'),
        );
        header.setExtra2Action(
          icon: CupertinoIcons.folder,
          semanticLabel: '打开本机目录',
          action: _openLocalFolder,
        );
      }
      if (parent == '弹幕源') {
        header.setExtraAction(
          icon: CupertinoIcons.plus,
          action: _addDanmakuSource,
        );
      }
      if (parent == '字体与字号') {
        header.setExtraAction(
          icon: Icons.add,
          action: () => _importFont(StoreScope.of(context)),
        );
      }
      if (parent == '源图标包') {
        header.setExtraAction(
          icon: CupertinoIcons.plus,
          action: () {
            _iconPacksKey.currentState?.importPacks();
          },
        );
      }
      if (parent == '媒体徽章') {
        header.setExtraAction(
          icon: CupertinoIcons.plus,
          action: _importBadgePack,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    return PopScope(
      // 子页是页面内状态切换（_open 改 _sub），不是 Navigator 路由。没有这层
      // PopScope 时 Android/TV 的系统返回键会直接结束 Activity 退出 app，
      // 而 TV 用户主要靠返回键导航，子页里误退非常容易。根页放行，保持
      // 原来的「返回键退出」语义。弹窗是独立路由，会先于这里消费返回键。
      canPop: _sub == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final sub = _sub != null;
          // 1.1.9：根页左右各 40，子页收窄到 16 让卡片铺满（见 LcbMetrics）。
          final gutter = sub
              ? LcbMetrics.settingsSubGutter
              : LcbMetrics.settingsPaddingFor(width);
          if (_sub == _searchSub) {
            return Padding(
              padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
              child: SettingsSearchView(
                entries: _buildSearchIndex(store),
                onPick: _onSearchPick,
              ),
            );
          }
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: true),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                gutter,
                // 子页顶距 8 与 1.1.9 实测一致；根页首项是分组标签，保留 8。
                sub ? LcbMetrics.settingsSubTopGap : 8,
                gutter,
                40,
              ),
              children: _sub != null
                  ? _subRows(_sub!, store)
                  : _rootRows(store),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _rootRows(AppStore store) => [
    const _GroupLabel('通用'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.wand_stars,
          color: LcbColors.sysIndigo,
          title: '外观',
          subtitle: '深浅色、强调色、液态玻璃、状态栏',
          value: '自动',
          onTap: () => _open('外观'),
        ),
        _Row(
          icon: CupertinoIcons.house_fill,
          color: LcbColors.sysOrange,
          title: '首页与导航',
          subtitle: '导航栏、首页入口、轮播海报',
          onTap: () => _open('首页与导航'),
        ),
        _Row(
          icon: CupertinoIcons.square_grid_2x2_fill,
          color: LcbColors.sysGreen,
          title: '组件',
          subtitle: '导入组件仓库，搭建自定义首页页面',
          value: '${WidgetCenter.repos(store).length} 个仓库',
          onTap: () => _open('组件'),
        ),
        _Row(
          icon: CupertinoIcons.search,
          color: LcbColors.sysBlue,
          title: '搜索与输入',
          subtitle: '平台列表布局、聚合搜索、遥控器键盘',
          onTap: () => _open('搜索与输入'),
        ),
        _Row(
          icon: CupertinoIcons.play_rectangle_fill,
          color: LcbColors.sysPink,
          title: '播放',
          subtitle: '手势、弹幕、倍速、字幕、短剧预载',
          onTap: () => _open('播放'),
        ),
        _Row(
          icon: CupertinoIcons.rosette,
          color: LcbColors.sysPurple,
          title: '媒体徽章',
          subtitle: '4K、杜比、HDR 等规格徽章的开关、显示位置和徽章包',
          value: '内置',
          onTap: () => _open('媒体徽章'),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _GroupLabel('账号与服务'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.person_crop_circle_fill,
          color: LcbColors.sysBlueDark,
          title: '账号管理',
          subtitle: 'TMDB、服务代理、Trakt、Bangumi、豆瓣',
          value: store.settings.tmdbApiKey.isEmpty ? 'TMDB 未设置' : 'TMDB 已设置',
          onTap: () => _open('账号管理'),
        ),
        _Row(
          icon: CupertinoIcons.sparkles,
          color: LcbColors.sysViolet,
          title: 'AI 大模型',
          subtitle: '集名净化、字幕翻译；Py 源安全检测未实现',
          value: _aiConfigured(store) ? '已配置' : '未配置',
          onTap: () => _open('AI 大模型'),
        ),
        _Row(
          icon: CupertinoIcons.tv_fill,
          color: LcbColors.sysGreen,
          title: 'TV友好功能',
          subtitle: '扫码输入、扫码控制、同步配置、网页端',
          onTap: () => _open('TV友好功能'),
        ),
        _Row(
          icon: CupertinoIcons.tag_fill,
          color: LcbColors.sysOrange,
          title: '推送识别',
          subtitle: '打开分享、剪贴板或其他设备推来的链接',
          onTap: () => _open('推送识别'),
        ),
        // 原版这一项只在电脑端出现，点击直接弹「选择猫源」框，没有子页。
        if (!lcbIsMobilePlatform)
          _Row(
            icon: CupertinoIcons.link,
            color: LcbColors.sysPurple,
            title: '猫源配置与网盘登录',
            subtitle: '配置猫源网页、扫码登录网盘',
            onTap: _showCatSourcePicker,
          ),
        _Row(
          icon: CupertinoIcons.cube_box_fill,
          color: LcbColors.sysViolet,
          title: '第三方环境插件配置',
          subtitle: lcbIsMobilePlatform ? 'Node.js 运行环境' : 'TVBox 兼容环境',
          valueListenable: tvboxController.status,
          valueResolver: () =>
              tvboxPluginStatusLabel(tvboxController.status.value),
          onTap: () => _open(lcbThirdPartyEnvSub),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _GroupLabel('数据'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.archivebox_fill,
          color: LcbColors.sysGray,
          title: '数据与存储',
          subtitle: '备份恢复、下载管理、缓存与观看历史',
          // The only group whose numbers are real, so it opens instead of
          // sitting as a placeholder.
          value: '${store.sources.length} 个源',
          onTap: () => _open('数据与存储'),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _GroupLabel('关于'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.doc_text_fill,
          color: LcbColors.sysIndigo,
          title: '用户协议',
          subtitle: '最后更新：2026-12-04',
          onTap: () => _open('用户协议'),
        ),
        _unavailableRow(
          icon: CupertinoIcons.chart_bar_alt_fill,
          color: LcbColors.sysGreen,
          title: '匿名启动统计',
          subtitle: '没有上报后端，本版不会发送任何统计',
        ),
        _Row(
          icon: CupertinoIcons.chat_bubble_2_fill,
          color: LcbColors.sysSky,
          title: '联系我们',
          subtitle: 'QQ 群 ${LcbAppInfo.qqGroupNumber} · 点击加群，长按复制群号',
          onTap: _contactJoin,
          onLongPress: _contactCopyGroup,
        ),
      ],
    ),
    _VersionFooter(onTap: () => _open('版本更新')),
  ];

  /// Dispatches the active sub-page to its row builder. New sub-pages add a
  /// case here; unknown ids fall back to an empty card so the back button still
  /// works while a page is being wired up.
  List<Widget> _subRows(String sub, AppStore store) {
    switch (sub) {
      case '外观':
        return _appearanceRows(store);
      case '自定义背景':
        return _customBackgroundRows(store);
      case '我的界面':
        return _myInterfaceRows(store);
      case '资料语言 / 地区':
        return _languageRows(store);
      case '字体与字号':
        return _fontRows(store);
      case '首页与导航':
        return _homeNavRows(store);
      case '导航栏':
        return _navBarRows(store);
      case '搜索与输入':
        return _searchInputRows(store);
      case '集名与标题净化':
        return _titleCleanRows(store);
      case '播放':
        return _playbackRows(store);
      case '内核设置':
        return _kernelRows(store);
      case '播放页按钮布局':
        return _playerButtonLayoutRows(store);
      case '硬解兼容模式':
        return _codecCompatRows(store);
      case '字幕':
        return _subtitleRows(store);
      case '字幕网站':
        return const [SubtitleSitesSettings()];
      case '弹幕源':
        return _danmakuSourceRows(store);
      case '组件':
        return _widgetRows(store);
      case '新页面':
      case '编辑页面':
        return [
          PageEditorContent(
            key: ValueKey(_editingPage?.id ?? 'new'),
            page: _editingPage,
            controller: _pageEditorController,
            embedded: true,
          ),
        ];
      case '媒体徽章':
        return _badgeRows(store);
      case '内置徽章':
        return _builtinBadgeRows(store);
      case '数据与存储':
        return _dataRows(store);
      case '版本更新':
        return _updateRows(store);
      case '用户协议':
        return const [UserAgreementContent()];
      case '备份与恢复':
        return [_BackupRestoreSection(store: store)];
      case '下载管理':
        return _downloadRows();
      case '下载设置':
        return _downloadSettingsRows();
      case '源图标包':
        return [_IconPacksSection(key: _iconPacksKey)];
      case '自定义页面':
        return const [CustomPagesSettings()];
      case '账号管理':
        return [AccountSettingsContent(onOpen: _open)];
      case 'TMDB':
        return [TmdbSettingsContent(store: store, onOpen: _open)];
      case '服务代理':
        return [ProxySettingsContent(store: store)];
      case '账号字幕网站':
        return [AccountSubtitleSitesContent(store: store)];
      case '短剧追更':
        return [ShortDramaSettingsContent(store: store)];
      case 'AI 大模型':
        return [AiModelSettingsContent(store: store, onNotice: _toast)];
      case 'TV友好功能':
        return _tvFriendlyRows(store);
      case '扫码输入':
        return const [_TvInputSection()];
      case '扫码控制':
        return const [_TvControlSection()];
      case '网页端':
        return const [_TvWebSection()];
      case lcbThirdPartyEnvSub:
        // 桌面端保持原样（TVBox 兼容环境入口卡）；手机端原生支持 TVBox，
        // 这里只留唯一能真正安装的 Node.js 环境卡。
        if (lcbIsMobilePlatform) return _envPluginRows();
        return [...thirdPartyEnvRows(onOpenDetail: () => _open('TVBox 兼容环境'))];
      case 'Node.js 运行环境':
        return [const _NodeRuntimeSection()];
      // 入口已隐藏，但子页保留：后续补齐磁力 / PHP 运行时后直接放开入口即可。
      case '磁力播放':
        return _infoRows('磁力播放', '磁力链接边下边播的插件与 tracker 单独安装；本版不预装，用到时请自行安装。');
      case 'PHP 运行环境':
        return _infoRows('PHP 运行环境', 'PHP 源、DS 本地包里的 PHP 源要用；本版不预装，用到时请自行安装。');
      case 'TVBox 兼容环境':
        return [TvBoxEnvRows(onMessage: _toast)];
      case '推送识别':
        return [PushRecognitionPage(onNotice: (message) => _toast(message))];
      default:
        return const [];
    }
  }

  List<Widget> _infoRows(String title, String note) => [
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.info_circle,
          color: LcbColors.sysBlue,
          title: title,
          subtitle: note,
        ),
      ],
    ),
  ];

  /// 1.1.9「TV友好功能」五项：共用同一套局域网配对服务与二维码弹框。
  List<Widget> _tvFriendlyRows(AppStore store) => [
    const _GroupLabel('多设备'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.qrcode,
          color: LcbColors.sysGreen,
          title: '接收配置',
          subtitle: '显示二维码，等待其他设备发送',
          onTap: () => showTvReceiveDialog(
            context: context,
            store: store,
            mode: TvLanMode.receive,
          ),
        ),
        _Row(
          icon: CupertinoIcons.arrow_up_arrow_down_circle,
          color: LcbColors.sysBlue,
          title: '发送到其他设备',
          subtitle: '扫描对方的二维码，选择要同步的内容',
          onTap: () => showTvSendFlow(context: context, store: store),
        ),
        _Row(
          icon: CupertinoIcons.keyboard,
          color: LcbColors.sysOrange,
          title: '扫码输入',
          subtitle: '手机扫电视上的二维码，直接在手机上打字',
          onTap: () => _open('扫码输入'),
        ),
        _Row(
          icon: CupertinoIcons.game_controller,
          color: LcbColors.sysRed,
          title: '扫码控制',
          subtitle: '把电视的界面镜像到手机上，由手机操作',
          onTap: () => _open('扫码控制'),
        ),
        _Row(
          icon: CupertinoIcons.rectangle_on_rectangle,
          color: LcbColors.sysPurple,
          title: '网页端',
          subtitle: '在电脑浏览器里浏览收藏并播放',
          valueListenable: TvLanHost.instance.revision,
          valueResolver: () =>
              TvLanHost.instance.isRunning(TvLanMode.web) ? '运行中' : '',
          onTap: () => _open('网页端'),
        ),
      ],
    ),
    const _Note(
      '电视上不方便输入地址：在电视上选「接收配置」显示二维码，'
      '再用手机选「发送到其他设备」扫码即可，两台设备需在同一局域网。',
    ),
  ];

  /// 安卓端「第三方环境插件配置」入口页：只留有真实安装与探测逻辑的
  /// Node.js（猫源 / DS 依赖，装好后状态变「已安装」）。磁力播放与 PHP 在
  /// 两端都没有运行时，入口暂时隐藏、子页分支保留，后续补齐运行时后放开入口
  /// 即可。手机端原生支持 TVBox，这里不放 TVBox 行；桌面端整页保持原来的
  /// 兼容环境入口卡。
  List<Widget> _envPluginRows() {
    const notInstalled = '未安装';
    return [
      _Group(
        rows: [
          _Row(
            icon: Icons.developer_board,
            color: LcbColors.sysGreen,
            title: 'Node.js 运行环境',
            subtitle: '猫源、drpy-node（DS）本地包要用；需要时自行安装',
            valueListenable: nodeStatus,
            valueResolver: () {
              final node = nodeStatus.value;
              if (node != null && node.ready) return '已安装';
              if (node != null && !node.supported) return '不支持';
              return notInstalled;
            },
            onTap: () => _open('Node.js 运行环境'),
          ),
        ],
      ),
      const _Note('Node.js 不随安装包带，用到时在这个页面里下载安装。'),
    ];
  }

  /// 1.1.9「自定义背景」子页：主区域与侧边栏各一张本机图片，各自的
  /// 遮挡/模糊强度。图片复制到私有目录、配置写独立 prefs key，不进备份。
  List<Widget> _customBackgroundRows(AppStore store) {
    final config = store.backgroundConfig;
    return [
      const _GroupLabel('主区域'),
      _Group(
        rows: [
          _Row(
            icon: Icons.image_outlined,
            color: LcbColors.sysGreen,
            title: config.hasMain ? '更换背景图片' : '选择背景图片',
            subtitle: '选一张图片垫在整个应用下面。只保存在本机，不随备份带走。',
            value: config.hasMain ? '已设置' : null,
            onTap: () => _pickBackgroundImage(store, 'main'),
          ),
          if (config.hasMain)
            _Row(
              icon: Icons.delete_outline,
              color: LcbColors.sysRed,
              title: '清除背景',
              onTap: () => _clearBackground(store, 'main'),
            ),
        ],
      ),
      const _GroupLabel('遮挡：底色盖住背景图的程度，越大文字越清楚、背景越淡。', topGap: 10),
      _Card(
        child: _BgSlider(store: store, slot: 'main'),
      ),
      const _GroupLabel('侧边栏'),
      _Group(
        rows: [
          _Row(
            icon: Icons.image_outlined,
            color: LcbColors.sysGreen,
            title: config.hasSidebar ? '更换侧边栏背景' : '选择侧边栏背景',
            subtitle: '左边侧边栏可以单独选一张背景图，和主区域互不影响。只保存在本机。',
            value: config.hasSidebar ? '已设置' : null,
            onTap: () => _pickBackgroundImage(store, 'sidebar'),
          ),
          if (config.hasSidebar)
            _Row(
              icon: Icons.delete_outline,
              color: LcbColors.sysRed,
              title: '清除侧边栏背景',
              onTap: () => _clearBackground(store, 'sidebar'),
            ),
        ],
      ),
      const _GroupLabel('侧边栏遮挡', topGap: 10),
      _Card(
        child: _BgSlider(store: store, slot: 'sidebar', kind: 'overlay'),
      ),
      const _GroupLabel('模糊：数值越大越朦胧。', topGap: 10),
      _Card(
        child: _BgSlider(store: store, slot: 'sidebar', kind: 'blur'),
      ),
      const _Note('页面底色会变成半透明，背景图从下面透出来；首页的封面、剧照等内容仍盖在背景图上面。'),
    ];
  }

  Future<void> _pickBackgroundImage(AppStore store, String slot) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '图片',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        ),
      ],
    );
    if (file == null) return;
    try {
      await store.setBackgroundImage(file.path, slot: slot);
      if (!mounted) return;
      _toast('已设为背景');
    } catch (_) {
      if (!mounted) return;
      _toast('背景图片设置失败，请换一张图片重试');
    }
  }

  Future<void> _clearBackground(AppStore store, String slot) async {
    await store.clearBackgroundImage(slot);
    if (!mounted) return;
    _toast('已清除背景');
  }

  /// 1.1.9「我的界面」子页：历史 / 收藏 / 追剧三行带拖拽手柄，拖动即改变
  /// 「我的」页头 tab 的显示顺序，持久化到 AppSettings.mineTabOrder。
  List<Widget> _myInterfaceRows(AppStore store) {
    const icons = <int, IconData>{
      lcbMineTabHistory: Icons.history,
      lcbMineTabFavorites: Icons.favorite_border,
      lcbMineTabFollow: Icons.video_collection_outlined,
    };
    return [
      DecoratedBox(
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        child: ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          padding: EdgeInsets.zero,
          itemCount: store.mineTabOrder.length,
          // onReorderItem already accounts for the removed row, so pass the
          // index pair straight through to the store's permutation guard.
          onReorderItem: store.reorderMineTab,
          itemBuilder: (_, i) {
            final tabId = store.mineTabOrder[i];
            return Column(
              key: ValueKey('mine-interface-tab-$tabId'),
              mainAxisSize: MainAxisSize.min,
              children: [
                _Row(
                  icon: icons[tabId] ?? Icons.history,
                  color: LcbColors.sysGray,
                  title: lcbMineTabLabel(tabId),
                  readOnly: true,
                  trailingWidget: ReorderableDragStartListener(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        Icons.menu,
                        size: 17,
                        color: LcbColors.settingsQuiet,
                      ),
                    ),
                  ),
                ),
                if (i < store.mineTabOrder.length - 1)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: shellUsesBottomNav(MediaQuery.sizeOf(context).width)
                        ? 74
                        : 106,
                    endIndent: 16,
                    color: LcbColors.cardDivider,
                  ),
              ],
            );
          },
        ),
      ),
    ];
  }

  /// 原版流程：点「猫源配置与网盘登录」直接摆出「选择猫源」弹窗，选中源后才用
  /// 系统浏览器打开该源的 /website。登录由源自行保存，App 不伪造登录态。
  Future<void> _showCatSourcePicker() async {
    final store = StoreScope.of(context);
    final cats = store.sources
        .where((source) => store.spiderAddressOf(source) != null)
        .toList();
    final pick = await showCatSourcePicker(context, sources: cats);
    if (pick.source == null || !mounted) return;
    await _openCatPanel(source: pick.source);
  }

  /// Opens the picked source's own panel in the system browser. The扫码 and
  /// Cookie login controls live inside that page; we never synthesise them.
  Future<void> _openCatPanel({SourceInfo? source}) async {
    final store = StoreScope.of(context);
    try {
      await openCatPanel(context, store: store, source: source);
    } on Object catch (e) {
      if (!mounted) return;
      await showLcbNoticeDialog(
        context: context,
        title: '猫源配置网页',
        message: '打开失败：$e',
      );
    }
  }

  Future<void> _showAiTranslationSettings() async {
    final store = StoreScope.of(context);
    await showRemoteDialog<void>(
      context: context,
      builder: (_) => _AiTranslationDialog(store: store),
    );
  }

  Future<void> _showKernelDialog() async => showKernelDialog(context);

  /// 1.1.9「内核设置」是子页不是弹框：顶部说明 + 电脑/MPV/MDK 三组。
  /// MPV 的缓冲大小/时长/渲染器写真设置；mpv.conf 与播放日志复用已有真值。
  /// 画面直出（原生窗口绘制）与 MDK 内核当前架构做不到，按原版摆出行、给诚实占位。
  List<Widget> _kernelRows(AppStore store) {
    final logCount = PlaybackLogStore.list().length;
    final logValue = logCount == 0 ? '暂无' : '$logCount 份';
    final s = store.settings;
    return [
      const _Note('改动对之后打开的视频生效，正在播放的需要重新打开。', topGap: 0),
      _GroupLabel(lcbIsMobilePlatform ? '兼容' : '电脑'),
      _Group(
        rows: [
          if (!lcbIsMobilePlatform)
            _Row(
              icon: CupertinoIcons.rectangle_on_rectangle,
              color: LcbColors.sysBlue,
              title: '画面直出',
              subtitle: '原生窗口直出尚未接入，当前走 Flutter 纹理',
              // 原版是一枚开关。功能当前做不到，按硬规则保持关闭态占位，
              // 点击只提示不落状态，绝不伪装成「已开启」。与「播放失败自动
              // 切换内核」等占位开关写法一致。
              toggle: true,
              toggleValue: false,
              onToggle: (_) => _toast('画面直出尚未接入；当前版本画面经 Flutter 纹理输出'),
            ),
          // 解码兼容记录按设备结论收藏，和内核/画面直出同属一组；1.1.9 内核
          // 设置截图没有这一行，属于我们自己的超越项，不再放在「更多」里。
          _Row(
            icon: Icons.memory,
            color: LcbColors.sysRed,
            title: '硬解兼容模式',
            subtitle: '直出硬解异常退出的视频改用拷贝式硬解',
            value: store.codecCompatEntries.isEmpty
                ? '无记录'
                : '${store.codecCompatEntries.length} 个',
            onTap: () => _open('硬解兼容模式'),
          ),
        ],
      ),
      if (!lcbIsMobilePlatform)
        const _Note(
          '画面直出：视频由 libmpv 直接画到原生窗口，不经过 Flutter 界面。'
          '4K、60 帧明显更流畅，也更省电。关掉后退回 Flutter 纹理（能用黑边虚化，'
          '但会掉帧）。改动重启应用后生效。',
        ),
      const SizedBox(height: 12),
      const _GroupLabel('MPV'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.circle_grid_3x3,
            color: LcbColors.sysIndigo,
            title: '最大缓冲大小',
            subtitle: '提前读进内存的数据量上限',
            value: '${s.mpvMaxBufferMB} MB',
            onTap: () => _pickMpvBufferMB(store),
          ),
          _Row(
            icon: CupertinoIcons.timer,
            color: LcbColors.sysOrange,
            title: '最大缓冲时长',
            subtitle: '最多提前缓冲多久的内容',
            value: '${s.mpvMaxBufferSeconds} 秒',
            onTap: () => _pickMpvBufferSeconds(store),
          ),
          _Row(
            icon: CupertinoIcons.sparkles,
            color: LcbColors.sysPurple,
            title: '视频渲染器',
            value: s.mpvRenderer,
            onTap: () => _pickMpvRenderer(store),
          ),
          _Row(
            icon: CupertinoIcons.doc_text_fill,
            color: LcbColors.sysGray,
            title: '自定义 mpv.conf',
            value: s.mpvConfig.trim().isEmpty ? '未设置' : '已设置',
            onTap: () => _setMpvConfig(store),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_doc_fill,
            color: LcbColors.sysBlue,
            title: '播放日志',
            subtitle: '每次播放单独存一个日志文件；播放页的 AI 诊断要用。始终开启',
            value: '已开启',
          ),
          _Row(
            icon: CupertinoIcons.square_arrow_down,
            color: LcbColors.sysTeal,
            title: '导出播放日志',
            value: logValue,
            onTap: () => _showKernelLogActions('MPV', store),
          ),
        ],
      ),
      const _Note(
        '播放日志最多保留最新 20 个、合计不超过 50 MB，旧的自动删除。'
        '日志只记地址的主机和路径，不记账号、密钥等参数。',
      ),
      const SizedBox(height: 12),
      const _GroupLabel('MDK'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.timer,
            color: LcbColors.sysOrange,
            title: '最大缓冲时长',
            subtitle: '最多提前缓冲多久的内容',
            value: '30 秒',
            onTap: () => _toast('当前只有 MPV 一个内核，MDK 的设置尚未接入'),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_doc_fill,
            color: LcbColors.sysBlue,
            title: '播放日志',
            subtitle: '每次播放单独存一个日志文件；播放页的 AI 诊断要用。始终开启',
            value: '已开启',
          ),
          _Row(
            icon: CupertinoIcons.square_arrow_down,
            color: LcbColors.sysTeal,
            title: '导出播放日志',
            value: '暂无',
            onTap: () => _showKernelLogActions('MDK', store),
          ),
        ],
      ),
      const _Note(
        '播放日志最多保留最新 20 个、合计不超过 50 MB，旧的自动删除。'
        '日志只记地址的主机和路径，不记账号、密钥等参数。',
      ),
    ];
  }

  /// 1.1.9「播放页按钮布局」子页：顶上一排 / 底下一排 / 不显示三段。
  /// 拖动右侧把手排序、拖进「不显示」隐藏，改动写回设置并直接作用到播放页。
  List<Widget> _playerButtonLayoutRows(AppStore store) {
    return [_PlayerButtonLayoutEditor(store: store)];
  }

  /// 标题右侧「恢复默认」走原版确认弹框；确认后把布局写回默认并持久化。
  Future<void> _confirmResetPlayerButtonLayout() async {
    final store = StoreScope.of(context);
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '恢复默认布局？',
      confirmLabel: '恢复默认',
      danger: false,
    );
    if (confirmed == true && mounted) {
      await store.resetPlayerButtonLayout();
      if (mounted) _toast('已恢复默认布局');
    }
  }

  Future<void> _pickMpvBufferMB(AppStore store) async {
    final picked = await showLcbSliderDialog(
      context: context,
      title: '最大缓冲大小',
      initialValue: store.settings.mpvMaxBufferMB.toDouble(),
      min: 50,
      max: 1000,
      divisions: 950,
      centeredValue: true,
      confirmLabel: '完成',
      valueLabel: (v) => '${v.round()} MB',
      ticks: [(fraction: 0, label: '50 MB'), (fraction: 1, label: '1000 MB')],
      footer: '缓冲占用的是内存。内存小的设备（电视盒子等）设得太大可能被系统杀掉后台。',
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(mpvMaxBufferMB: picked.round()),
    );
  }

  Future<void> _pickMpvBufferSeconds(AppStore store) async {
    final picked = await showLcbSliderDialog(
      context: context,
      title: '最大缓冲时长',
      initialValue: store.settings.mpvMaxBufferSeconds.toDouble(),
      min: 10,
      max: 1000,
      divisions: 990,
      centeredValue: true,
      confirmLabel: '完成',
      valueLabel: (v) => '${v.round()} 秒',
      ticks: [(fraction: 0, label: '10 秒'), (fraction: 1, label: '1000 秒')],
      footer: '缓冲大小和缓冲时长先到哪个就停在哪个。',
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(mpvMaxBufferSeconds: picked.round()),
    );
  }

  Future<void> _pickMpvRenderer(AppStore store) async {
    final picked = await showLcbChoiceDialog<String>(
      context: context,
      title: '视频渲染器',
      options: [
        (value: 'gpu', label: 'gpu', hint: null),
        (value: 'gpu-next', label: 'gpu-next', hint: null),
      ],
      isCurrent: (v) => v == store.settings.mpvRenderer,
    );
    if (picked == null || picked == store.settings.mpvRenderer) return;
    await store.updateSettings(store.settings.copyWith(mpvRenderer: picked));
    if (picked == 'gpu-next') {
      _toast('当前内置的 libmpv 没有编入 gpu-next（libplacebo），仍按 gpu 渲染');
    }
  }

  /// 内核设置里的播放日志是「动作」弹框，不是跳子页：导出全部 zip / 清空日志。
  Future<void> _showKernelLogActions(String kernel, AppStore store) async {
    if (kernel != 'MPV') {
      _toast('当前只有 MPV 一个内核，MDK 的播放日志尚未接入');
      return;
    }
    final action = await showLcbChoiceDialog<String>(
      context: context,
      title: 'MPV 播放日志',
      options: [
        (value: 'export', label: '导出全部日志（zip）', hint: null),
        (value: 'clear', label: '清空日志', hint: null),
      ],
      isCurrent: (_) => false,
    );
    if (action == null) return;
    if (action == 'clear') {
      final removed = PlaybackLogStore.clear();
      if (mounted) setState(() {});
      _toast(removed == 0 ? '没有可清空的播放日志' : '已清空 $removed 份播放日志');
      return;
    }
    final dir = Directory(p.join(PlaybackLogStore.directory().path, 'exports'));
    if (!dir.existsSync()) await dir.create(recursive: true);
    final target = p.join(dir.path, 'playback-logs.zip');
    try {
      await PlaybackLogStore.exportAllZip(targetPath: target);
      _toast('日志已导出到 $target');
    } on Object {
      _toast('没能导出日志');
    }
  }

  _Row _unavailableRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) => _Row(icon: icon, color: color, title: title, subtitle: subtitle);

  bool _aiConfigured(AppStore store) => AiTranslationConfig(
    baseUrl: store.settings.aiBaseUrl,
    model: store.settings.aiModel,
    apiKey: store.settings.aiApiKey,
    targetLang: store.settings.aiTargetLang,
  ).ready;

  String _cacheSizeLabel(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _clearPreloadCache() async {
    final stats = _preloadCache.stats();
    if (stats.files == 0) {
      _toast('当前没有短剧预载缓存');
      return;
    }
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清理短剧预载缓存？',
      message:
          '共 ${stats.files} 个文件、${_cacheSizeLabel(stats.bytes)}。'
          '清除后下一集会重新从源站下载，手动下载和内核磁盘缓存不受影响。',
      confirmLabel: '清除',
    );
    if (confirmed != true) return;
    final removed = await _preloadCache.clear();
    if (!mounted) return;
    _refreshPreloadCache();
    // 1.1.9 明文「短剧预载缓存已清理」，数量附在后面让用户知道清了多少。
    _toast(removed > 0 ? '短剧预载缓存已清理（$removed 个文件）' : '短剧预载缓存已清理');
  }

  /// 浏览器 UA：留空回到内核默认值。原版是「输入 + 四个预设胶囊 + 保存」弹框，
  /// 预设只把真实 UA 填进输入框，仍要按保存才写入。
  Future<void> _setBrowserUA(AppStore store) async {
    final ua = await showLcbInputDialog(
      context: context,
      title: '浏览器 UA',
      hint: '留空 = 内核默认，如 Mozilla/5.0 (...) Chrome/124...',
      current: store.settings.browserUA,
      presets: [
        (
          label: 'Chrome（电脑）',
          value:
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
        ),
        (
          label: 'Chrome（安卓）',
          value:
              'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
        ),
        (
          label: 'Safari（iPhone）',
          value:
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
              'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
              'Mobile/15E148 Safari/604.1',
        ),
        (label: 'okhttp', value: 'okhttp/4.12.0'),
      ],
    );
    if (ua == null) return;
    final value = ua.trim();
    await store.updateSettings(store.settings.copyWith(browserUA: value));
    if (!mounted) return;
    _toast(value.isEmpty ? '浏览器 UA 已恢复默认' : '浏览器 UA 已保存');
  }

  /// 1.1.9「自定义 mpv.conf」：原样存本机，播放时在内置设置之后逐行应用。
  /// 弹框按原版形态：上方逐行说明 + 多行 key=value 输入 + 保存。
  Future<void> _setMpvConfig(AppStore store) async {
    final text = await showLcbTextAreaDialog(
      context: context,
      title: '自定义 mpv.conf',
      helper:
          '一行一个，写法同 mpv.conf，例如：\n'
          'hwdec=mediacodec-copy\n'
          'video-sync=display-resample\n'
          '在其它设置之后应用，可以覆盖它们。# 开头的行是注释。',
      hint: 'key=value',
      current: store.settings.mpvConfig,
    );
    if (text == null) return;
    await store.updateSettings(store.settings.copyWith(mpvConfig: text.trim()));
    if (!mounted) return;
    _toast(text.trim().isEmpty ? '已清空自定义配置' : '自定义 mpv.conf 已保存');
  }

  /// 默认倍速写进 store 而不是只改当前播放；下一次开播由 shell 作为
  /// initialRate 交给播放页。原版是五档单选弹框，不是滑块。
  Future<void> _setDefaultRate(AppStore store) async {
    const rates = [0.75, 1.0, 1.25, 1.5, 2.0];
    final picked = await _choose<double>('默认倍速', [
      for (final r in rates) (value: r, label: _formatRate(r), hint: null),
    ], isCurrent: (v) => v == store.settings.playerRate);
    if (picked == null) return;
    await store.updateSettings(store.settings.copyWith(playerRate: picked));
    if (!mounted) return;
    _toast('默认倍速已设为 ${_formatRate(picked)}');
  }

  /// 首页顶部平台按钮的文字上限。0 表示整名显示；范围内钳制由模型和这里各做一次。
  Future<void> _setPlatformNameLimit(AppStore store) async {
    final raw = await showRemoteDialog<String>(
      context: context,
      builder: (_) =>
          _PlatformLimitDialog(current: '${store.settings.platformNameLimit}'),
    );
    if (raw == null) return;
    final parsed = int.tryParse(raw.trim()) ?? store.settings.platformNameLimit;
    final limit = parsed < 0 ? 0 : (parsed > 40 ? 40 : parsed);
    await store.updateSettings(
      store.settings.copyWith(platformNameLimit: limit),
    );
    if (!mounted) return;
    _toast(limit == 0 ? '平台名显示完整名称' : '平台名最多显示 $limit 字');
  }

  // ---------------------------------------------------------------------------
  // 数据与存储
  // ---------------------------------------------------------------------------

  /// 下载管理 — 1.1.9 是空态；本版不内置下载器，空态说明写真实的取地址方式。
  List<Widget> _downloadRows() => [
    Padding(
      padding: const EdgeInsets.only(top: 168),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.arrow_down_circle,
              size: 42,
              color: LcbColors.sysGray,
            ),
            const SizedBox(height: 14),
            LText(
              '还没有下载',
              style: TextStyle(
                fontSize: LcbType.section,
                fontWeight: FontWeight.w600,
                color: LcbColors.text,
              ),
            ),
            const SizedBox(height: 8),
            LText(
              '在影视详情页点「下载」，逐集复制播放地址，交给自己的下载工具',
              style: TextStyle(
                fontSize: LcbType.body,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ],
        ),
      ),
    ),
  ];

  /// 下载设置 — 原版是线程数/分片/限速滑块；本版没有下载器，只保留真实的
  /// 取地址方式说明，不画假滑块、不写假参数。
  List<Widget> _downloadSettingsRows() => [
    const _GroupLabel('下载方式'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.link,
          color: LcbColors.sysBlue,
          title: '复制播放地址',
          subtitle: '在详情页逐集解析真实地址，粘贴到自己的下载工具',
        ),
      ],
    ),
    const _Note('本版不内置下载器，也没有下载队列；线程数、分片、限速等参数不适用。'),
  ];

  /// 版本更新：原版在「关于」分组里放这一行，点进去检查 GitHub Releases。
  List<Widget> _updateRows(AppStore store) => [
    const _GroupLabel('版本更新'),
    // ignore: prefer_const_constructors
    _Group(
      rows: [
        // ignore: prefer_const_constructors
        _Row(
          icon: CupertinoIcons.info_circle_fill,
          color: LcbColors.sysIndigo,
          title: '当前版本',
          subtitle: '检查更新只读取公开 Release，不上传任何数据',
          value: '${LcbAppInfo.version}（${LcbAppInfo.build}）',
        ),
        _Row(
          icon: CupertinoIcons.bell_circle_fill,
          color: LcbColors.sysOrange,
          title: '启动时自动检查',
          subtitle: '关闭后启动时不再检查，也不弹更新提示',
          toggle: true,
          toggleValue: store.settings.autoCheckUpdate,
          onToggle: (value) async {
            await store.updateSettings(
              store.settings.copyWith(autoCheckUpdate: value),
            );
          },
        ),
        _Row(
          icon: CupertinoIcons.refresh_circled,
          color: LcbColors.sysGreen,
          title: '立即检查',
          subtitle: '点一下检查是否有新版本',
          onTap: _checkForUpdate,
        ),
        _Row(
          icon: CupertinoIcons.globe,
          color: LcbColors.sysTeal,
          title: 'GitHub 下载镜像',
          subtitle: '更新、配置抓取与运行时下载共用',
          value: GitHubMirrors.describeSelection(store.settings.githubMirror),
          onTap: () => _openMirrorSettings(store),
        ),
      ],
    ),
  ];

  Future<void> _openMirrorSettings(AppStore store) async {
    final picked = await showGitHubMirrorDialog(
      context: context,
      current: store.settings.githubMirror,
    );
    if (!mounted) return;
    if (picked == null) {
      // 即使取消，弹窗里可能刚测过速（自动模式的最佳镜像已更新），
      // 重新构建让入口行的「自动（xxx）」立即反映出来。
      setState(() {});
      return;
    }
    final normalized = picked == GitHubMirrors.auto
        ? GitHubMirrors.auto
        : (GitHubMirrors.normalizePrefix(picked) ?? GitHubMirrors.auto);
    await store.updateSettings(
      store.settings.copyWith(githubMirror: normalized),
    );
  }

  Future<void> _checkForUpdate() async {
    if (!mounted) return;
    _toast('正在检查更新…');
    final result = await AppUpdateChecker().check();
    if (!mounted) return;
    await showUpdateDialog(
      context,
      result,
      skippedVersion: StoreScope.of(context).settings.skippedUpdateVersion,
      onSkip: (version) async {
        await StoreScope.of(context).updateSettings(
          StoreScope.of(
            context,
          ).settings.copyWith(skippedUpdateVersion: version),
        );
      },
    );
  }

  /// "1 个源 · 59 个站点" is the one place a user sees what this install holds.
  List<Widget> _dataRows(AppStore store) => [
    const _GroupLabel('数据'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.archivebox_fill,
          color: LcbColors.sysOrange,
          title: '备份与恢复',
          subtitle: '把资源、收藏等导出成文件，或从文件恢复',
          onTap: () => _open('备份与恢复'),
        ),
        _Row(
          icon: CupertinoIcons.arrow_down_circle_fill,
          color: LcbColors.sysBlue,
          title: '下载管理',
          value: '0 个',
          onTap: () => _open('下载管理'),
        ),
        _Row(
          icon: CupertinoIcons.slider_horizontal_3,
          color: LcbColors.sysTeal,
          title: '下载设置',
          subtitle: '线程数、m3u8 分片、同时下载数、限速、重试',
          onTap: () => _open('下载设置'),
        ),
        _Row(
          icon: CupertinoIcons.square_stack_3d_down_right,
          color: LcbColors.sysPurple,
          title: '源图标包',
          subtitle: '从 ZIP 或链接导入、命名和删除图标包',
          onTap: () => _open('源图标包'),
        ),
        _Row(
          icon: CupertinoIcons.photo,
          color: LcbColors.sysGray,
          title: '清除图片缓存',
          value: _cacheSizeLabel(_imageCacheBytes),
          onTap: () => _clearImageCache(),
        ),
        _Row(
          icon: CupertinoIcons.bubble_left_fill,
          color: LcbColors.sysSky,
          title: '清理 TMDB 缓存',
          subtitle: '网络挂载的剧集结果与 TMDB 资料；清理后下次打开会重新刷新',
          value: _cacheSizeLabel(_tmdbStats.bytes),
          onTap: () => _clearTmdbCache(),
        ),
        _Row(
          icon: CupertinoIcons.time,
          color: LcbColors.sysRed,
          title: '清空观看历史',
          value: '${store.history.length} 条',
          onTap: () => _clearHistory(store),
        ),
      ],
    ),
    const SizedBox(height: 18),
    const _GroupLabel('更多'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.doc_text_fill,
          color: LcbColors.sysIndigo,
          title: '播放日志',
          subtitle: '每次播放单独存一份，AI 诊断要用；可导出',
          value: '${PlaybackLogStore.list().length} 份',
          onTap: () => showPlaybackLogsDialog(context),
        ),
      ],
    ),
  ];

  /// The toggle's subtitle tells the truth about what will happen: an unset
  /// duration means nothing is skipped even with the switch on.
  /// Empties the watch history after a confirmation, so the row's count, the
  /// history page and the home rail all drop to zero together.
  Future<void> _clearHistory(AppStore store) async {
    final count = store.history.length;
    if (count == 0) {
      _toast('观看历史已经是空的');
      return;
    }
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清空观看历史？',
      confirmLabel: '清空',
    );
    if (confirmed != true) return;
    await store.clearHistory();
    if (!mounted) return;
    _toast('已清空 $count 条观看历史');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// 点击「联系我们」：能拉起加群页就不打扰；拉不起就复制群号并如实提示。
  Future<void> _contactJoin() async {
    final opened = await openContactGroup();
    if (!mounted || opened) return;
    _toast('没能打开加群页面，群号已复制');
  }

  /// 长按「联系我们」：复制群号，给出 1.1.9 的「群号已复制」提示。
  Future<void> _contactCopyGroup() async {
    await copyContactGroupNumber();
    if (!mounted) return;
    // 复制成功必须马上给反馈。SnackBar 默认排队，若上一条（例如点击加群
    // 的兜底提示）还在显示，「群号已复制」会被顶到几秒后才出现，用户会
    // 以为长按没反应。先清空队列再弹，保证提示立即可见。
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(content: Text('群号已复制'), duration: Duration(seconds: 2)),
      );
  }

  void _bindWidgetHeaderActions() {
    final header = LcbPageHeaderScope.of(context);
    header.setTitleAction(_toggleWidgetSearch);
    // 原版这里还有第二枚 ✓ 动作；本版组件仓库是占位，点它只给诚实说明。
    header.setExtraAction(
      icon: CupertinoIcons.checkmark_circle,
      action: () => _toast('组件仓库尚未接入，暂不能批量选择'),
    );
    header.setSecondAction(() => _newCustomPage());
  }

  void _toggleWidgetSearch() {
    setState(() => _widgetSearching = !_widgetSearching);
    if (_widgetSearching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _widgetSearchFocus.requestFocus();
      });
    }
  }

  void _newCustomPage({CustomPage? page}) {
    _editingPage = page;
    _pageEditorController.onSaved = () {
      if (mounted) _back();
    };
    _open(page == null ? '新页面' : '编辑页面');
  }

  Future<void> _importWidgetAddress(AppStore store) async {
    final address = await showRemoteDialog<String>(
      context: context,
      builder: (_) => const _WidgetAddressDialog(),
    );
    if (address == null || address.trim().isEmpty) return;
    try {
      final repo = await WidgetCenter.importAddress(store, address);
      _toast(repo == null ? '没有导入任何组件' : '已导入 ${repo.displayName}');
    } on FormatException catch (error) {
      _toast(error.message);
    } on Object catch (error) {
      _toast('导入组件仓库失败：$error');
    }
  }

  Future<void> _importWidgetFile(AppStore store) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '组件脚本', extensions: ['js', 'json', 'rex']),
      ],
    );
    if (file == null) return;
    try {
      final repo = await WidgetCenter.importAddress(store, file.path);
      _toast(repo == null ? '没有导入任何组件' : '已导入 ${repo.displayName}');
    } on FormatException catch (error) {
      _toast(error.message);
    } on Object catch (error) {
      _toast('导入组件仓库失败：$error');
    }
  }

  /// 界面语言弹窗：1.1.9「外观 → 语言」的七选一，标题照原版 Language / 语言。
  /// 与资料语言分开——这里只换 App 自己画的文案，不改资料请求参数。
  Future<void> _pickUiLanguage(AppStore store) async {
    // 1.1.9 crop_language_full.png 量的就是标准 558 单选弹框：
    // 白卡圆角16 / 右上24灰圆关闭 / 浅灰选项组 / 紫色勾选。直接复用共享组件，
    // 不再用自拼的 526 宽圆角22变体。
    final current = UiLocale.normalize(store.settings.uiLanguage);
    final picked = await showLcbChoiceDialog<String>(
      context: context,
      title: 'Language / 语言',
      options: [
        for (final option in UiLocale.options)
          (value: option.value, label: option.label, hint: null),
      ],
      isCurrent: (value) => value == current,
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(uiLanguage: UiLocale.normalize(picked)),
    );
  }

  /// 资料语言 / 地区子页。控制「简介、片名、分集名、演员和艺术字用哪种语言」，
  /// 搜索匹配仍按简体中文（原版明文）。
  List<Widget> _languageRows(AppStore store) => [
    _Group(
      rows: [
        _Row(
          icon: Icons.translate,
          color: LcbColors.sysBlue,
          title: '资料语言',
          value: DataLocale.labelOf(store.settings.language),
          onTap: () => _pickDataLocale(store),
        ),
      ],
    ),
    const _Note('简介、片名、分集名、演员和艺术字用哪种语言；搜索匹配仍按简体中文。'),
    const _Note('已切换，新打开的页面按新语言取资料。', topGap: 0),
  ];

  Future<void> _pickDataLocale(AppStore store) async {
    final picked = await _choose<String>('显示语言', [
      for (final option in DataLocale.options)
        (value: option.value, label: option.label, hint: null),
    ], isCurrent: (v) => v == DataLocale.normalize(store.settings.language));
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(language: DataLocale.normalize(picked)),
    );
    if (!mounted) return;
    _toast('已切换，新打开的页面按新语言取资料');
  }

  /// 字体与字号子页：照 1.1.9 单页排布——字号滑块、字形占位、字体列表。
  List<Widget> _fontRows(AppStore store) {
    final fonts = store.customFonts;
    return [
      const _GroupLabel('字号'),
      _Card(child: _FontScaleSlider(store: store)),
      const _Note('在系统字号的基础上整体放大或缩小，播放器等所有页面都会生效。'),
      const _GroupLabel('字形'),
      _Group(
        rows: [
          _Row(icon: Icons.text_fields, color: LcbColors.sysGray, title: '普通'),
          _Row(
            icon: Icons.format_bold,
            color: LcbColors.sysGray,
            title: '粗体',
            subtitle: '默认',
          ),
          _Row(
            icon: Icons.format_italic,
            color: LcbColors.sysGray,
            title: '斜体',
          ),
        ],
      ),
      const _Note('应用默认是粗体风格；选“普通”后标题、按钮等整体变细。斜体可与两种字重叠加。'),
      const _Note('字形切换在本版未接入，上面是原版选项占位，当前按内置样式显示。', topGap: 0),
      const _GroupLabel('字体'),
      _Group(
        rows: [
          _Row(
            icon: Icons.check_circle_outline,
            color: LcbColors.sysGreen,
            title: '系统默认',
            value: store.settings.customFontFamily.isEmpty ? '当前' : null,
            onTap: () => _useFont(store, ''),
          ),
          for (final font in fonts)
            _Row(
              icon: Icons.font_download,
              color: LcbColors.sysBlue,
              title: font.family,
              subtitle: CustomFonts().exists(font) ? null : '字体文件已丢失，长按删除',
              value: store.settings.customFontFamily == font.family
                  ? '当前'
                  : null,
              onTap: () => _useFont(store, font.family),
              onLongPress: () => _deleteFont(store, font),
            ),
          _Row(
            icon: Icons.add_circle,
            color: LcbColors.sysGreen,
            title: '导入字体文件',
            onTap: () => _importFont(store),
          ),
        ],
      ),
      const _Note(
        '点右上角 + 导入 .ttf / .otf / .ttc 字体文件，长按可删除。'
        '字体里没有的字（如部分中文）会用系统字体补上。字体只保存在本机，不进备份。',
      ),
    ];
  }

  Future<void> _useFont(AppStore store, String family) async {
    if (family.isEmpty) {
      await store.updateSettings(store.settings.copyWith(customFontFamily: ''));
      if (!mounted) return;
      _toast('已恢复系统字体');
      return;
    }
    final font = store.customFonts.firstWhere(
      (f) => f.family == family,
      orElse: () => throw const CustomFontException('字体文件已丢失，长按删除'),
    );
    try {
      await CustomFonts().load(font);
    } on CustomFontException catch (error) {
      if (!mounted) return;
      _toast(error.message);
      return;
    }
    await store.updateSettings(
      store.settings.copyWith(customFontFamily: family),
    );
  }

  /// 1.1.9「导入徽章包」：页头 + 打开原版形态的输入弹框。
  ///
  /// 原版会真的拉取 JSON 包；当前只有内置规则表，没有包模型与渲染链，所以
  /// 校验通过后只给诚实提示，不写进设置、不伪造已导入。
  Future<void> _importBadgePack() async {
    final url = await showBadgePackImportDialog(context: context);
    if (url == null || !mounted) return;
    _toast('徽章包导入尚未接入，链接未保存');
  }

  Future<void> _importFont(AppStore store) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '字体', extensions: CustomFonts.extensions),
      ],
    );
    if (file == null) return;
    try {
      final font = await CustomFonts().importFile(file.path);
      await store.addCustomFont(font);
      await _useFont(store, font.family);
      if (!mounted) return;
      _toast('已导入字体 ${font.family}');
    } on CustomFontException catch (error) {
      if (!mounted) return;
      _toast(error.message);
    }
  }

  Future<void> _deleteFont(AppStore store, CustomFont font) async {
    await CustomFonts().remove(font);
    await store.removeCustomFont(font);
    if (store.settings.customFontFamily == font.family) {
      await store.updateSettings(store.settings.copyWith(customFontFamily: ''));
    }
    if (!mounted) return;
    _toast('删除字体“${font.family}”');
  }

  /// 外观页按 1.1.9 的 11 项同序落地。占位项的真实边界写在各自子页说明与
  /// parity.md 里，不在页面底部加用户可见的“未接入”说明——原版没有这句话。
  List<Widget> _appearanceRows(AppStore store) => [
    _Group(
      rows: [
        _Row(
          icon: Icons.contrast,
          color: LcbColors.sysIndigo,
          title: '外观模式',
          value: switch (store.settings.themeMode) {
            'light' => '浅色',
            'dark' => '深色',
            _ => '自动',
          },
          onTap: () => _pickAppearanceMode(store),
        ),
        _Row(
          icon: Icons.water_drop_outlined,
          color: LcbColors.sysBlue,
          title: '强调色',
          valueDot: LcbColors.primary,
          onTap: () => _pickAccentColor(store),
        ),
        if (!lcbIsMobilePlatform)
          _Row(
            icon: Icons.image_outlined,
            color: LcbColors.sysGreen,
            title: '自定义背景',
            value: '未设置',
            onTap: () => _open('自定义背景'),
          ),
        _Row(
          icon: Icons.translate,
          color: LcbColors.sysBlue,
          title: '语言',
          value: UiLocale.labelOf(store.settings.uiLanguage),
          onTap: () => _pickUiLanguage(store),
        ),
        _Row(
          icon: Icons.text_fields,
          color: LcbColors.sysGray,
          title: '字体与字号',
          onTap: () => _open('字体与字号'),
        ),
        _Row(
          icon: Icons.accessible,
          color: LcbColors.sysOrange,
          title: '轮椅加载动画',
          subtitle: '首页加载时显示轮椅动图，关掉改用普通转圈',
          toggle: true,
          toggleValue: store.settings.wheelchairLoading,
          onToggle: (v) => store.updateSettings(
            store.settings.copyWith(wheelchairLoading: v),
          ),
        ),
        _Row(
          icon: Icons.palette_outlined,
          color: LcbColors.sysPurple,
          title: '自适应颜色',
          subtitle: '首页配色跟随顶部推荐封面的主色',
          toggle: true,
          toggleValue: store.settings.adaptiveColor,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(adaptiveColor: v)),
        ),
        _Row(
          icon: Icons.blur_on,
          color: LcbColors.sysTeal,
          title: '液态玻璃',
          subtitle: '播放页底栏、浮层与悬浮按钮使用背景模糊',
          toggle: true,
          toggleValue: store.settings.liquidGlass,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(liquidGlass: v)),
        ),
        _Row(
          icon: Icons.account_circle_outlined,
          color: LcbColors.sysGreen,
          title: '我的界面',
          subtitle: '调整收藏、追剧、历史的显示顺序',
          onTap: () => _open('我的界面'),
        ),
        _Row(
          icon: Icons.tv,
          color: LcbColors.sysBlue,
          title: '电视模式',
          subtitle: '顶部导航、遥控器方向键操作；盒子没被识别成电视时手动开启',
          value: switch (store.settings.tvMode) {
            'on' => '开启',
            'off' => '关闭',
            _ => '自动（非电视）',
          },
          onTap: () => _pickTvMode(store),
        ),
        _Row(
          icon: Icons.auto_fix_high_outlined,
          color: LcbColors.sysPurple,
          title: '隐藏状态栏',
          subtitle: '让首页封面延伸到屏幕顶端',
          toggle: true,
          toggleValue: store.settings.hideStatusBar,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(hideStatusBar: v)),
        ),
      ],
    ),
  ];

  /// 1.1.9「首页布局」是弹框，不是子页：三行开关同框显示，标题右上 ×。
  /// 三个开关本来就是真开关（控制首页顶栏三个入口），这里只换形态不换语义。
  Future<void> _showHomeLayoutDialog(AppStore store) async {
    void flip(String key) {
      final s = store.settings;
      store.updateSettings(switch (key) {
        'homeCategoryButton' => s.copyWith(
          homeCategoryButton: !s.homeCategoryButton,
        ),
        'homeSourceButton' => s.copyWith(homeSourceButton: !s.homeSourceButton),
        _ => s.copyWith(homePlatformButton: !s.homePlatformButton),
      });
    }

    bool valueOf(String key) {
      final s = store.settings;
      return switch (key) {
        'homeCategoryButton' => s.homeCategoryButton,
        'homeSourceButton' => s.homeSourceButton,
        _ => s.homePlatformButton,
      };
    }

    // 1.1.9 原版逐像素量取（1360×860 窗口）：白卡 558 宽；浅灰选项组 526 宽、
    // #F6F6F8、圆角 16、外壳左右各留 16；三行各 68.5 高（14 半粗标题 + 12 灰
    // 副标题）；两道分隔线 #EDEDF0、缩进 66/16。之前是 480 宽裸 ListTile，
    // 无分组无分隔线，和 1.1.9 其它白色弹框不是一套语言。
    const rows = [
      ('homeCategoryButton', '右下角分类按钮', '隐藏后长按搜索按钮打开分类'),
      ('homeSourceButton', '左上角资源按钮', '选择当前资源'),
      ('homePlatformButton', '顶部平台按钮', '隐藏后可从资源弹窗切换平台'),
    ];
    await showRemoteDialog<void>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (_) => LcbDialogShell(
        shellKey: const ValueKey('home-layout-dialog-shell'),
        title: '首页布局',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: LcbDialogShell.titleGap),
            ClipRRect(
              borderRadius: BorderRadius.circular(LcbRadius.sheet),
              child: Container(
                key: const ValueKey('home-layout-dialog-group'),
                color: LcbColors.dialogGroup,
                child: ListenableBuilder(
                  listenable: store,
                  builder: (context, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < rows.length; i++) ...[
                        SizedBox(
                          height: 68.5,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 18, right: 16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        rows[i].$2,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: LcbType.title,
                                          fontWeight: FontWeight.w600,
                                          color: LcbColors.dialogTitle,
                                        ),
                                      ),
                                      // ignore: prefer_const_constructors
                                      SizedBox(height: 2),
                                      Text(
                                        rows[i].$3,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: LcbType.caption,
                                          height: 1.3,
                                          color: LcbColors.quietLabel,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ClickGestureDetector(
                                  key: ValueKey('home-layout-${rows[i].$1}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => flip(rows[i].$1),
                                  child: _Switch(value: valueOf(rows[i].$1)),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (i != rows.length - 1)
                          Divider(
                            key: ValueKey('home-layout-dialog-divider-$i'),
                            height: 1,
                            thickness: 1,
                            indent: 66,
                            endIndent: 16,
                            color: LcbColors.dialogDivider,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1.1.9「导航栏」子页：顶部说明居中，底栏行为是弹框，下面四行入口各自一卡，
  /// 每行是开关 + 真拖拽把手。拖动改 AppSettings.navOrder，直接作用到抽屉与底栏；
  /// 关掉开关的入口会从抽屉/底栏消失。设置入口按原版说明不能隐藏：开关是选中
  /// 且禁用（原版截图是紫色开态 + 把手仍可拖），始终显示在导航栏。
  List<Widget> _navBarRows(AppStore store) {
    final s = store.settings;
    String behaviorLabel(String value) => switch (value) {
      'fold' => '滚动折叠',
      'hide' => '滚动隐藏',
      _ => '始终显示',
    };
    // 1.1.9 原版图标逐字对照：媒体=播放方块、我的=实心爱心、资源=档案盒、
    // 设置=实心齿轮。资源之前误用文件夹、设置误用 Cupertino 细线齿轮。
    const entryIcons = <int, IconData>{
      lcbNavEntryMedia: CupertinoIcons.play_rectangle_fill,
      lcbNavEntryMine: CupertinoIcons.heart_fill,
      lcbNavEntrySource: CupertinoIcons.archivebox_fill,
      lcbNavEntrySettings: Icons.settings,
    };
    const entryTitles = <int, String>{
      lcbNavEntryMedia: '媒体',
      lcbNavEntryMine: '我的',
      lcbNavEntrySource: '资源',
      lcbNavEntrySettings: '设置',
    };

    return [
      const _Note(
        '拖动右侧的把手调整顺序，关掉开关的入口不会出现在导航栏里，但仍可从“设置”进入。“设置”入口不能隐藏。',
        centered: true,
        topGap: 0,
      ),
      const SizedBox(height: 12),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.rectangle_on_rectangle,
            color: LcbColors.sysGray,
            title: '底栏行为',
            subtitle: '页面往下滑时折叠或隐藏底栏，往回滑、回到顶部或点一下折叠按钮就展开',
            plainIcon: true,
            value: behaviorLabel(s.navBehavior),
            onTap: () => _pickNavBehavior(store),
          ),
        ],
      ),
      const SizedBox(height: 12),
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        padding: EdgeInsets.zero,
        itemCount: store.navOrder.length,
        // onReorderItem already accounts for the removed row, so pass the
        // index pair straight through to the store's permutation guard.
        onReorderItem: store.reorderNavEntry,
        itemBuilder: (_, i) {
          final id = store.navOrder[i];
          final isSettings = id == lcbNavEntrySettings;
          // 1.1.9 四个入口行「各自一卡」，卡间留 12px，不能被并成一张卡。
          return Padding(
            key: ValueKey('nav-entry-$id'),
            padding: const EdgeInsets.only(bottom: 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: LcbColors.card,
                borderRadius: BorderRadius.circular(LcbRadius.panel),
              ),
              child: _Row(
                icon: entryIcons[id] ?? CupertinoIcons.square_grid_2x2,
                color: LcbColors.sysGray,
                title: entryTitles[id] ?? '入口',
                plainIcon: true,
                toggle: true,
                // 设置行：原版是「选中 + 禁用」（入口不能隐藏，默认已启用）。
                // navEntryEnabled(3) 无 hide key 恒为 true，正好如实反映开态；
                // readOnly 让它不可点，关不掉也开得起来。
                toggleValue: store.navEntryEnabled(id),
                readOnly: isSettings,
                onToggle: isSettings
                    ? null
                    : (v) => store.setNavEntryEnabled(id, v),
                trailingWidget: ReorderableDragStartListener(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.menu,
                      size: 17,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ];
  }

  /// 1.1.9「底栏行为」弹框三选项，当前值打勾。滚动折叠/隐藏尚未接入底栏，
  /// 这里保存选择并在切换后诚实说明，不伪造已经生效的行为。
  Future<void> _pickNavBehavior(AppStore store) async {
    final picked = await _choose<String>(
      '底栏行为',
      [
        (value: 'always', label: '始终显示', hint: null),
        (value: 'fold', label: '滚动折叠（上滑时收成一个按钮，搜索保留）', hint: null),
        (value: 'hide', label: '滚动隐藏（上滑时整个底栏藏起来）', hint: null),
      ],
      isCurrent: (v) => v == store.settings.navBehavior,
      contentWidth: 480,
    );
    if (picked == null) return;
    await store.updateSettings(store.settings.copyWith(navBehavior: picked));
    if (!mounted) return;
    _toast('已记录底栏行为（滚动折叠/隐藏尚未接入）');
  }

  /// 1.1.9「组件」页：四个内置仓库先按原版摆行占位，两个导入入口与新建页面
  /// 各自用原版形态。组件仓库本版没有实现，点行只给诚实说明，不做假详情。
  List<Widget> _widgetRows(AppStore store) {
    final query = _widgetQuery.text.trim().toLowerCase();
    final repos = _builtinWidgetCatalogue.where(
      (repo) =>
          query.isEmpty ||
          repo.title.toLowerCase().contains(query) ||
          repo.id.toLowerCase().contains(query),
    );
    return [
      if (_widgetSearching)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
          child: TextField(
            controller: _widgetQuery,
            focusNode: _widgetSearchFocus,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: '搜索内置组件仓库',
              prefixIcon: Icon(Icons.search, size: 16),
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
      const _GroupLabel('组件仓库'),
      _Group(
        rows: [
          for (final repo in repos)
            _Row(
              icon: CupertinoIcons.cube_fill,
              color: LcbColors.sysIndigo,
              title: repo.title,
              subtitle: 'v${repo.version} · ${repo.sources} 个数据源 · 内置',
              squareIcon: true,
              onTap: () => _toast('组件仓库尚未接入，暂不能查看内部数据源'),
            ),
        ],
      ),
      if (repos.isEmpty) const _Note('没有匹配的组件仓库'),
      const SizedBox(height: 18),
      const _GroupLabel('导入'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.link,
            color: LcbColors.sysBlue,
            title: '从地址导入',
            onTap: () => _importWidgetAddress(store),
          ),
          _Row(
            icon: CupertinoIcons.doc,
            color: LcbColors.sysGreen,
            title: '从本地文件导入',
            onTap: () => _importWidgetFile(store),
          ),
        ],
      ),
      const _Note(
        '兼容 CapyPlayer / Forward 组件（WidgetMetadata + 数据源函数）。'
        '组件运行在沙箱里，但仍能访问网络，请只安装可信来源的组件。',
      ),
      const SizedBox(height: 18),
      const _GroupLabel('自定义页面'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.add,
            color: LcbColors.sysRed,
            title: '新建页面',
            onTap: () => _newCustomPage(),
          ),
        ],
      ),
      const _Note('页面由一个个组件区域组成，在首页左上角换源弹窗的“自定义组件”分组里切换。'),
    ];
  }

  /// 1.1.9「首页与导航」五个设置项，顺序、文案与右侧形态逐行对齐截图。
  List<Widget> _homeNavRows(AppStore store) => [
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.list_bullet,
          color: LcbColors.sysOrange,
          title: '导航栏',
          subtitle: '入口排序、显示哪些、底栏行为',
          value: '4 个入口',
          onTap: () => _open('导航栏'),
        ),
        _Row(
          icon: CupertinoIcons.rectangle_grid_2x2,
          color: LcbColors.sysBlue,
          title: '首页布局',
          subtitle: '设置分类、资源和平台入口',
          onTap: () => _showHomeLayoutDialog(store),
        ),
        _Row(
          icon: CupertinoIcons.textformat_size,
          color: LcbColors.sysTeal,
          title: '首页平台字数限制',
          subtitle: '首页顶部中间按钮最多显示的文本数',
          value: '${store.settings.platformNameLimit} 字',
          onTap: () => _setPlatformNameLimit(store),
        ),
        _Row(
          icon: CupertinoIcons.photo_fill_on_rectangle_fill,
          color: LcbColors.sysGreen,
          title: '首页轮播海报',
          subtitle: '关闭后首页直接展示内容分区',
          toggle: true,
          toggleValue: store.settings.homeBannerEnabled,
          onToggle: (v) => store.updateSettings(
            store.settings.copyWith(homeBannerEnabled: v),
          ),
        ),
        _Row(
          icon: CupertinoIcons.square_on_square,
          color: LcbColors.sysPurple,
          title: '第二媒体界面',
          subtitle: '按住底栏“媒体”往上滑动切换，或在首页往右滑',
          toggle: true,
          toggleValue: store.settings.secondHome,
          onToggle: (v) async {
            await store.updateSettings(store.settings.copyWith(secondHome: v));
            if (!mounted) return;
            _toast(v ? '第二媒体界面已开启（切换入口尚未接入）' : '第二媒体界面已关闭');
          },
        ),
      ],
    ),
  ];

  /// 集名与标题净化（对齐 1.1.9「集名与标题净化」子页）。
  /// 只改显示，不影响播放和续播；没配置大模型时用本地规则，AI 出错也退回本地规则。
  List<Widget> _titleCleanRows(AppStore store) {
    final s = store.settings;
    return [
      const _Note(
        '网盘资源常把剧名写乱来躲审核（生活%大 炸1季12）。'
        '配置了大模型用 AI 整理；没配置时按本地规则整理（去掉插进去的符号、'
        '清晰度编码标签，认出季集号），AI 出错时也退回本地规则。'
        '只改显示，不影响播放和续播。',
        topGap: 0,
      ),
      const _GroupLabel('开关'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.wand_stars,
            color: LcbColors.sysIndigo,
            title: '集名乱时自动整理',
            subtitle: '开启后按下面的作用面净化显示',
            toggle: true,
            toggleValue: s.titleCleanEnabled,
            onToggle: (v) =>
                store.updateSettings(s.copyWith(titleCleanEnabled: v)),
          ),
          _Row(
            icon: CupertinoIcons.list_bullet,
            color: LcbColors.sysBlue,
            title: '详情页集名净化',
            subtitle: '选集列表显示整理后的集名',
            toggle: true,
            toggleValue: s.titleCleanDetail,
            onToggle: (v) =>
                store.updateSettings(s.copyWith(titleCleanDetail: v)),
          ),
          _Row(
            icon: CupertinoIcons.search,
            color: LcbColors.sysGreen,
            title: '搜索结果标题净化',
            subtitle: '搜索列表显示整理后的标题',
            toggle: true,
            toggleValue: s.titleCleanSearch,
            onToggle: (v) =>
                store.updateSettings(s.copyWith(titleCleanSearch: v)),
          ),
          _Row(
            icon: CupertinoIcons.number,
            color: LcbColors.sysTeal,
            title: '只要集数（第12集）',
            subtitle: '不显示片名与季号，只留集数',
            toggle: true,
            toggleValue: s.titleCleanOnlyNumber,
            onToggle: (v) =>
                store.updateSettings(s.copyWith(titleCleanOnlyNumber: v)),
          ),
          _Row(
            icon: CupertinoIcons.sparkles,
            color: LcbColors.sysPurple,
            title: '使用 AI 整理',
            subtitle: s.aiApiKey.trim().isEmpty
                ? '没有配置大模型，当前按本地规则整理'
                : '把集名与标题发给已配置的大模型整理，费用按服务商计价',
            toggle: true,
            toggleValue: s.titleCleanUseAi,
            onToggle: (v) =>
                store.updateSettings(s.copyWith(titleCleanUseAi: v)),
          ),
        ],
      ),
      const _Note('集名里没有集号时按列表顺序对应；整理过的集名、搜索结果标题会在下次打开时重新整理。'),
    ];
  }

  /// 1.1.9「搜索与输入」三个设置项，顺序、文案、右侧值与弹框形态逐行对齐
  /// 原版：平台列表布局 / 聚合搜索各一个单选弹框，遥控器键盘三选一，但应用内
  /// 自绘键盘本版未接入，选非关闭项给诚实说明不造假开关。
  List<Widget> _searchInputRows(AppStore store) => [
    const _GroupLabel('搜索'),
    _Group(
      rows: [
        if (!lcbIsMobilePlatform)
          _Row(
            icon: CupertinoIcons.rectangle_grid_2x2,
            color: LcbColors.sysBlue,
            title: '平台列表布局',
            subtitle: '搜索结果按平台分组时的展示方式',
            value: store.settings.platformListLayout == 'preset2'
                ? '顶部横排'
                : '左侧竖排',
            onTap: () => _pickPlatformLayout(store),
          ),
        _Row(
          icon: CupertinoIcons.square_stack_3d_down_right,
          color: LcbColors.sysGreen,
          title: '聚合搜索',
          subtitle: '当前资源是所选类型时，同时搜索该类型的全部资源',
          value: switch (store.settings.aggregateSearchMode) {
            'emby' => 'Emby',
            'tvbox' => 'TVBox / Py',
            _ => '关闭',
          },
          onTap: () => _pickAggregateSearch(store),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _GroupLabel('输入'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.keyboard,
          color: LcbColors.sysIndigo,
          title: '遥控器键盘',
          subtitle:
              '开启后，点输入框会弹出应用自带的键盘，用遥控器方向键选键输入，'
              '支持拼音打中文。全键盘：字母直接拼音（全拼或首字母）；'
              '九宫格：按字母所在的数字键拼音，也能用遥控器上的数字键。'
              '适合电视上系统输入法不好用的情况。',
          value: '关闭',
          onTap: _pickRemoteKeyboard,
        ),
      ],
    ),
  ];

  /// 平台列表布局：顶部横排 / 左侧竖排，当前值打勾。
  Future<void> _pickPlatformLayout(AppStore store) async {
    final picked = await _choose<String>('平台列表布局', [
      (value: 'preset2', label: '顶部横排', hint: null),
      (value: 'single', label: '左侧竖排', hint: null),
    ], isCurrent: (v) => v == store.settings.platformListLayout);
    if (picked == null || !mounted) return;
    await store.updateSettings(
      store.settings.copyWith(platformListLayout: picked),
    );
  }

  /// 聚合搜索：关闭 / Emby / TVBox-Py 三选一，关闭就是弹框右上角 × 取消。
  Future<void> _pickAggregateSearch(AppStore store) async {
    final picked = await _choose<String>(
      '聚合搜索',
      [
        (value: 'emby', label: 'Emby', hint: '当前资源是 Emby 时，同时搜索全部 Emby 服务器'),
        (
          value: 'tvbox',
          label: 'TVBox / Py',
          hint: '当前资源是 TVBox/Py 时，同时搜索全部 TVBox/Py 资源',
        ),
      ],
      isCurrent: (v) => v == store.settings.aggregateSearchMode,
      contentWidth: 420,
      footer:
          '只聚合与当前资源同一类的资源：当前是 Emby 就搜全部 Emby，'
          '当前是 TVBox/Py 就搜全部 TVBox/Py。',
    );
    if (picked == null || !mounted) return;
    await store.updateSettings(
      store.settings.copyWith(aggregateSearchMode: picked),
    );
  }

  /// 遥控器键盘：三选一形态对齐原版。应用内自绘键盘本版未接入，选非关闭项
  /// 只给诚实说明，不写进设置、不摆一个点了没反应的假值。
  Future<void> _pickRemoteKeyboard() async {
    final picked = await _choose<String>(
      '遥控器键盘',
      [
        (value: 'off', label: '关闭（用系统输入法）', hint: null),
        (value: 'full', label: '全键盘', hint: null),
        (value: 'nine', label: '九宫格', hint: null),
      ],
      isCurrent: (v) => v == 'off',
      contentWidth: 380,
    );
    if (picked == null || picked == 'off' || !mounted) return;
    _toast(
      '应用内遥控器键盘（${picked == 'full' ? '全键盘' : '九宫格'}）尚未接入，'
      '当前仍用系统输入法',
    );
  }

  /// 1.1.9 默认解码弹框：标题「默认解码方式」，硬件解码 / 软件解码二选一。
  Future<void> _pickDecoder(AppStore store) async {
    final picked = await _choose<String>('默认解码方式', [
      (value: 'hardware', label: '硬件解码', hint: null),
      (value: 'software', label: '软件解码', hint: null),
    ], isCurrent: (v) => v == store.settings.decoderMode);
    if (picked == null || picked == store.settings.decoderMode) return;
    await store.updateSettings(store.settings.copyWith(decoderMode: picked));
  }

  /// 1.1.9 播放页按钮样式弹框：文字 / 图标二选一。
  Future<void> _pickButtonStyle(AppStore store) async {
    final picked = await _choose<String>('播放页按钮样式', [
      (value: 'text', label: '文字', hint: null),
      (value: 'icon', label: '图标', hint: null),
    ], isCurrent: (v) => v == store.settings.playerButtons);
    if (picked == null || picked == store.settings.playerButtons) return;
    await store.updateSettings(store.settings.copyWith(playerButtons: picked));
  }

  /// 1.1.9 长按倍速弹框：整条滑块 + 五档刻度 + 底部说明，无确认按钮。
  /// 刻度 0.25x/1x/2x/3x/10x 在轨道上等距，值按段内线性插值。
  static const _longRateStops = [0.25, 1.0, 2.0, 3.0, 10.0];

  double _longRateAt(int stop) =>
      _longRateStops[stop.clamp(0, _longRateStops.length - 1)];

  Future<void> _pickLongPressRate(AppStore store) async {
    final current = store.settings.longPressRate;
    var stop = 0;
    for (var i = 1; i < _longRateStops.length; i++) {
      if ((current - _longRateAt(i)).abs() <
          (current - _longRateAt(stop)).abs()) {
        stop = i;
      }
    }
    final picked = await showLcbSliderDialog(
      context: context,
      title: '长按倍速',
      initialValue: stop.toDouble(),
      min: 0,
      max: (_longRateStops.length - 1).toDouble(),
      divisions: _longRateStops.length - 1,
      valueLabel: (v) => _formatRate(_longRateAt(v.round())),
      ticks: [
        for (var i = 0; i < _longRateStops.length; i++)
          (
            fraction: i / (_longRateStops.length - 1),
            label: _formatRate(_longRateAt(i)),
          ),
      ],
      footer: '拖动滑块设置。3x 以内调得细，往右是 3x 到 10x。',
    );
    if (picked == null) return;
    final rate = _longRateAt(picked.round());
    await store.updateSettings(store.settings.copyWith(longPressRate: rate));
  }

  /// 1.1.9「打开视频时优先选用的字幕」八选一，写回我们真实的字幕轨偏好；
  /// 「优先外挂」不是原版项，仍留在「字幕」子页的独立开关里。
  Future<void> _pickSubtitlePriority(AppStore store) async {
    final picked = await _choose<String>('打开视频时优先选用的字幕', [
      (value: 'follow', label: '跟随片源', hint: null),
      (value: 'zh-hans', label: '简体中文', hint: null),
      (value: 'zh-hant', label: '繁體中文', hint: null),
      (value: 'zh', label: '中文（简繁皆可）', hint: null),
      (value: 'en', label: 'English', hint: null),
      (value: 'ja', label: '日本語', hint: null),
      (value: 'ko', label: '한국어', hint: null),
      (value: 'off', label: '关闭字幕', hint: null),
    ], isCurrent: (v) => v == store.settings.subtitlePref);
    if (picked == null) return;
    await store.updateSettings(store.settings.copyWith(subtitlePref: picked));
  }

  /// 1.1.9 预载时长上限弹框：居中大字 + 1..100 短滑块 + 紫色「完成」。
  Future<void> _pickPreloadMinutes(AppStore store) async {
    final picked = await showLcbSliderDialog(
      context: context,
      title: '预载时长上限',
      initialValue: store.settings.preloadMaxMinutes.clamp(1, 100).toDouble(),
      min: 1,
      max: 100,
      divisions: 99,
      valueLabel: (v) => '${v.round()} 分钟',
      ticks: const [
        (fraction: 0, label: '1 分钟'),
        (fraction: 1, label: '100 分钟'),
      ],
      confirmLabel: '完成',
      stretchSlider: false,
      centeredValue: true,
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(preloadMaxMinutes: picked.round()),
    );
  }

  /// 1.1.9 电脑快捷键捕获弹框：老板键必须带 Ctrl / Alt / Win 防误触；
  /// 摸鱼小窗可以是单键，也可以带 Ctrl / Alt / Shift。
  Future<void> _captureKey(AppStore store, {required bool boss}) async {
    final picked = await showLcbKeyCaptureDialog(
      context: context,
      title: boss ? '设置老板键' : '设置摸鱼小窗快捷键',
      hint: boss
          ? '要带 Ctrl、Alt 或 Win 中的一个，例如 Ctrl + Alt + H。按 Esc 取消'
          : '可以是单个键，也可以带 Ctrl / Alt / Shift。按 Esc 取消',
      requireModifier: boss,
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(
        bossKey: boss ? picked.storage : store.settings.bossKey,
        miniWindowKey: boss ? store.settings.miniWindowKey : picked.storage,
      ),
    );
    if (!mounted) return;
    _toast('${boss ? '老板键' : '摸鱼小窗快捷键'}已设为 ${picked.label}');
  }

  /// 1.1.9 播放手势位置：左侧音量·右侧亮度 / 左侧亮度·右侧音量。
  Future<void> _pickGesturePosition(AppStore store) async {
    final picked = await _choose<String>('播放手势位置', [
      (value: 'volumeLeft', label: '左侧音量 · 右侧亮度', hint: null),
      (value: 'brightnessLeft', label: '左侧亮度 · 右侧音量', hint: null),
    ], isCurrent: (v) => v == store.settings.gesturePosition);
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(gesturePosition: picked),
    );
  }

  /// 跳过片头的总开关说明：时长没设时，开关打开也不会跳。
  String _skipRuleHint(AppStore store) {
    if (!store.settings.skipIntroOutro) return '已关闭';
    final intro = store.settings.introSkipMs;
    final outro = store.settings.outroSkipMs;
    if (intro <= 0 && outro <= 0) return '开关已开，但还没设时长，暂时不会跳';
    return '按下面设置的秒数自动跳过';
  }

  String _skipLabel(int ms) => ms <= 0 ? '未设置' : '${ms ~/ 1000} 秒';

  /// 设置片头/片尾时长。0 表示清除，和播放页「本剧设置」的语义一致。
  /// 总开关关闭时时长不可设置，打开对应弹框的入口也一并禁用。
  Future<void> _editSkip(AppStore store, {required bool intro}) async {
    if (!store.settings.skipIntroOutro) return;
    final currentMs = intro
        ? store.settings.introSkipMs
        : store.settings.outroSkipMs;
    // 与原弹框一致：留空/填 0 表示不跳，超过十五分钟按误触钳到 900 秒。
    final seconds = await showLcbNumberInputDialog(
      context: context,
      title: intro ? '片头时长' : '片尾时长',
      hint: intro ? '每集开头跳过多少秒' : '离结尾多少秒算看完',
      initialValue: currentMs > 0 ? currentMs ~/ 1000 : null,
      min: 0,
      max: 900,
      maxLength: 3,
      suffix: '秒',
      presets: const [30, 60, 90, 120, 180, 240],
      showClear: true,
      note:
          '留空或填 0 表示不跳；最长 900 秒。超过片长四成的设置不会生效，'
          '以免把正片当成片头跳掉。',
    );
    if (seconds == null) return;
    await store.updateSettings(
      intro
          ? store.settings.copyWith(introSkipMs: seconds * 1000)
          : store.settings.copyWith(outroSkipMs: seconds * 1000),
    );
    if (!mounted) return;
    final what = intro ? '片头' : '片尾';
    _toast(seconds == 0 ? '已清除$what时长' : '$what已设为 $seconds 秒');
  }

  /// 「上下滑动换集」：打开时按用户上次对双指的上次偏好联动（默认打开）；
  /// 关闭时联动关闭双指，双指行随之禁用，但保留用户偏好，下次打开时沿用。
  void _toggleVerticalEpisodeSwitch(AppStore store, bool value) {
    final s = store.settings;
    store.updateSettings(
      s.copyWith(
        verticalEpisodeSwitch: value,
        twoFingerEpisodeSwitch: value
            ? s.twoFingerEpisodeSwitchPreferred
            : false,
      ),
    );
  }

  /// 「双指滑动换集」：只能在上下滑动换集开启时操作；手动切换同时记下
  /// 偏好，决定下次打开上下滑动换集时是否联动打开它。
  void _toggleTwoFingerEpisodeSwitch(AppStore store, bool value) {
    if (!store.settings.verticalEpisodeSwitch) return;
    store.updateSettings(
      store.settings.copyWith(
        twoFingerEpisodeSwitch: value,
        twoFingerEpisodeSwitchPreferred: value,
      ),
    );
  }

  /// 1.1.9「播放」主界面（三张原版截图逐行对齐）：播放内核 / 播放设置 /
  /// 电脑快捷键。凡本版有真实设置或能力的行接真值；尚未接入的按原版摆出
  /// 设置项并给诚实说明；我们自己的真功能行收进末尾「更多」，不丢入口。
  List<Widget> _playbackRows(AppStore store) => [
    const _GroupLabel('播放内核'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.play_rectangle_fill,
          color: LcbColors.sysGreen,
          title: '默认内核',
          value: 'MPV',
          onTap: _showKernelDialog,
        ),
        _Row(
          icon: CupertinoIcons.person_crop_square_fill,
          color: LcbColors.sysPurple,
          title: '默认解码',
          value: store.settings.decoderMode == 'software' ? '软件解码' : '硬件解码',
          onTap: () => _pickDecoder(store),
        ),
        _Row(
          icon: CupertinoIcons.slider_horizontal_3,
          color: LcbColors.sysBlue,
          title: '内核设置',
          subtitle: '各内核的缓冲、磁盘缓存、渲染器、播放日志',
          onTap: () => _open('内核设置'),
        ),
        _Row(
          icon: CupertinoIcons.arrow_2_squarepath,
          color: LcbColors.sysOrange,
          title: '播放失败自动切换内核',
          subtitle: '打不开时换其他内核重试，下一集仍用默认内核',
          toggle: true,
          toggleValue: false,
          onToggle: (_) => _toast('当前只有 MPV 一个内核，切换内核尚未接入'),
        ),
        _Row(
          icon: CupertinoIcons.arrow_right_arrow_left,
          color: LcbColors.sysGreen,
          title: '播放失败自动换线路',
          subtitle: '影视打不开时自动换一条线路重试，线路都试过就停在提示上',
          toggle: true,
          toggleValue: store.settings.autoSwitchSource,
          onToggle: (v) => store.updateSettings(
            store.settings.copyWith(autoSwitchSource: v),
          ),
        ),
        _Row(
          icon: CupertinoIcons.scissors,
          color: LcbColors.sysRed,
          title: '去除 m3u8 插播广告',
          subtitle: '点播的 m3u8 里插播别的片段（如赌场广告）时自动去掉，去掉了正片可以关掉',
          toggle: true,
          toggleValue: store.settings.m3u8AdFilter,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(m3u8AdFilter: v)),
        ),
        _Row(
          icon: Icons.swap_horiz,
          color: LcbColors.sysPurple,
          title: '播放页按钮样式',
          subtitle: '倍速、字幕、弹幕、内核这些操作按钮显示文字还是图标',
          value: store.settings.playerButtons == 'icon' ? '图标' : '文字',
          onTap: () => _pickButtonStyle(store),
        ),
        _Row(
          icon: CupertinoIcons.rectangle_grid_1x2,
          color: LcbColors.sysTeal,
          title: '播放页按钮布局',
          subtitle: '自己排按钮的顺序，决定放顶上、放底下还是不显示',
          onTap: () => _open('播放页按钮布局'),
        ),
        _Row(
          icon: CupertinoIcons.globe,
          color: LcbColors.sysBlue,
          title: '浏览器 UA',
          subtitle: '默认（各内核自带）。有的源要求特定浏览器标识才给视频时再填',
          onTap: () => _setBrowserUA(store),
        ),
        _Row(
          icon: CupertinoIcons.play_circle,
          color: LcbColors.sysGreen,
          title: '后台播放',
          subtitle: '回到桌面或切到其他应用后继续播放，可在通知栏控制',
          toggle: true,
          toggleValue: store.settings.backgroundPlay,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(backgroundPlay: v)),
        ),
        if (!lcbIsMobilePlatform)
          _Row(
            icon: CupertinoIcons.settings,
            color: LcbColors.sysBlue,
            title: '视频走系统代理',
            subtitle: '系统没有开代理',
            toggle: true,
            toggleValue: store.settings.inheritSystemProxy,
            onToggle: (v) => store.updateSettings(
              store.settings.copyWith(inheritSystemProxy: v),
            ),
          ),
      ],
    ),
    const _Note(
      '每次打开视频、换集都从默认内核开始。播放页临时选的内核只对当前播放有效；'
      '自动切换只在打开失败时按 MPV → ExoPlayer → MDK 依次尝试这一集。',
    ),
    const SizedBox(height: 23),
    const _GroupLabel('播放设置'),
    _Group(
      rows: [
        _Row(
          icon: Icons.swipe,
          color: LcbColors.sysPurple,
          title: '播放手势位置',
          subtitle: '上下滑动调整音量和屏幕亮度',
          value: store.settings.gesturePosition == 'brightnessLeft'
              ? '左侧亮度 · 右侧音量'
              : '左侧音量 · 右侧亮度',
          onTap: () => _pickGesturePosition(store),
        ),
        _Row(
          key: const Key('lcb_row_vertical_episode_switch'),
          icon: CupertinoIcons.arrow_up_arrow_down,
          color: LcbColors.sysGreen,
          title: '上下滑动换集',
          subtitle: '画面中央上滑下一集、下滑上一集',
          toggle: true,
          toggleValue: store.settings.verticalEpisodeSwitch,
          onToggle: (v) => _toggleVerticalEpisodeSwitch(store, v),
        ),
        _Row(
          key: const Key('lcb_row_two_finger_episode_switch'),
          icon: CupertinoIcons.arrow_left_right,
          color: LcbColors.sysOrange,
          title: '双指滑动换集',
          subtitle: '防止误触，开启后单指只保留播放手势',
          toggle: true,
          enabled: store.settings.verticalEpisodeSwitch,
          toggleValue:
              store.settings.verticalEpisodeSwitch &&
              store.settings.twoFingerEpisodeSwitch,
          onToggle: (v) => _toggleTwoFingerEpisodeSwitch(store, v),
        ),
        _Row(
          icon: CupertinoIcons.chat_bubble_2,
          color: LcbColors.sysTeal,
          title: '弹幕源',
          value: store.settings.danmakuSources.isEmpty
              ? '未配置'
              : '${store.settings.danmakuSources.length} 个',
          onTap: () => _open('弹幕源'),
        ),
        _Row(
          icon: CupertinoIcons.chat_bubble_2_fill,
          color: LcbColors.sysBlue,
          title: '默认显示弹幕',
          toggle: true,
          toggleValue: store.settings.danmakuEnabled,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(danmakuEnabled: v)),
        ),
        // 这两项原先在自定义「弹幕」子页；1.1.9 播放设置没有子页，
        // 合并到这里，和原版的弹幕源/默认显示弹幕摆在一起（超越项）。
        _Row(
          icon: Icons.vertical_align_top,
          color: LcbColors.sysIndigo,
          title: '屏蔽顶部弹幕',
          subtitle: '顶部固定弹幕会挡住画面，滚动的不受影响',
          toggle: true,
          toggleValue: store.settings.danmakuBlockTop,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(danmakuBlockTop: v)),
        ),
        _Row(
          icon: Icons.vertical_align_bottom,
          color: LcbColors.sysIndigo,
          title: '屏蔽底部弹幕',
          subtitle: '底部固定弹幕会和字幕、控制条打架',
          toggle: true,
          toggleValue: store.settings.danmakuBlockBottom,
          onToggle: (v) => store.updateSettings(
            store.settings.copyWith(danmakuBlockBottom: v),
          ),
        ),
        _Row(
          icon: CupertinoIcons.speedometer,
          color: LcbColors.sysGreen,
          title: '默认倍速',
          value: _formatRate(store.settings.playerRate),
          onTap: () => _setDefaultRate(store),
        ),
        _Row(
          icon: CupertinoIcons.play_arrow_solid,
          color: LcbColors.sysRed,
          title: '长按倍速',
          subtitle: '播放时长按画面临时用的倍速，松手恢复',
          value: _formatRate(store.settings.longPressRate),
          onTap: () => _pickLongPressRate(store),
        ),
        _Row(
          icon: CupertinoIcons.captions_bubble,
          color: LcbColors.sysOrange,
          title: '优先字幕',
          value: _subtitleChoiceLabel(store.settings.subtitlePref),
          onTap: () => _pickSubtitlePriority(store),
        ),
        _Row(
          key: const Key('lcb_row_auto_next_episode'),
          icon: Icons.skip_next,
          color: LcbColors.sysBlue,
          title: '播完自动下一集',
          subtitle: '一集播到结尾直接接着放下一集；电影和最后一集不会跳',
          toggle: true,
          toggleValue: store.settings.autoNextEpisode,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(autoNextEpisode: v)),
        ),
        _Row(
          icon: CupertinoIcons.film,
          color: LcbColors.sysPink,
          title: '短剧预载',
          subtitle: '当前集少于 5 分钟时，检测并缓存在下一集',
          toggle: true,
          toggleValue: store.settings.shortDramaPreload,
          onToggle: (v) => store.updateSettings(
            store.settings.copyWith(shortDramaPreload: v),
          ),
        ),
        _Row(
          icon: CupertinoIcons.timer,
          color: LcbColors.sysOrange,
          title: '预载时长上限',
          subtitle: '当前集和下一集都短于这个时间',
          value: '${store.settings.preloadMaxMinutes} 分钟',
          onTap: () => _pickPreloadMinutes(store),
        ),
        _Row(
          icon: CupertinoIcons.trash,
          color: LcbColors.sysGray,
          title: '清理短剧预载缓存',
          subtitle: '含源的视频临时文件；不会手动下载和内核磁盘缓存',
          value: _cacheSizeLabel(_preloadStats.bytes),
          onTap: () => _clearPreloadCache(),
        ),
      ],
    ),
    if (!lcbIsMobilePlatform) ...[
      const SizedBox(height: 23),
      const _GroupLabel('电脑快捷键'),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.eye_slash,
            color: LcbColors.sysGray,
            title: '老板键',
            subtitle: '隐藏窗口并暂停，再按一次放出来接着看',
            value: ShortcutBinding.parse(
              store.settings.bossKey,
              fallback: ShortcutBinding.defaultBoss,
            ).label,
            onTap: () => _captureKey(store, boss: true),
          ),
          _Row(
            icon: CupertinoIcons.rectangle_on_rectangle,
            color: LcbColors.sysPurple,
            title: '摸鱼小窗快捷键',
            subtitle: '播放页里切换角落悬浮小窗',
            value: ShortcutBinding.parse(
              store.settings.miniWindowKey,
              fallback: ShortcutBinding.defaultFish,
            ).label,
            onTap: () => _captureKey(store, boss: false),
          ),
        ],
      ),
      const _Note('按键按键盘上的位置识别，中文输入法开着也能用。老板键在任何程序里都有用（播放页开着时）。'),
    ],
    const SizedBox(height: 23),
    // 1.1.9 没有「更多」分组：下面都是我们自己的真功能（超越项），
    // 只做汇总入口，不冒充原版项。跳过片头片尾曾误删，现恢复到这里。
    const _GroupLabel('更多'),
    _Group(
      rows: [
        _Row(
          key: const Key('lcb_row_skip_intro_outro'),
          icon: CupertinoIcons.arrow_right_arrow_left,
          color: LcbColors.sysBlue,
          title: '跳过片头片尾',
          subtitle: _skipRuleHint(store),
          toggle: true,
          toggleValue: store.settings.skipIntroOutro,
          onToggle: (v) =>
              store.updateSettings(store.settings.copyWith(skipIntroOutro: v)),
        ),
        _Row(
          key: const Key('lcb_row_skip_intro'),
          icon: CupertinoIcons.timer,
          color: LcbColors.sysTeal,
          title: '片头时长',
          subtitle: store.settings.skipIntroOutro
              ? '每集开头自动跳过这么长'
              : '需先开启「跳过片头片尾」',
          value: store.settings.skipIntroOutro
              ? _skipLabel(store.settings.introSkipMs)
              : '未启用',
          enabled: store.settings.skipIntroOutro,
          onTap: store.settings.skipIntroOutro
              ? () => _editSkip(store, intro: true)
              : null,
        ),
        _Row(
          key: const Key('lcb_row_skip_outro'),
          icon: CupertinoIcons.time_solid,
          color: LcbColors.sysTeal,
          title: '片尾时长',
          subtitle: store.settings.skipIntroOutro
              ? '离结尾这么近就算看完，接着下一集'
              : '需先开启「跳过片头片尾」',
          value: store.settings.skipIntroOutro
              ? _skipLabel(store.settings.outroSkipMs)
              : '未启用',
          enabled: store.settings.skipIntroOutro,
          onTap: store.settings.skipIntroOutro
              ? () => _editSkip(store, intro: false)
              : null,
        ),
        // 「本剧单独设置」只提供批量清除，不展示具体剧目，已从设置页隐藏；
        // 播放页的单剧覆盖面板与总开关禁止覆盖的逻辑保持不变。
        _Row(
          icon: CupertinoIcons.textformat,
          color: LcbColors.sysTeal,
          title: '集名与标题净化',
          subtitle: '详情页集名、搜索结果标题，本机规则或 AI 整理',
          value: store.settings.titleCleanEnabled ? '已开启' : '未开启',
          onTap: () => _open('集名与标题净化'),
        ),
        _Row(
          icon: CupertinoIcons.captions_bubble,
          color: LcbColors.sysPink,
          title: '字幕',
          subtitle: '新开一集默认选哪一条、字多大',
          value:
              '${_subtitlePrefLabel(store.settings.subtitlePref)} · '
              '${LcbSubtitleStyle.labelOf(store.settings.subtitleSize)}',
          onTap: () => _open('字幕'),
        ),
        // 「自定义 mpv.conf」「硬解兼容模式」已搬进「内核设置」子页；
        // 「直播切换样式」「韩国版视频布局」在 1.1.9 明文里不存在且没有实现，
        // 连同不可用占位一起删除，不再把「本版没有」摊给用户。
      ],
    ),
  ];

  List<Widget> _codecCompatRows(AppStore store) {
    final entries = store.codecCompatEntries;
    return [
      const _Note('这些视频用直出硬解时应用异常退出过，已改用拷贝式硬解：', topGap: 0),
      if (entries.isEmpty)
        const _Note('当前没有这类视频。', topGap: 0)
      else
        _Group(
          rows: [
            for (final entry in entries)
              _Row(
                icon: Icons.memory,
                color: LcbColors.sysRed,
                title: entry.label,
                subtitle: '已改用拷贝式硬解',
                value: '清除',
                onTap: () => _clearCodecCompat(store, entry.key),
              ),
          ],
        ),
      const _Note('清除记录后会再用直出硬解试一次；如果又异常退出，会自动改回兼容模式。'),
    ];
  }

  Future<void> _clearCodecCompat(AppStore store, String key) async {
    await store.clearCodecCompat(key);
    if (mounted) _toast('已清除：下次播放会再用直出硬解试一次');
  }

  List<Widget> _subtitleRows(AppStore store) => [
    const _GroupLabel('默认'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.captions_bubble,
          color: LcbColors.sysPink,
          title: '默认字幕',
          subtitle: '新开一集时先选这一种；播放页点过的那条永远优先',
          value: _subtitlePrefLabel(store.settings.subtitlePref),
          onTap: () => _pickSubtitlePref(store),
        ),
        _Row(
          icon: CupertinoIcons.textformat_size,
          color: LcbColors.sysIndigo,
          title: '字号',
          subtitle: '字幕文字大小，改完立刻生效',
          value:
              '${LcbSubtitleStyle.labelOf(store.settings.subtitleSize)} '
              '${store.settings.subtitleSize}',
          onTap: () => _pickSubtitleSize(store),
        ),
        _Row(
          icon: CupertinoIcons.sparkles,
          color: LcbColors.sysPurple,
          title: 'AI 翻译',
          subtitle: 'OpenAI 兼容接口；Key 只保存在本机，不进备份',
          onTap: _showAiTranslationSettings,
        ),
        _Row(
          icon: CupertinoIcons.globe,
          color: LcbColors.sysPink,
          title: '字幕网站',
          subtitle: '配好搜索地址，播放时可以直接搜字幕挂到本集',
          onTap: () => _open('字幕网站'),
        ),
        _Row(
          icon: CupertinoIcons.rectangle_on_rectangle_angled,
          color: LcbColors.sysTeal,
          title: '次字幕',
          subtitle: '显示在画面上方，和主字幕组成双语对照',
          value: SecondarySubtitle.parse(
            store.settings.secondarySubtitle,
          ).label,
          onTap: () => _pickSecondarySubtitle(store),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _GroupLabel('每部剧的选择'),
    _Group(
      rows: [
        _Row(
          icon: CupertinoIcons.memories,
          color: LcbColors.sysOrange,
          title: '记住的轨道选择',
          subtitle: store.trackPrefCount == 0
              ? '在播放页换过画质、音轨或字幕的线路会记在这里'
              : '这些线路下次打开还是你上次选的那几条',
          value: store.trackPrefCount == 0 ? '无' : '${store.trackPrefCount} 条',
          onTap: () => _clearTrackPrefs(store),
        ),
        _Row(
          icon: CupertinoIcons.doc_text,
          color: LcbColors.sysGreen,
          title: '记着的外挂字幕',
          subtitle: store.externalSubtitleCount == 0
              ? '在播放页的轨道面板里选过本地字幕的集会记在这里'
              : '这些集下次打开会自己挂上同一个文件',
          value: store.externalSubtitleCount == 0
              ? '无'
              : '${store.externalSubtitleCount} 集',
          onTap: () => _clearExternalSubtitles(store),
        ),
      ],
    ),
    const SizedBox(height: 23),
    const _Note(
      '「默认字幕」只在一条线路还没有你的选择时生效。在播放页右下角的轨道'
      '面板里点过任何一条（包括「关闭」），那部剧就按你点的来，不会再被这里'
      '的默认值改回去。次字幕是另一条轨，挑不到就只显示主字幕。',
      topGap: 0,
    ),
  ];

  /// 1.1.9「弹幕源」子页：没有可用源时只给空态和添加入口，不摆一张内置
  /// 假源；配置过以后才列「已配置」。未填凭据的内置弹弹play 对官方接口
  /// 本来就发不出有效请求，所以这里按原版当作「还没有弹幕源」。
  List<Widget> _danmakuSourceRows(AppStore store) {
    final configured = store.danmakuSources
        .where((s) => !s.isBuiltin || s.hasCredentials)
        .toList();
    if (configured.isEmpty) {
      return [_DanmakuSourceEmptyState(onAdd: _addDanmakuSource)];
    }
    return [
      const _GroupLabel('已配置'),
      _Group(
        rows: [
          for (final s in configured)
            _Row(
              icon: s.isBuiltin ? Icons.bolt : Icons.public,
              color: s.isBuiltin ? LcbColors.sysOrange : LcbColors.sysBlue,
              title: s.name,
              subtitle: s.baseUrl,
              value: !s.enabled ? '停用' : '已启用',
              onTap: () => _editDanmakuSource(store, s),
            ),
        ],
      ),
      const SizedBox(height: 23),
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.add,
            color: LcbColors.sysGreen,
            title: '添加弹幕源',
            subtitle: '一个 dandanplay 兼容的服务地址',
            onTap: _addDanmakuSource,
          ),
        ],
      ),
      const SizedBox(height: 23),
      const _Note(
        '接口只用三个：`/api/v2/search/episodes` 按片名集数找、`/api/v2/match` '
        '按文件名找、`/api/v2/comment/{id}` 取弹幕。所以任何实现了这三个接口的'
        '自建服务都能填进来。',
        topGap: 0,
      ),
    ];
  }

  /// 空态按钮与页头「+」共用：先按原版三选一，再进对应的表单弹框。
  Future<void> _addDanmakuSource() async {
    final picked = await showLcbChoiceDialog<String>(
      context: context,
      title: '添加弹幕源',
      options: const [
        (value: 'logvar', label: 'LogVar 弹幕服务器', hint: null),
        (value: 'dandan', label: '弹弹play 开放平台', hint: null),
        (value: 'plugin', label: '本机弹幕插件（JS）', hint: null),
      ],
      isCurrent: (_) => false,
    );
    if (picked == null || !mounted) return;

    if (picked == 'logvar') {
      final source = await showLogVarSourceDialog(context: context);
      if (source == null || !mounted) return;
      await StoreScope.of(context).saveDanmakuSource(source);
      _toast('已保存「${source.name}」');
      return;
    }
    if (picked == 'dandan') {
      final source = await showDandanSourceDialog(context: context);
      if (source == null || !mounted) return;
      await StoreScope.of(context).saveDanmakuSource(source);
      _toast('已保存弹弹play 的设置');
      return;
    }
    final action = await showDanmakuPluginDialog(context: context);
    if (action == null || !mounted) return;
    _toast(
      action == DanmakuPluginAction.download ? '本机弹幕插件下载尚未接入' : '从文件导入弹幕插件尚未接入',
    );
  }

  /// 编辑已配置的源：官方域名走凭证表单，自建地址走 LogVar 地址表单。
  Future<void> _editDanmakuSource(AppStore store, DanmakuSource source) async {
    final isOfficial = source.baseUrl == DanmakuSource.officialBase;
    final updated = isOfficial
        ? await showDandanSourceDialog(context: context, source: source)
        : await showLogVarSourceDialog(context: context, source: source);
    if (updated == null || !mounted) return;
    await store.saveDanmakuSource(updated);
    _toast('已保存「${updated.name}」');
  }

  /// 选项上那一行字直接用 [SubtitlePref.label]——它和原版逐字一致，别在这里
  /// 另起一套叫法，两处一起看会对不上。
  String _subtitlePrefLabel(String raw) => SubtitlePref.parse(raw).short;

  Future<void> _pickSubtitlePref(AppStore store) async {
    final picked = await _choose<SubtitlePref>('默认字幕', [
      for (final p in SubtitlePref.values)
        (value: p, label: p.label, hint: p.hint),
    ], isCurrent: (v) => v == SubtitlePref.parse(store.settings.subtitlePref));
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(subtitlePref: picked.slug),
    );
    if (!mounted) return;
    _toast('默认字幕：${_subtitlePrefLabel(picked.slug)}');
  }

  /// 次字幕：和主字幕组成双语对照，显示在画面上方。
  Future<void> _pickSecondarySubtitle(AppStore store) async {
    final picked = await _choose<SecondarySubtitle>(
      '次字幕',
      [
        for (final s in SecondarySubtitle.values)
          (
            value: s,
            label: s.label,
            hint: s == SecondarySubtitle.off ? null : '显示在画面上方',
          ),
      ],
      isCurrent: (v) =>
          v == SecondarySubtitle.parse(store.settings.secondarySubtitle),
    );
    if (picked == null) return;
    await store.updateSettings(
      store.settings.copyWith(secondarySubtitle: picked.slug),
    );
    if (!mounted) return;
    _toast('次字幕：${picked.label}');
  }

  Future<void> _pickSubtitleSize(AppStore store) async {
    final picked = await _choose<int>('字幕字号', [
      for (final e in LcbSubtitleStyle.presets.entries)
        (value: e.key, label: e.value, hint: '${e.key} 像素'),
    ], isCurrent: (v) => v == store.settings.subtitleSize);
    if (picked == null) return;
    await store.updateSettings(store.settings.copyWith(subtitleSize: picked));
    if (!mounted) return;
    _toast('字幕字号：${LcbSubtitleStyle.labelOf(picked)}（$picked）');
  }

  /// 清掉「这一集挂过哪个字幕文件」的记忆。文件本身不删——那是用户的文件。
  Future<void> _clearExternalSubtitles(AppStore store) async {
    final has = store.settings.externalSubtitles;
    if (has.isEmpty) {
      _toast('还没有哪一集记过外挂字幕');
      return;
    }
    final live = store.externalSubtitleCount;
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清除外挂字幕记录？',
      message:
          '共 ${has.length} 集（其中 $live 集的文件还在）。清除后这些集下次打开'
          '不会再自动挂字幕，磁盘上的字幕文件不会被删除。',
      confirmLabel: '清除',
      danger: false,
    );
    if (confirmed != true || !mounted) return;
    await store.clearExternalSubtitles();
    if (!mounted) return;
    _toast('已清除外挂字幕记录');
  }

  /// 清掉所有「这条线路上次选了哪条轨」的记忆，各线路回到播放器默认。
  /// 先确认：换过十条线路的人不该被一次误点清空。
  Future<void> _clearTrackPrefs(AppStore store) async {
    final count = store.trackPrefCount;
    if (count == 0) {
      _toast('还没有哪条线路记过轨道选择');
      return;
    }
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '清除轨道选择？',
      message:
          '共 $count 条线路。清除后下次打开这些线路，画质、音轨、字幕都回到'
          '播放器自己的默认。',
      confirmLabel: '清除',
    );
    if (confirmed != true) return;
    await store.clearTrackPrefs();
    if (!mounted) return;
    _toast('已清除 $count 条线路的轨道选择');
  }

  /// 单选弹窗：统一走 1.1.9 白色选择框，避免每处临时拼 AlertDialog 后反复返工。
  Future<T?> _choose<T>(
    String title,
    List<({T value, String label, String? hint})> options, {
    required bool Function(T value) isCurrent,
    double? contentWidth,
    String? footer,
  }) {
    return showLcbChoiceDialog<T>(
      context: context,
      title: title,
      options: options,
      isCurrent: isCurrent,
      footer: footer,
      width: contentWidth ?? 558,
    );
  }

  /// 1.1.9 电视模式弹框：自动 / 开启 / 关闭三选一，写 AppSettings.tvMode。
  /// 方向键焦点导航已全平台就绪；此设置控制焦点紫框：auto 按平台（桌面不画，
  /// 零回归）、on 强制画（盒子没被识别成电视时手动开启）、off 强制不画。
  Future<void> _pickTvMode(AppStore store) async {
    final current = switch (store.settings.tvMode) {
      'on' => 'on',
      'off' => 'off',
      _ => 'auto',
    };
    final picked = await _choose<String>('电视模式', [
      (value: 'auto', label: '自动', hint: null),
      (value: 'on', label: '开启', hint: null),
      (value: 'off', label: '关闭', hint: null),
    ], isCurrent: (v) => v == current);
    if (picked == null || picked == current) return;
    await store.updateSettings(store.settings.copyWith(tvMode: picked));
  }

  /// 1.1.9 外观模式弹框：浅色 / 深色 / 自动三选一。真实写入 themeMode，
  /// main.dart 据此切换深/浅色板，自动跟随系统亮度。
  Future<void> _pickAppearanceMode(AppStore store) async {
    // 模型里 themeMode 默认 'system'，即弹框的「自动」。
    final current = switch (store.settings.themeMode) {
      'light' => 'light',
      'dark' => 'dark',
      _ => 'auto',
    };
    final picked = await _choose<String>('外观模式', [
      (value: 'light', label: '浅色', hint: null),
      (value: 'dark', label: '深色', hint: null),
      (value: 'auto', label: '自动', hint: null),
    ], isCurrent: (v) => v == current);
    if (picked == null || picked == current) return;
    await store.updateSettings(
      store.settings.copyWith(themeMode: picked == 'auto' ? 'system' : picked),
    );
  }

  /// 1.1.9 强调色弹框：16 色圆点 + 一个带勾的默认项。色值取自原版截图取样。
  /// 点选写入 AppSettings.customAccent（ARGB）/ accent（色名），由 main.dart
  /// 触发色板重建，整棵 widget 树即时变色；默认项写 0 恢复内置紫。
  static const _accentPalette = <Color>[
    Color(0xFFFF2D55),
    Color(0xFF007AFF),
    Color(0xFFAF52DE),
    Color(0xFFFF9500),
    Color(0xFF34C759),
    Color(0xFF30B0C7),
    Color(0xFFFF3B30),
    Color(0xFF5856D6),
    Color(0xFF5AC8FA),
    Color(0xFF00C7BE),
    Color(0xFFFF6FAE),
    Color(0xFFD4A017),
    Color(0xFFFF7A00),
    Color(0xFF8DA23B),
    Color(0xFFA2845E),
    Color(0xFF636366),
  ];

  /// 返回选中的 ARGB；null=取消，0=默认内置紫，其余=色板里的色值。
  Future<int?> _pickAccentColor(AppStore store) async {
    final current = store.settings.customAccent;
    final picked = await showRemoteDialog<int?>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (ctx) => LcbDialogShell(
        title: '强调色',
        // 1.1.9 实测：白卡与其它弹框同宽 558，8 列 44px 色点、间距 16，
        // 居中排布（左右各余 47）；底距 28 让第三行单个色点不贴底。
        // 内容锁 464 = 8×44 + 7×16，否则 526 的内宽刚好塞得下 9 个。
        width: 558,
        bottomPadding: 28,
        child: Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Center(
            child: SizedBox(
              width: 464,
              child: Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final color in _accentPalette)
                    _accentSwatch(
                      argb: color.toARGB32(),
                      selected: current == color.toARGB32(),
                      onTap: () => Navigator.of(ctx).pop(color.toARGB32()),
                    ),
                  _accentSwatch(
                    argb: 0,
                    selected: current == 0,
                    onTap: () => Navigator.of(ctx).pop(0),
                    builtin: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null || picked == current) return null;
    final colorName = picked == 0
        ? '自定义'
        : '#${picked.toRadixString(16).padLeft(8, '0').substring(2)}';
    await store.updateSettings(
      store.settings.copyWith(accent: colorName, customAccent: picked),
    );
    return picked;
  }

  Widget _accentSwatch({
    required int argb,
    required bool selected,
    required VoidCallback onTap,
    bool builtin = false,
  }) {
    // 默认项是品牌淡紫 #9186C2（primaryDim），不是按钮用的 #7B68EE。
    final color = builtin ? LcbColors.primaryDimBuiltin : Color(argb);
    return Semantics(
      label: builtin ? '默认强调色' : '强调色选项',
      child: ClickGestureDetector(
        onTap: onTap,
        child: Container(
          key: accentSwatchKey(argb),
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: LcbColors.dialogTitle, width: 3)
                : null,
          ),
          child: selected
              ? const Icon(Icons.check, size: 20, color: Colors.white)
              : null,
        ),
      ),
    );
  }

  /// 媒体徽章 — 4K / 杜比 / HDR specification badges, their position and
  /// which groups to show. Every value is a real setting read from the store.
  List<Widget> _badgeRows(AppStore store) {
    // 效果预览只为演示固定打开「启用媒体徽章 / 卡片内显示」，但逐枚开关必须
    // 跟着真实设置走：关掉 DV 后预览就不该再画 DV，否则预览和子页对不上。
    final previewSettings = store.settings.copyWith(
      mediaBadgesEnabled: true,
      badgeInCards: true,
      badgeSpecs: store.settings.badgeSpecs,
      badgeText: false,
    );
    return [
      _Group(
        rows: [
          _Row(
            icon: CupertinoIcons.rosette,
            color: LcbColors.sysPurple,
            title: '启用媒体徽章',
            subtitle: '4K、杜比视界、HDR、DTS 等规格标签',
            toggle: true,
            toggleValue: store.settings.mediaBadgesEnabled,
            onToggle: (v) => store.updateSettings(
              store.settings.copyWith(mediaBadgesEnabled: v),
            ),
          ),
          _Row(
            icon: CupertinoIcons.rectangle_on_rectangle,
            color: LcbColors.sysBlue,
            title: '在播放器中显示',
            toggle: true,
            toggleValue: store.settings.badgeInPlayer,
            onToggle: (v) =>
                store.updateSettings(store.settings.copyWith(badgeInPlayer: v)),
          ),
          _Row(
            icon: CupertinoIcons.eye_slash,
            color: LcbColors.sysTeal,
            title: '随播放控件显示或隐藏',
            subtitle: '关闭后徽章一直留在画面上',
            toggle: true,
            toggleValue: store.settings.badgeFollowControls,
            onToggle: (v) => store.updateSettings(
              store.settings.copyWith(badgeFollowControls: v),
            ),
          ),
          _Row(
            icon: CupertinoIcons.square_grid_2x2,
            color: LcbColors.sysGreen,
            title: '在资源卡片中显示',
            toggle: true,
            toggleValue: store.settings.badgeInCards,
            onToggle: (v) =>
                store.updateSettings(store.settings.copyWith(badgeInCards: v)),
          ),
        ],
      ),
      const SizedBox(height: 23),
      const _GroupLabel('徽章包'),
      // 逐枚开关仍留在「内置徽章」这个原有入口：点标题直接进子页设置，
      // 不在徽章包卡片外面另摆一个「逐枚开关」条目。
      _Row(
        key: const Key('lcb_badge_rules_entry'),
        icon: CupertinoIcons.rectangle_stack,
        color: LcbColors.sysPurple,
        title: '内置徽章',
        subtitle: '分辨率、HDR、音频规格',
        value:
            '${BadgeRule.all.where((b) => store.settings.badgeSpecs[b.slug] != false).length}/${BadgeRule.all.length}',
        onTap: () => _open('内置徽章'),
      ),
      const _Note('点右上角 + 用链接导入徽章包；长按导入的徽章包可以更新或删除。'),
      const SizedBox(height: 23),
      const _GroupLabel('效果预览'),
      _BadgePreviewCard(
        title: 'WEB-DL',
        subtitle: '28.00 GB · 25.0 Mbps',
        spec: 'WEB-DL 4K Dolby Vision Dolby Digital+ Atmos 5.1',
        settings: previewSettings,
      ),
      const SizedBox(height: 12),
      _BadgePreviewCard(
        title: 'WEB-DL',
        subtitle: '1.00 GB · 8.0 Mbps',
        spec: 'WEB-DL 720p Dolby Digital+',
        settings: previewSettings,
      ),
      const SizedBox(height: 12),
      _BadgePreviewCard(
        title: 'BluRay Remux',
        subtitle: '76.00 GB · 88.0 Mbps',
        spec: 'BluRay Remux 4K HDR10 Dolby TrueHD Atmos 7.1',
        settings: previewSettings,
      ),
    ];
  }

  /// 内置徽章 — 列出 BadgeRule.all 里真实存在的每一枚徽章，按分组逐枚开关。
  ///
  /// 开关写进 AppSettings.badgeSpecs：缺省视为开，显式 false 才算关。
  /// media_badges.dart 已按这份映射过滤识别结果，所以这里改一次，卡片、
  /// 详情与播放器上真正画出来的徽章会跟着变。
  List<Widget> _builtinBadgeRows(AppStore store) {
    const order = <BadgeGroup>[
      BadgeGroup.quality,
      BadgeGroup.hdr,
      BadgeGroup.audio,
      BadgeGroup.source,
    ];
    const labels = <BadgeGroup, String>{
      BadgeGroup.quality: '分辨率',
      BadgeGroup.hdr: 'HDR',
      BadgeGroup.audio: '音频规格',
      BadgeGroup.source: '来源',
    };
    final colors = <BadgeGroup, Color>{
      BadgeGroup.quality: LcbColors.sysOrange,
      BadgeGroup.hdr: LcbColors.sysViolet,
      BadgeGroup.audio: LcbColors.sysBlueDark,
      BadgeGroup.source: LcbColors.sysGray,
    };

    final rows = <Widget>[];
    for (final group in order) {
      final badges = BadgeRule.all
          .where((b) => b.group == group)
          .toList(growable: false);
      if (badges.isEmpty) continue;
      rows.add(_GroupLabel(labels[group]!));
      rows.add(
        _Group(
          rows: [
            for (final badge in badges)
              _Row(
                icon: CupertinoIcons.tag_fill,
                color: colors[group]!,
                title: badge.label,
                // 内置包里有图的规格画真实 PNG，和效果预览同一套；
                // 没图的（8K/2160p/HEVC/来源类）保留原版短标文字。
                valueWidget: () {
                  final url = badgeImageUrl(badge, presentSlugs: {badge.slug});
                  return url == null
                      ? LText(
                          badge.short,
                          style: TextStyle(
                            fontSize:
                                shellUsesBottomNav(
                                  MediaQuery.sizeOf(context).width,
                                )
                                ? 12.5
                                : 14.5,
                            color: LcbColors.settingsQuiet,
                          ),
                        )
                      : BadgePng(badge: badge, url: url);
                }(),
                toggle: true,
                toggleValue: store.settings.badgeSpecs[badge.slug] != false,
                onToggle: (enabled) {
                  final specs = Map<String, bool>.from(
                    store.settings.badgeSpecs,
                  );
                  if (enabled) {
                    // 回到缺省（未列出即开启），不留一条冗余的 true。
                    specs.remove(badge.slug);
                  } else {
                    specs[badge.slug] = false;
                  }
                  store.updateSettings(
                    store.settings.copyWith(badgeSpecs: specs),
                  );
                },
              ),
          ],
        ),
      );
      rows.add(const SizedBox(height: 23));
    }
    rows.add(const _Note('关闭后这一类规格不再识别；缺省全部开启。', topGap: 0));
    return rows;
  }
}

/// 1.1.9「效果预览」卡片：标题/容量/码率 + 真正由规则表识别出的徽章 chip。
class _BadgePreviewCard extends StatelessWidget {
  const _BadgePreviewCard({
    required this.title,
    required this.subtitle,
    required this.spec,
    required this.settings,
  });

  final String title;
  final String subtitle;

  /// 喂给 BadgeRule 的规格串，只写规则表真能识别的标记。
  final String spec;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => Container(
    height: 92,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    decoration: BoxDecoration(
      color: LcbColors.dialogGroup,
      borderRadius: BorderRadius.circular(LcbRadius.panel),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: LcbType.section,
            fontWeight: FontWeight.w600,
            color: LcbColors.dialogTitle,
          ),
        ),
        // ignore: prefer_const_constructors
        SizedBox(height: 3),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: LcbType.caption,
            color: LcbColors.subtleLabel,
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          height: 18,
          child: MediaBadgeRow(
            item: MediaItem(id: 'badge-preview', title: spec),
            settings: settings,
            location: MediaBadgeLocation.card,
          ),
        ),
      ],
    ),
  );
}

/// 一节说明文字。设置页里凡是要讲清「为什么这里没有开关」的地方都用它。
class _Note extends StatelessWidget {
  const _Note(this.text, {this.centered = false, this.topGap = 8});

  final String text;

  /// 1.1.9「导航栏」子页顶部的说明是居中的，其余说明保持左对齐。
  final bool centered;

  /// 卡片底边到说明文字的间距，原版约 8px。页面顶部的说明传 0，
  /// 因为它上面并没有卡片，留出这个间距反而把整段往下推。
  final double topGap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(10, topGap, 10, 8),
      // 说明文字跟内容区同宽、自适应窗口，宽度够就一整行。以前写死 760，
      // 宽窗口下右侧明明还有大片空白，末尾几个字却被挤出第二行，反复返工。
      // 外面必须包一层 Align —— ListView 给子节点的是「和视口一样宽」的紧约束，
      // 直接放 LText 会被那对约束按成和视口同宽，居中的说明就没法收窄居中了。
      child: Align(
        alignment: centered ? Alignment.center : Alignment.centerLeft,
        child: LText(
          text,
          style: TextStyle(
            fontSize: LcbType.body,
            height: 1.55,
            color: LcbColors.settingsQuiet,
          ),
        ),
      ),
    );
  }
}

/// 1.1.9 的字号页把滑块直接摊在页面里：上方实时预览，下方「当前 N%」。
/// 本组件用本地值驱动预览，设置写入走 store（异步持久化）避免滑块回弹。
/// 1.1.9 自定义背景的强度滑块：遮挡（0..1，两槽都有）与侧边栏模糊（0..20）。
/// 值写进 store.backgroundConfig（独立 prefs，不进备份）。
class _BgSlider extends StatefulWidget {
  const _BgSlider({
    required this.store,
    required this.slot,
    this.kind = 'overlay',
  });

  final AppStore store;
  final String slot; // 'main' / 'sidebar'
  final String kind; // 'overlay' / 'blur'

  @override
  State<_BgSlider> createState() => _BgSliderState();
}

class _BgSliderState extends State<_BgSlider> {
  double _valueOf(BackgroundConfig c) => switch ((widget.slot, widget.kind)) {
    ('main', 'overlay') => c.mainOverlay,
    ('sidebar', 'overlay') => c.sidebarOverlay,
    _ => c.blur,
  };

  late double _value = _valueOf(widget.store.backgroundConfig);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = _valueOf(widget.store.backgroundConfig);
    if (current != _value) setState(() => _value = current);
  }

  void _changed(double value) {
    setState(() => _value = value);
    final c = widget.store.backgroundConfig;
    final next = switch ((widget.slot, widget.kind)) {
      ('main', 'overlay') => c.copyWith(mainOverlay: value),
      ('sidebar', 'overlay') => c.copyWith(sidebarOverlay: value),
      _ => c.copyWith(blur: value),
    };
    widget.store.updateBackgroundConfig(next);
  }

  @override
  Widget build(BuildContext context) {
    final isBlur = widget.kind == 'blur';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Slider(
            value: _value,
            min: 0,
            max: isBlur ? 20 : 1,
            divisions: isBlur ? 20 : 20,
            onChanged: _changed,
          ),
          Text(
            isBlur ? '模糊 ${_value.round()}' : '遮挡 ${(_value * 100).round()}%',
            style: TextStyle(
              fontSize: LcbType.bodyLarge,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _FontScaleSlider extends StatefulWidget {
  const _FontScaleSlider({required this.store});

  final AppStore store;

  @override
  State<_FontScaleSlider> createState() => _FontScaleSliderState();
}

class _FontScaleSliderState extends State<_FontScaleSlider> {
  late double _scale = widget.store.settings.fontScale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = widget.store.settings.fontScale;
    if (current != _scale) setState(() => _scale = current);
  }

  void _changed(double value) {
    setState(() => _scale = value);
    widget.store.updateSettings(
      widget.store.settings.copyWith(fontScale: value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Text(
              '永和九年，岁在癸丑。The quick brown fox 0123456789',
              style: TextStyle(
                fontSize: LcbType.subtitle * _scale,
                color: LcbColors.text,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'A',
                style: TextStyle(
                  fontSize: LcbType.labelSmall,
                  color: LcbColors.settingsQuiet,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _scale,
                  min: 0.8,
                  max: 1.5,
                  divisions: 7,
                  onChanged: _changed,
                ),
              ),
              Text(
                'A',
                style: TextStyle(
                  fontSize: LcbType.heading,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '当前 ${(_scale * 100).round()}%',
            style: TextStyle(
              fontSize: LcbType.title,
              fontWeight: FontWeight.w600,
              color: LcbColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

/// 播放页按钮在设置页里的展示形态；ID 与 PlayerButtonLayout 一一对应。
typedef _PlayerButtonVisual = ({String label, IconData icon, Color color});

_PlayerButtonVisual _playerButtonVisual(String id) {
  switch (id) {
    case 'kernel':
      return (
        label: '内核',
        icon: CupertinoIcons.globe,
        color: LcbColors.sysPurple,
      );
    case 'decoder':
      return (label: '硬解 / 软解', icon: Icons.bolt, color: LcbColors.sysIndigo);
    case 'intro':
      return (label: '片头', icon: Icons.first_page, color: LcbColors.sysBlue);
    case 'skip':
      return (
        label: '跳过片头片尾',
        icon: Icons.fast_forward,
        color: LcbColors.sysIndigo,
      );
    case 'outro':
      return (label: '片尾', icon: Icons.last_page, color: LcbColors.sysBlue);
    case 'comments':
      return (label: '评论', icon: Icons.chat_bubble, color: LcbColors.sysPurple);
    case 'diagnose':
      return (
        label: 'AI 诊断',
        icon: Icons.medical_information,
        color: LcbColors.sysTeal,
      );
    case 'rate':
      return (label: '倍速', icon: Icons.speed, color: LcbColors.sysIndigo);
    case 'subtitle':
      return (
        label: '字幕',
        icon: Icons.closed_caption,
        color: LcbColors.sysIndigo,
      );
    case 'aspect':
      return (label: '比例', icon: Icons.aspect_ratio, color: LcbColors.sysTeal);
    case 'picture':
      return (label: '画面', icon: Icons.tune, color: LcbColors.sysIndigo);
    case 'info':
      return (label: '信息', icon: Icons.info_outline, color: LcbColors.sysBlue);
    case 'cast':
      return (label: '投屏', icon: Icons.cast, color: LcbColors.sysIndigo);
    case 'episodes':
      return (label: '选集', icon: Icons.list_alt, color: LcbColors.sysPurple);
    case 'mini':
      return (
        label: '画中画',
        icon: Icons.picture_in_picture_alt,
        color: LcbColors.sysTeal,
      );
    case 'shot':
      return (label: '截图', icon: Icons.photo_camera, color: LcbColors.sysTeal);
    case 'volume':
      return (label: '音量', icon: Icons.volume_up, color: LcbColors.sysIndigo);
    case 'fullscreen':
      return (label: '全屏', icon: Icons.fullscreen, color: LcbColors.sysBlue);
    default:
      return (label: id, icon: Icons.circle, color: LcbColors.sysGray);
  }
}

/// 「播放页按钮布局」编辑器：三段列表共用一个拖拽状态，拖动右侧把手排序、
/// 拖进「不显示」隐藏，隐藏项也能直接拖回它原本所属的栏位。跨栏拖动（底栏
/// 按钮拖进顶栏）会被忽略，因为两端控件结构不同。
class _PlayerButtonLayoutEditor extends StatefulWidget {
  const _PlayerButtonLayoutEditor({required this.store});

  final AppStore store;

  @override
  State<_PlayerButtonLayoutEditor> createState() =>
      _PlayerButtonLayoutEditorState();
}

class _PlayerButtonLayoutEditorState extends State<_PlayerButtonLayoutEditor> {
  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _groupKeys = <String, GlobalKey>{};

  String? _draggingId;
  String? _hoverGroup;
  String? _hoverTargetId;
  bool _hoverAfter = false;
  Offset _dragPosition = Offset.zero;
  Timer? _autoScrollTimer;
  double _autoScrollDelta = 0;

  PlayerButtonLayout get _layout => widget.store.playerButtonLayout;

  @override
  void dispose() {
    _stopAutoScroll();
    super.dispose();
  }

  bool _canDrop(String id, String group) =>
      group == 'hidden' || PlayerButtonLayout.barOf(id) == group;

  void _startDrag(String id) {
    _stopAutoScroll();
    setState(() {
      _draggingId = id;
      _hoverGroup = null;
      _hoverTargetId = null;
      _hoverAfter = false;
    });
  }

  void _onDragUpdate(Offset globalPosition) {
    _dragPosition = globalPosition;
    _updateHover();
    _updateAutoScroll(globalPosition);
  }

  void _finishDrag() {
    final id = _draggingId;
    if (id == null) return;
    _updateHover();
    final hover = _currentHover;
    _endDrag();
    if (hover == null) return;
    final next = _layout.move(
      id,
      group: hover.group,
      targetId: hover.targetId,
      after: hover.after,
    );
    if (next.sameAs(_layout)) return;
    widget.store.updatePlayerButtonLayout(next);
  }

  void _endDrag() {
    _stopAutoScroll();
    if (!mounted) return;
    setState(() {
      _draggingId = null;
      _hoverGroup = null;
      _hoverTargetId = null;
      _hoverAfter = false;
    });
  }

  ({String group, String? targetId, bool after})? _currentHover;

  void _updateHover() {
    final id = _draggingId;
    if (id == null) return;
    final next = _hoverAt(_dragPosition, id);
    if (next == null && _hoverGroup == null) return;
    final same =
        next != null &&
        _hoverGroup == next.group &&
        _hoverTargetId == next.targetId &&
        _hoverAfter == next.after;
    if (same) {
      _currentHover = next;
      return;
    }
    _currentHover = next;
    setState(() {
      _hoverGroup = next?.group;
      _hoverTargetId = next?.targetId;
      _hoverAfter = next?.after ?? false;
    });
  }

  ({String group, String? targetId, bool after})? _hoverAt(
    Offset position,
    String draggingId,
  ) {
    // 指针还压在被拖的那一行上时不给任何落点提示，避免原地误插到末尾。
    final ownBox =
        _rowKeys[draggingId]?.currentContext?.findRenderObject() as RenderBox?;
    if (ownBox != null && ownBox.hasSize) {
      final ownRect = ownBox.localToGlobal(Offset.zero) & ownBox.size;
      if (ownRect.contains(position)) return null;
    }

    final layout = _layout;
    for (final (group, ids) in [
      ('top', layout.top),
      ('bottom', layout.bottom),
      ('hidden', layout.hidden),
    ]) {
      for (final id in ids) {
        if (id == draggingId) continue;
        final box =
            _rowKeys[id]?.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) continue;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (!rect.contains(position)) continue;
        if (!_canDrop(draggingId, group)) return null;
        return (
          group: group,
          targetId: id,
          after: position.dy >= rect.center.dy,
        );
      }
    }

    for (final group in ['top', 'bottom', 'hidden']) {
      final box =
          _groupKeys[group]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.contains(position)) continue;
      if (!_canDrop(draggingId, group)) return null;
      return (group: group, targetId: null, after: true);
    }
    return null;
  }

  void _updateAutoScroll(Offset position) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) {
      _stopAutoScroll();
      return;
    }
    final height = MediaQuery.sizeOf(context).height;
    // 设置页顶部有壳层页头，可滚动区上沿大约在 120 以下；底部留出安全边。
    final down = position.dy > height - 96;
    final up = position.dy < 130;
    if (!down && !up) {
      _stopAutoScroll();
      return;
    }
    _autoScrollDelta = down ? 14 : -14;
    _autoScrollTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted) return;
      final pos = scrollable.position;
      final target = (pos.pixels + _autoScrollDelta).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (target == pos.pixels) return;
      pos.jumpTo(target);
      // 列表滚动了但指针没动，重新按当前位置算落点，避免拖到底部时还指在
      // 已经滚走的旧行上。
      _updateHover();
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    final layout = _layout;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupLabel('顶上一排'),
        const _Note('横屏在标题右边；竖屏在标题下面另起一行', topGap: 0),
        _buildGroup('top', layout.top, compact),
        const SizedBox(height: 20),
        const _GroupLabel('底下一排'),
        const _Note('进度条下面；竖屏放不下会自动换行', topGap: 0),
        _buildGroup('bottom', layout.bottom, compact),
        const SizedBox(height: 20),
        const _GroupLabel('不显示'),
        const _Note('拖到这里的按钮不出现在播放页', topGap: 0),
        _buildGroup('hidden', layout.hidden, compact),
      ],
    );
  }

  Widget _buildGroup(String group, List<String> ids, bool compact) {
    final dragging = _draggingId;
    final highlighted =
        dragging != null && _hoverGroup == group && _hoverTargetId == null;
    final key = _groupKeys.putIfAbsent(group, () => GlobalKey());
    final children = <Widget>[];
    if (ids.isEmpty) {
      children.add(const SizedBox(height: 48));
    } else {
      for (var i = 0; i < ids.length; i++) {
        if (i > 0) {
          children.add(
            Divider(
              height: 1,
              thickness: 1,
              indent: compact ? 74 : 106,
              endIndent: 16,
              color: LcbColors.cardDivider,
            ),
          );
        }
        final id = ids[i];
        final highlightBefore =
            dragging != null &&
            _hoverGroup == group &&
            _hoverTargetId == id &&
            !_hoverAfter;
        final highlightAfter =
            dragging != null &&
            _hoverGroup == group &&
            _hoverTargetId == id &&
            _hoverAfter;
        children.add(
          Container(
            key: _rowKeys.putIfAbsent(id, () => GlobalKey()),
            child: _PlayerButtonDragRow(
              key: Key('lcb_player_button_${_playerButtonVisual(id).label}'),
              id: id,
              dragging: dragging == id,
              highlightBefore: highlightBefore,
              highlightAfter: highlightAfter,
              onDragStarted: () => _startDrag(id),
              onDragUpdate: _onDragUpdate,
              onDragEnd: _finishDrag,
            ),
          ),
        );
      }
    }
    return KeyedSubtree(
      key: Key('lcb_player_group_$group'),
      child: Container(
        key: key,
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        foregroundDecoration: highlighted
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(LcbRadius.panel),
                border: Border.all(color: LcbColors.primary, width: 2),
              )
            : null,
        child: Column(children: children),
      ),
    );
  }
}

/// 布局页的一行：右侧把手是真拖拽入口，行本身只显示图标 / 文案与插入指示线。
class _PlayerButtonDragRow extends StatelessWidget {
  const _PlayerButtonDragRow({
    super.key,
    required this.id,
    required this.dragging,
    required this.highlightBefore,
    required this.highlightAfter,
    required this.onDragStarted,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final String id;
  final bool dragging;
  final bool highlightBefore;
  final bool highlightAfter;
  final VoidCallback onDragStarted;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final visual = _playerButtonVisual(id);
    final row = _Row(
      icon: visual.icon,
      color: visual.color,
      title: visual.label,
      readOnly: true,
      trailingWidget: _buildHandle(visual),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Opacity(opacity: dragging ? 0.35 : 1, child: row),
        if (highlightBefore)
          Positioned(
            top: 0,
            left: 12,
            right: 12,
            child: IgnorePointer(child: _insertLine()),
          ),
        if (highlightAfter)
          Positioned(
            bottom: 0,
            left: 12,
            right: 12,
            child: IgnorePointer(child: _insertLine()),
          ),
      ],
    );
  }

  Widget _insertLine() => Container(
    height: 2,
    decoration: BoxDecoration(
      color: LcbColors.primary,
      borderRadius: BorderRadius.circular(LcbRadius.hairline),
    ),
  );

  Widget _buildHandle(_PlayerButtonVisual visual) {
    final handle = SizedBox(
      width: 28,
      height: 44,
      child: Align(
        alignment: Alignment.centerRight,
        child: Icon(Icons.menu, size: 17, color: LcbColors.settingsQuiet),
      ),
    );
    final feedback = _PlayerButtonDragFeedback(
      label: visual.label,
      icon: visual.icon,
      color: visual.color,
    );
    final childWhenDragging = Opacity(opacity: 0.35, child: handle);
    if (lcbIsMobilePlatform) {
      return LongPressDraggable<String>(
        data: id,
        delay: const Duration(milliseconds: 180),
        feedback: feedback,
        childWhenDragging: childWhenDragging,
        onDragStarted: onDragStarted,
        onDragUpdate: (details) => onDragUpdate(details.globalPosition),
        onDragEnd: (_) => onDragEnd(),
        child: handle,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<String>(
        data: id,
        feedback: feedback,
        childWhenDragging: childWhenDragging,
        onDragStarted: onDragStarted,
        onDragUpdate: (details) => onDragUpdate(details.globalPosition),
        onDragEnd: (_) => onDragEnd(),
        child: handle,
      ),
    );
  }
}

class _PlayerButtonDragFeedback extends StatelessWidget {
  const _PlayerButtonDragFeedback({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 280,
        height: compact ? LcbMetrics.settingsRowCompactHeight : 60,
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16),
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
          border: Border.all(color: LcbColors.primary.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            _IconDisc(icon: icon, color: color, size: compact ? 32 : 36),
            SizedBox(width: compact ? 10 : 14),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: LcbType.section,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.text,
                ),
              ),
            ),
            Icon(Icons.menu, size: 17, color: LcbColors.settingsQuiet),
          ],
        ),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text, {this.topGap = 0});

  final String text;

  /// 组标题上方的额外间距；默认 0 保持既有页面不变。
  final double topGap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 10, top: topGap, bottom: 10),
      child: LText(
        text,
        style: TextStyle(
          fontSize: LcbType.bodyLarge,
          fontWeight: FontWeight.w600,
          color: LcbColors.settingsQuiet,
        ),
      ),
    );
  }
}

/// 不规则内容（如 1.1.9 的字号滑块）复用设置卡片外观，但不走 [_Group] 的
/// 分隔线/索引逻辑。
class _Card extends StatelessWidget {
  const _Card({required this.child, this.radius = LcbRadius.panel});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: LcbColors.card,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.rows});

  final List<_Row> rows;

  @override
  Widget build(BuildContext context) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: LcbColors.card,
        borderRadius: BorderRadius.circular(LcbRadius.panel),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                // Starts where the row's text does (icon disc 36 + gap 14 +
                // row padding 16 = 66 from the card, 106 from the gutter) and
                // stops 16px short of the trailing edge.
                indent: compact ? 74 : 106,
                endIndent: 16,
                color: LcbColors.cardDivider,
              ),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.subtitleMaxLines = 1,
    this.value,
    this.valueListenable,
    this.valueResolver,
    this.valueWidget,
    this.valueDot,
    this.trailingWidget,
    this.toggle,
    this.toggleValue,
    this.onToggle,
    this.enabled = true,
    this.onTap,
    this.onLongPress,
    this.plainIcon = false,
    this.squareIcon = false,
    this.readOnly = false,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;

  /// Rows with long, user-facing copy (e.g. the Node.js install page) allow a
  /// few lines before ellipsis; everything else keeps the original single-line
  /// layout. Values other than 1 also let the row grow past its fixed height.
  final int? subtitleMaxLines;
  final String? value;

  /// Optional live value: when [valueListenable] fires, the trailing text is
  /// recomputed by [valueResolver]. Used by the Node.js plugin row so an
  /// install performed on the sub-page updates the parent immediately.
  final ValueListenable? valueListenable;
  final String Function()? valueResolver;

  /// 右侧换成自定义预览（内置徽章子页画 PNG 徽章）；与 [value] 互斥。
  final Widget? valueWidget;

  /// 1.1.9 强调色行右侧显示的是当前色点，不是文字值。
  final Color? valueDot;

  /// 可交互的尾部控件（真拖拽手柄），与 [trailingIcon]/chevron 互斥。
  final Widget? trailingWidget;

  /// Non-null renders a switch instead of the chevron.
  final bool? toggle;

  /// When non-null the switch is controlled: it shows this value and flips it
  /// via [onToggle] instead of keeping local state.
  final bool? toggleValue;

  /// Callback for a controlled switch, receives the new (flipped) value.
  final ValueChanged<bool>? onToggle;

  /// 依赖项未满足时禁用交互（不响应点击/长按），禁用样式只画在开关上，
  /// 行内文字和图标保持正常；开关值由调用方固定为关。
  final bool enabled;

  final VoidCallback? onTap;

  /// 少数行（自定义字体）沿用原版的长按删除语义。
  final VoidCallback? onLongPress;

  /// 1.1.9「导航栏」子页的入口行是裸图标，没有彩色圆底盘。
  final bool plainIcon;

  /// 组件仓库行用原版的圆角方图标，不是其他设置项的圆形图标。
  final bool squareIcon;

  /// 内置图标包这类只读行：保留原版外观，但不画手型、不响应点击/长按。
  final bool readOnly;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> with SingleTickerProviderStateMixin {
  bool _hover = false;
  bool get _isOn => widget.toggleValue ?? false;

  /// 搜索跳转定位后的高亮闪烁：淡入 → 停留 → 淡出，颜色取主题强调色。
  late final AnimationController _revealController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final Animation<double> _reveal = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 15,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 45),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 40,
    ),
  ]).animate(_revealController);

  void flashReveal() => _revealController.forward(from: 0);

  Color? _rowFill() {
    final reveal = _reveal.value;
    if (reveal > 0) {
      return Color.alphaBlend(
        LcbColors.primaryDim.withValues(alpha: 0.24 * reveal),
        LcbColors.card,
      );
    }
    return _hover ? Colors.black.withValues(alpha: 0.025) : null;
  }

  @override
  void dispose() {
    _revealController.dispose();
    super.dispose();
  }

  void _handleTap() {
    if (widget.toggle != null) {
      widget.onToggle?.call(!_isOn);
    } else {
      widget.onTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    final interactive = widget.enabled && !widget.readOnly;
    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: interactive ? (_) => setState(() => _hover = true) : null,
      onExit: interactive ? (_) => setState(() => _hover = false) : null,
      child: ClickGestureDetector(
        behavior: HitTestBehavior.opaque,
        focusDebugLabel: 'settings-row:${widget.title}',
        onTap: interactive ? _handleTap : null,
        onLongPress: interactive ? widget.onLongPress : null,
        child: AnimatedBuilder(
          animation: _reveal,
          builder: (context, child) => Container(
            // Wrapped subtitles need room to grow; fixed-height rows keep the
            // original spec so this never nudges the rest of Settings.
            height: widget.subtitleMaxLines == 1
                ? (widget.subtitle != null
                      ? LcbMetrics.settingsRowHeight
                      : LcbMetrics.settingsRowCompactHeight)
                : null,
            constraints: widget.subtitleMaxLines == 1
                ? null
                : const BoxConstraints(minHeight: LcbMetrics.settingsRowHeight),
            padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16),
            decoration: BoxDecoration(
              color: _rowFill(),
              borderRadius: BorderRadius.circular(LcbRadius.panel),
            ),
            child: child,
          ),
          child: Row(
            children: [
              if (widget.plainIcon)
                Icon(widget.icon, size: 21, color: LcbColors.text)
              else
                _IconDisc(
                  icon: widget.icon,
                  color: widget.color,
                  size: compact ? 32 : 36,
                  square: widget.squareIcon,
                ),
              SizedBox(width: compact ? 10 : 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The original's title ink sits one pixel lower inside the
                    // same box: its gap to the subtitle is 9px, ours 10.
                    Transform.translate(
                      offset: const Offset(0, 1),
                      child: LText(
                        widget.title,
                        style: TextStyle(
                          fontSize: LcbType.section,
                          fontWeight: FontWeight.w600,
                          color: LcbColors.text,
                        ),
                      ),
                    ),
                    if (widget.subtitle != null) ...[
                      const SizedBox(height: 3),
                      LText(
                        widget.subtitle!,
                        maxLines: widget.subtitleMaxLines,
                        overflow: widget.subtitleMaxLines == null
                            ? null
                            : TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: LcbType.body,
                          color: LcbColors.settingsQuiet,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.valueWidget != null) ...[
                const SizedBox(width: 12),
                widget.valueWidget!,
              ] else if (widget.valueListenable != null &&
                  widget.valueResolver != null) ...[
                const SizedBox(width: 12),
                ValueListenableBuilder(
                  valueListenable: widget.valueListenable!,
                  builder: (context, _, __) => LText(
                    widget.valueResolver!(),
                    style: TextStyle(
                      fontSize: compact ? 12.5 : 14.5,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ),
              ] else if (widget.value != null) ...[
                const SizedBox(width: 12),
                LText(
                  widget.value!,
                  style: TextStyle(
                    fontSize: compact ? 12.5 : 14.5,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
              ],
              if (widget.valueDot != null) ...[
                const SizedBox(width: 12),
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: widget.valueDot,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
              if (widget.toggle != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: _Switch(value: _isOn, enabled: widget.enabled),
                ),
              // 可交互的尾部控件（真拖拽手柄），与 chevron 互斥。
              if (widget.trailingWidget != null)
                widget.trailingWidget!
              // 什么都不做的行就不画箭头：箭头是在说「点我还有下一页」。
              else if (widget.toggle == null && widget.onTap != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    CupertinoIcons.chevron_forward,
                    size: 17,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IconDisc extends StatelessWidget {
  const _IconDisc({
    required this.icon,
    required this.color,
    this.size = 36,
    this.square = false,
  });

  final IconData icon;
  final Color color;
  final double size;
  final bool square;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square ? BorderRadius.circular(size * 0.24) : null,
      ),
      child: Icon(icon, size: size * 0.53, color: Colors.white),
    );
  }
}

/// The version line that closes the settings list, centred under the last card
/// in the original's muted secondary colour.
class _VersionFooter extends StatelessWidget {
  const _VersionFooter({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 8),
      child: Center(
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: ClickGestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                '${LcbAppInfo.name} ${LcbAppInfo.version}（${LcbAppInfo.build}）',
                style: TextStyle(
                  fontSize: LcbType.caption,
                  color: LcbColors.primary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// iOS-style switch: 50x30 track, 26px thumb, #E2E2E2 when off and the theme's
/// muted violet when on (both sampled from the original).
class _Switch extends StatelessWidget {
  const _Switch({required this.value, this.enabled = true});

  final bool value;

  /// 禁用时只把开关变淡，行本身不整体变淡。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final track = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: 50,
      height: 30,
      decoration: BoxDecoration(
        color: value ? LcbColors.primaryDim : LcbColors.switchOff,
        borderRadius: LcbRadius.pill(30),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return enabled ? track : Opacity(opacity: 0.45, child: track);
  }
}

/// 播放设置「优先字幕」行的当前值，和八选一弹框用同一套原版标签。
String _subtitleChoiceLabel(String slug) => switch (slug) {
  'zh-hans' => '简体中文',
  'zh-hant' => '繁體中文',
  'zh' => '中文（简繁皆可）',
  'en' => 'English',
  'ja' => '日本語',
  'ko' => '한국어',
  'off' => '关闭字幕',
  _ => '跟随片源',
};

/// 1x 而不是 1.0x；非整数保留最多两位小数。
String _formatRate(double rate) {
  if (rate == rate.roundToDouble()) return '${rate.round()}x';
  return '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '')}x';
}

/// Asks for one duration in seconds. Zero clears it.
///
/// Kept as a text field plus a few common values rather than a slider: people
/// know their show's intro is "about a minute and a half", and a slider would
/// make an exact 90 hard to hit.
/// 1.1.9「弹幕源」空态：图标 + 一句话 + 添加按钮，没有假的内置源列表。
class _DanmakuSourceEmptyState extends StatelessWidget {
  const _DanmakuSourceEmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Padding(
    // ignore: prefer_const_constructors
    padding: EdgeInsets.only(top: 84),
    child: Column(
      children: [
        Icon(Icons.chat_bubble_outline, size: 42, color: LcbColors.subtleLabel),
        const SizedBox(height: 18),
        LText(
          '还没有弹幕源',
          style: TextStyle(
            fontSize: LcbType.section,
            fontWeight: FontWeight.w600,
            color: LcbColors.text,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          // 说明按内容区自适应，不写死窄宽度导致宽窗口反复换行。
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: LText(
              '可以填自己部署的 LogVar 弹幕 API 地址、弹弹play 开放平台的应用凭证，或者下载一个弹幕插件直接在本机运行。播放时会按片名和集数自动匹配弹幕。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: LcbType.body,
                height: 1.5,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          key: const Key('danmaku_source_empty_add'),
          height: 42,
          child: ElevatedButton(
            onPressed: onAdd,
            style: ElevatedButton.styleFrom(
              backgroundColor: LcbColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 32),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(LcbRadius.card),
              ),
            ),
            child: const LText(
              '添加弹幕源',
              style: TextStyle(
                fontSize: LcbType.title,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// 1.1.9「备份与恢复」子页：逐类展开、逐项勾选导出、从文件恢复，下面接
/// WebDAV 手动备份、网盘凭据加密备份与观看历史单文件同步。
class _BackupRestoreSection extends StatefulWidget {
  const _BackupRestoreSection({required this.store});

  final AppStore store;

  @override
  State<_BackupRestoreSection> createState() => _BackupRestoreSectionState();
}

class _BackupRestoreSectionState extends State<_BackupRestoreSection> {
  static const _categories = <(String, String)>[
    ('资源', 'sources'),
    ('弹幕源', 'danmaku'),
    ('Trakt 追更', 'trakt'),
    ('收藏', 'favorites'),
    ('观看历史', 'history'),
    ('组件', 'pages'),
    ('外观与播放设置', 'settings'),
  ];

  final Set<String> _selected = {..._categories.map((item) => item.$2)};
  final Set<String> _excluded = <String>{};
  final Set<String> _expanded = <String>{};
  bool _busy = false;
  bool _webdavBusy = false;
  WebDavSyncConfig _webdav = const WebDavSyncConfig();
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadWebdav());
  }

  Future<void> _loadWebdav() async {
    final config = await widget.store.webdavConfig.load();
    if (!mounted) return;
    setState(() => _webdav = config);
  }

  List<BackupItem> _items(String key) => LcbBackup.items(widget.store, key);

  int _includedBytes(String key) => _items(key)
      .where((item) => !_excluded.contains(item.key))
      .fold<int>(0, (sum, item) => sum + item.bytes);

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _subtitle(String key) {
    final items = _items(key);
    if (items.isEmpty) return '0 项';
    final removed = items.where((item) => _excluded.contains(item.key)).length;
    final size = _fmtBytes(_includedBytes(key));
    final suffix = removed == 0 ? '' : ' · 已去掉 $removed 项';
    if (key == 'settings') return '当前设置 · $size$suffix';
    return '${items.length} 项 · $size$suffix';
  }

  int get _totalBytes {
    var total = 0;
    for (final (_, key) in _categories) {
      if (_selected.contains(key)) total += _includedBytes(key);
    }
    return total;
  }

  Future<void> _export() async {
    if (_busy) return;
    // 让用户自己挑落盘位置：原版默认目录藏得太深，导出完根本找不到文件。
    final location = await getSaveLocation(
      suggestedName: LcbBackup.suggestedFileName(),
      acceptedTypeGroups: const [
        XTypeGroup(label: '备份文件', extensions: ['json']),
      ],
    );
    if (location == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await LcbBackup.write(
        widget.store,
        categories: _selected,
        excluded: _excluded,
        path: location.path,
      );
      if (!mounted) return;
      _toast(
        '已导出 ${file.name}（${file.sizeLabel}）\n${file.path}',
        duration: const Duration(seconds: 6),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = '备份失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '备份文件', extensions: ['json']),
      ],
    );
    if (file == null || !mounted) return;
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '恢复这个备份？',
      message: '当前的源、收藏与观看历史会被 ${file.name} 覆盖，无法撤销。',
      confirmLabel: '恢复',
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await LcbBackup.restore(widget.store, file.path);
      if (!mounted) return;
      _toast('已从 ${file.name} 恢复');
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = '恢复失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), duration: duration));
  }

  Future<void> _openWebdavConfig() async {
    final updated = await showRemoteDialog<WebDavSyncConfig>(
      context: context,
      builder: (_) => _WebDavConfigDialog(current: _webdav),
    );
    if (updated == null || !mounted) return;
    await widget.store.historySync.setConfig(updated);
    if (!mounted) return;
    setState(() => _webdav = updated);
    _toast('WebDAV 服务器已保存');
    if (updated.autoSyncHistory) widget.store.historySync.kick();
  }

  bool _requireWebdav() {
    if (_webdav.isConfigured) return true;
    _toast('请先配置 WebDAV 服务器');
    return false;
  }

  Future<void> _uploadWebdav() async {
    if (_busy || _webdavBusy || !_requireWebdav()) return;
    setState(() {
      _webdavBusy = true;
      _error = null;
    });
    try {
      final bundle = LcbBackup.buildBundle(
        widget.store,
        categories: _selected,
        excluded: _excluded,
      );
      // When credential backup is on, mount credentials live only in the
      // encrypted file, never in the plain backup bundle.
      final payload = _webdav.credentialBackup
          ? CredentialBackup.stripCredentials(bundle)
          : bundle;
      final file = await WebDavBackup.upload(
        widget.store,
        _webdav,
        bundle: payload,
      );
      var credentials = 0;
      if (_webdav.credentialBackup) {
        credentials = await CredentialBackup.upload(
          widget.store,
          _webdav,
          CredentialBackup.passphraseOf(_webdav),
        );
      }
      if (!mounted) return;
      _toast(
        credentials > 0
            ? '已上传 ${file.name}（${_fmtBytes(file.size)}），并加密备份 $credentials 个凭据'
            : '已上传 ${file.name}（${_fmtBytes(file.size)}）',
      );
    } on CredentialDecryptException catch (e) {
      if (!mounted) return;
      setState(() => _error = '凭据备份失败：${e.message}');
    } on WebDavSyncException catch (e) {
      if (!mounted) return;
      setState(() => _error = '上传失败：${e.message}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '上传失败：$e');
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  Future<void> _restoreWebdav() async {
    if (_busy || _webdavBusy || !_requireWebdav()) return;
    setState(() {
      _webdavBusy = true;
      _error = null;
    });
    try {
      final files = await WebDavBackup.list(_webdav);
      if (!mounted) return;
      if (files.isEmpty) {
        _toast('WebDAV 上没有备份文件');
        return;
      }
      final picked = await showLcbChoiceDialog<String>(
        context: context,
        title: '从 WebDAV 恢复',
        options: [
          for (final file in files)
            (
              value: file.name,
              label: file.name,
              hint: '${_fmtBytes(file.size)} · ${_fmtDate(file.modified)}',
            ),
        ],
        isCurrent: (_) => false,
        showCheck: false,
      );
      if (picked == null || !mounted) return;
      await _restoreWebdavFile(picked);
    } on WebDavSyncException catch (e) {
      if (!mounted) return;
      setState(() => _error = '读取失败：${e.message}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '读取失败：$e');
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  Future<void> _restoreWebdavFile(String name) async {
    final picked = await showRemoteDialog<Set<String>>(
      context: context,
      builder: (_) => const _WebDavRestoreScopeDialog(categories: _categories),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final all = picked.length == _categories.length;
    final labels = [
      for (final (label, key) in _categories)
        if (picked.contains(key)) label,
    ];
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '恢复这个备份？',
      message: all
          ? '当前的源、收藏与观看历史会被 $name 覆盖，无法撤销。'
          : '将只恢复选中的 ${picked.length} 类（${labels.join('、')}），其余数据保持不变。',
      confirmLabel: '恢复',
    );
    if (confirmed != true || !mounted) return;
    setState(() => _webdavBusy = true);
    try {
      await WebDavBackup.restore(
        widget.store,
        _webdav,
        name,
        categories: all ? null : picked,
      );
      if (!mounted) return;
      _toast('已从 $name 恢复');
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } on WebDavSyncException catch (e) {
      if (!mounted) return;
      setState(() => _error = '恢复失败：${e.message}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '恢复失败：$e');
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  Future<void> _toggleCredentialBackup(bool value) async {
    if (value && !_requireWebdav()) return;
    final updated = _webdav.copyWith(credentialBackup: value);
    await widget.store.historySync.setConfig(updated);
    if (!mounted) return;
    setState(() => _webdav = updated);
    _toast(value ? '已开启网盘凭据加密备份，上传时主备份将不含明文凭据' : '已关闭网盘凭据加密备份');
  }

  Future<void> _restoreCredentials() async {
    if (_webdavBusy || !_requireWebdav()) return;
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '从 WebDAV 恢复网盘凭据？',
      message:
          '将用当前服务器配置的凭据备份密码解密，'
          '并把 lcb-credentials.json 里的账号、密码与 Token 写回对应资源。',
      confirmLabel: '恢复',
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _webdavBusy = true;
      _error = null;
    });
    try {
      final count = await CredentialBackup.restore(
        widget.store,
        _webdav,
        CredentialBackup.passphraseOf(_webdav),
      );
      if (!mounted) return;
      _toast('已从 WebDAV 恢复 $count 个网盘凭据');
    } on CredentialDecryptException catch (e) {
      if (!mounted) return;
      setState(() => _error = '恢复凭据失败：${e.message}');
    } on WebDavSyncException catch (e) {
      if (!mounted) return;
      setState(() => _error = '恢复凭据失败：${e.message}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '恢复凭据失败：$e');
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  Future<void> _toggleHistorySync(bool value) async {
    if (!value && !_webdav.isConfigured) {
      _toast('请先配置 WebDAV 服务器');
      return;
    }
    if (value && !_requireWebdav()) return;
    final updated = _webdav.copyWith(autoSyncHistory: value);
    await widget.store.historySync.setConfig(updated);
    if (!mounted) return;
    setState(() => _webdav = updated);
    if (value) widget.store.historySync.kick();
    _toast(value ? '已开启观看历史自动同步' : '已关闭观看历史自动同步');
  }

  Future<void> _syncHistoryNow() async {
    if (_webdavBusy || !_requireWebdav()) return;
    setState(() => _webdavBusy = true);
    try {
      final result = await widget.store.historySync.syncNow(force: true);
      if (!mounted) return;
      switch (result.status) {
        case HistorySyncStatus.synced:
          _toast('观看历史已同步（${result.entries} 条）');
        case HistorySyncStatus.failed:
          _toast(result.message, duration: const Duration(seconds: 4));
        case HistorySyncStatus.skipped:
          _toast(result.message);
      }
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  Future<void> _toggleCollectionSync(bool value) async {
    if (value && !_requireWebdav()) return;
    final updated = _webdav.copyWith(autoSyncCollections: value);
    await widget.store.collectionSync.setConfig(updated);
    if (!mounted) return;
    setState(() => _webdav = updated);
    if (value) widget.store.collectionSync.kick();
    _toast(value ? '已开启收藏与追更自动同步' : '已关闭收藏与追更自动同步');
  }

  Future<void> _syncCollectionsNow() async {
    if (_webdavBusy || !_requireWebdav()) return;
    setState(() => _webdavBusy = true);
    try {
      final result = await widget.store.collectionSync.syncNow(force: true);
      if (!mounted) return;
      switch (result.status) {
        case CollectionSyncStatus.synced:
          _toast('收藏与追更已同步（${result.favorites} 收藏 · ${result.follows} 追更）');
        case CollectionSyncStatus.failed:
          _toast(result.message, duration: const Duration(seconds: 4));
        case CollectionSyncStatus.skipped:
          _toast(result.message);
      }
    } finally {
      if (mounted) setState(() => _webdavBusy = false);
    }
  }

  String _fmtDate(DateTime? time) {
    if (time == null) return '时间未知';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupLabel('导出到文件 · 约 ${_fmtBytes(_totalBytes)}'),
        _Card(
          child: Column(
            children: [
              for (var i = 0; i < _categories.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: LcbColors.cardDivider,
                  ),
                _BackupCategoryRow(
                  title: _categories[i].$1,
                  subtitle: _subtitle(_categories[i].$2),
                  enabled: _selected.contains(_categories[i].$2),
                  expanded: _expanded.contains(_categories[i].$2),
                  expandable: _items(_categories[i].$2).isNotEmpty,
                  onExpand: () => setState(() {
                    if (!_expanded.add(_categories[i].$2)) {
                      _expanded.remove(_categories[i].$2);
                    }
                  }),
                  onChanged: (value) => setState(() {
                    if (value) {
                      _selected.add(_categories[i].$2);
                    } else {
                      _selected.remove(_categories[i].$2);
                    }
                  }),
                ),
                if (_expanded.contains(_categories[i].$2))
                  ..._expandedRows(_categories[i].$2),
              ],
            ],
          ),
        ),
        const _Note(
          '点一类可以展开，看里面每一项占多大，单独去掉不需要的（比如很大的本地包）。'
          '备份文件里的 Emby 密码和网盘凭据是明文保存的，请不要把它发给别人。',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ClickGestureDetector(
            onTap: _busy ? null : _export,
            behavior: HitTestBehavior.opaque,
            child: Container(
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _busy ? LcbColors.primaryContainer : LcbColors.primary,
                borderRadius: BorderRadius.circular(LcbRadius.control),
              ),
              child: LText(
                _busy ? '导出中…' : '导出备份',
                style: const TextStyle(
                  fontSize: LcbType.subtitle,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: LText(
              _error!,
              style: TextStyle(fontSize: LcbType.body, color: LcbColors.sysRed),
            ),
          ),
        ],
        const SizedBox(height: 18),
        const _GroupLabel('从文件恢复'),
        _Group(
          rows: [
            _Row(
              icon: CupertinoIcons.folder_open,
              color: LcbColors.sysBlue,
              title: '选择备份文件',
              onTap: _busy ? null : _restore,
            ),
          ],
        ),
        const _Note('只会新增本机没有的内容，不会删除或覆盖已有的资源和收藏。'),
        const SizedBox(height: 10),
        const _GroupLabel('WebDAV 备份与恢复'),
        _Group(
          rows: [
            _Row(
              icon: Icons.cloud_outlined,
              color: LcbColors.sysPurple,
              title: '服务器配置',
              value: _webdav.summary,
              onTap: _openWebdavConfig,
            ),
            _Row(
              icon: CupertinoIcons.cloud_upload,
              color: LcbColors.sysGreen,
              title: '上传备份',
              onTap: _uploadWebdav,
            ),
            _Row(
              icon: CupertinoIcons.cloud_download,
              color: LcbColors.sysBlue,
              title: '从 WebDAV 恢复',
              onTap: _restoreWebdav,
            ),
            _Row(
              icon: CupertinoIcons.lock_shield,
              color: LcbColors.sysOrange,
              title: '网盘凭据备份',
              subtitle: '上传备份时加密备份各网账号、密码与 Token，主备份不留明文',
              toggle: true,
              toggleValue: _webdav.credentialBackup,
              onToggle: _toggleCredentialBackup,
            ),
            _Row(
              icon: CupertinoIcons.arrow_up_circle,
              color: LcbColors.sysBlue,
              title: '从 WebDAV 恢复网盘凭据',
              onTap: _restoreCredentials,
            ),
          ],
        ),
        const _Note(
          '使用上方勾选的类别上传备份；恢复时仍可单独选择类别。WebDAV 账号只保存在本机。'
          '开启「网盘凭据备份」后，凭据以 AES-256-GCM 存成 lcb-credentials.json，'
          '加密密码留空时沿用 WebDAV 密码，换设备填同一个账号即可恢复。',
        ),
        const SizedBox(height: 10),
        const _GroupLabel('观看历史自动同步'),
        _Group(
          rows: [
            _Row(
              icon: CupertinoIcons.clock_fill,
              color: LcbColors.sysOrange,
              title: '自动同步观看历史',
              subtitle: _webdav.isConfigured
                  ? '只同步 history-sync.json，按较新进度合并'
                  : '先在上面配置 WebDAV 服务器',
              toggle: true,
              toggleValue: _webdav.autoSyncHistory,
              onToggle: _toggleHistorySync,
            ),
            _Row(
              icon: CupertinoIcons.refresh_circled,
              color: LcbColors.sysGreen,
              title: '立即同步观看历史',
              onTap: _syncHistoryNow,
            ),
          ],
        ),
        const _Note(
          '开启后，打开应用、回到应用、看完退出播放、退到后台时，以及开着应用每 3 分钟，'
          '只把观看历史这一个小文件和 WebDAV 上的合并后传回，不是整份备份。'
          '安卓、电脑、iPhone / iPad 各自填同一个 WebDAV 文件夹并都打开这个开关，'
          '进度就能接着看；删掉的记录不会被同步回来。'
          '同步按资源标识合并，不同设备上的资源需先安装同一份源。',
        ),
        const SizedBox(height: 10),
        const _GroupLabel('收藏与追更自动同步'),
        _Group(
          rows: [
            _Row(
              icon: CupertinoIcons.heart_fill,
              color: LcbColors.sysPink,
              title: '自动同步收藏与追更',
              subtitle: _webdav.isConfigured
                  ? '只同步 collection-sync.json，按资源标识合并'
                  : '先在上面配置 WebDAV 服务器',
              toggle: true,
              toggleValue: _webdav.autoSyncCollections,
              onToggle: _toggleCollectionSync,
            ),
            _Row(
              icon: CupertinoIcons.arrow_2_circlepath,
              color: LcbColors.sysGreen,
              title: '立即同步收藏与追更',
              onTap: _syncCollectionsNow,
            ),
          ],
        ),
        const _Note(
          '收藏、收藏夹顺序、Trakt / Bangumi 追更与短剧追更合并进 collection-sync.json，'
          '与观看历史一样按资源标识取较新写入、用删除墓碑防止删掉的记录复活。'
          '各平台的登录 Token 只留本机，不进同步文件；换设备需各自登录追更账号。',
        ),
      ],
    );
  }

  /// The rows revealed under an expanded category: a bulk row followed by one
  /// line per real item. Every checkbox writes into the export filter.
  List<Widget> _expandedRows(String key) {
    final items = _items(key);
    final allIncluded = items.every((item) => !_excluded.contains(item.key));
    return [
      Divider(
        height: 1,
        indent: 16,
        endIndent: 16,
        color: LcbColors.cardDivider,
      ),
      ClickGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          if (allIncluded) {
            for (final item in items) {
              _excluded.add(item.key);
            }
          } else {
            _excluded.removeWhere((itemKey) => itemKey.startsWith('$key:'));
          }
        }),
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: LText(
                    allIncluded ? '去掉全部' : '全部保留',
                    style: TextStyle(
                      fontSize: LcbType.title,
                      color: LcbColors.text,
                    ),
                  ),
                ),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 15,
                  color: LcbColors.settingsQuiet,
                ),
              ],
            ),
          ),
        ),
      ),
      for (final item in items) ...[
        Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: LcbColors.cardDivider,
        ),
        _BackupItemRow(
          item: item,
          included: !_excluded.contains(item.key),
          onTap: () => setState(() {
            if (!_excluded.add(item.key)) _excluded.remove(item.key);
          }),
        ),
      ],
    ];
  }
}

class _BackupCategoryRow extends StatelessWidget {
  const _BackupCategoryRow({
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.expanded,
    required this.expandable,
    required this.onExpand,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool enabled;
  final bool expanded;
  final bool expandable;
  final VoidCallback onExpand;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: ClickGestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: expandable ? onExpand : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LText(
                    title,
                    style: TextStyle(
                      fontSize: LcbType.subtitle,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  LText(
                    subtitle,
                    style: TextStyle(
                      fontSize: LcbType.label,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expandable)
            ClickGestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onExpand,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 15,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ),
          ClickGestureDetector(
            onTap: () => onChanged(!enabled),
            behavior: HitTestBehavior.opaque,
            child: _Switch(value: enabled),
          ),
        ],
      ),
    ),
  );
}

/// One item under an expanded backup category. The leading circle is a real
/// checkbox: filled purple with a tick when included, hollow when removed.
class _BackupItemRow extends StatelessWidget {
  const _BackupItemRow({
    required this.item,
    required this.included,
    required this.onTap,
  });

  final BackupItem item;
  final bool included;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ClickGestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Icon(
                included
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.circle,
                size: 20,
                color: included
                    ? LcbColors.primaryDim
                    : LcbColors.settingsQuiet,
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LText(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.title,
                      fontWeight: FontWeight.w500,
                      color: LcbColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  LText(
                    item.detail.isEmpty
                        ? item.sizeLabel
                        : '${item.sizeLabel} · ${item.detail}',
                    style: TextStyle(
                      fontSize: LcbType.label,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 源图标包 — the originally dead row now opens a real ZIP importer.
///
/// Everything here is local: a pack never talks to the network, and an icon
/// already applied to a resource is copied out of the pack first, so deleting
/// a pack cannot break a card (原版「已经设置到资源上的图标已单独保存」).
class _IconPacksSection extends StatefulWidget {
  const _IconPacksSection({super.key});

  @override
  State<_IconPacksSection> createState() => _IconPacksSectionState();
}

class _IconPacksSectionState extends State<_IconPacksSection> {
  List<IconPack> _packs = const [];
  int _builtinIconCount = 0;
  String? _builtinPackName;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final packs = IconPacks.load();
    // 原版把随包分发的「派大星图标包」也列在这里；数量读真实清单，
    // 清单损坏时就不画这一行，绝不写一个写死的 39。
    final builtinCount = (await loadAppIcons()).length;
    final builtinName = await loadAppIconPackName();
    if (!mounted) return;
    setState(() {
      _packs = packs;
      _builtinIconCount = builtinCount;
      _builtinPackName = builtinName;
    });
  }

  Future<void> _import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'ZIP', extensions: ['zip']),
      ],
    );
    if (file == null) return;
    if (!mounted) return;
    setState(() => _busy = true);
    String message;
    try {
      final pack = await IconPacks.importZip(file.path);
      message = '${pack.count} 个图标 · ${pack.name}';
    } on IconPackException catch (error) {
      message = error.message;
    } on Object {
      message = '图标包读取失败';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
    await _reload();
  }

  Future<void> _rename(IconPack pack) async {
    final name = await showRemoteDialog<String>(
      context: context,
      builder: (_) => _IconPackNameDialog(current: pack.name),
    );
    if (name == null) return;
    try {
      await IconPacks.rename(pack.id, name);
      if (!mounted) return;
      setState(() => _message = '图标包名称已保存');
      await _reload();
    } on IconPackException catch (error) {
      if (!mounted) return;
      setState(() => _message = error.message);
    }
  }

  Future<void> _delete(IconPack pack) async {
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '删除图标包',
      message:
          '将删除这个图标包的 ${pack.count} 个图标。\n'
          '已经设置到资源上的图标已单独保存，不受影响。',
      confirmLabel: '删除',
    );
    if (confirmed != true) return;
    await IconPacks.delete(pack.id);
    if (!mounted) return;
    setState(() => _message = '图标包已删除');
    await _reload();
  }

  /// 页头「+」先弹 1.1.9 的二选一：本地 ZIP / JSON 链接。
  Future<void> importPacks() async {
    final picked = await showLcbChoiceDialog<String>(
      context: context,
      title: '导入源图标包',
      options: const [
        (value: 'zip', label: '从本地 ZIP 导入', hint: null),
        (value: 'url', label: '从 JSON 链接导入', hint: null),
      ],
      isCurrent: (_) => false,
    );
    if (picked == 'zip') {
      await _import();
    } else if (picked == 'url') {
      await _importFromUrl();
    }
  }

  Future<void> _importFromUrl() async {
    final url = await showRemoteDialog<String>(
      context: context,
      builder: (_) => const _IconPackUrlDialog(),
    );
    if (url == null || url.trim().isEmpty) return;
    _toast('JSON 链接导入尚未接入');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final builtinName = _builtinPackName?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupLabel('图标包'),
        if (_builtinIconCount > 0) ...[
          _Group(
            rows: [
              _Row(
                icon: CupertinoIcons.square_stack_3d_down_right,
                color: LcbColors.sysPurple,
                title: builtinName.isEmpty ? '内置图标包' : builtinName,
                subtitle: '$_builtinIconCount 个图标 · 内置',
                readOnly: true,
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (_packs.isEmpty && _builtinIconCount == 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 18),
            child: LText(
              '还没有图标包',
              style: TextStyle(
                fontSize: LcbType.title,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ),
        for (final pack in _packs) ...[
          _Group(
            rows: [
              _Row(
                icon: CupertinoIcons.square_stack_3d_down_right,
                color: LcbColors.sysPurple,
                title: pack.name.isEmpty ? '未命名图标包' : pack.name,
                subtitle: '${pack.count} 个图标 · 本机',
                value: _busy ? '导入中' : null,
                onTap: () => _rename(pack),
                onLongPress: () => _delete(pack),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        const _Note('ZIP 图标保存在本机，链接图标按需联网加载，编辑资源时选“图标包”即可使用。'),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
            child: LText(
              _message!,
              key: const ValueKey('icon-pack-message'),
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                color: LcbColors.sysBlue,
              ),
            ),
          ),
      ],
    );
  }
}

/// 1.1.9「从链接导入图标包」：浅灰链接输入框 + 整条紫色「读取图标包」。
class _IconPackUrlDialog extends StatefulWidget {
  const _IconPackUrlDialog();

  @override
  State<_IconPackUrlDialog> createState() => _IconPackUrlDialogState();
}

class _IconPackUrlDialogState extends State<_IconPackUrlDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LcbDialogShell(
    title: '从链接导入图标包',
    bottomPadding: 20,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: LcbColors.dialogField,
            borderRadius: BorderRadius.circular(LcbRadius.card),
          ),
          child: TextField(
            controller: _controller,
            autofocus: true,
            maxLines: 1,
            decoration: InputDecoration(
              hintText: 'https://.../icons.json',
              hintStyle: TextStyle(
                fontSize: LcbType.title,
                color: LcbColors.fieldHint,
              ),
              prefixIcon: Icon(
                Icons.link,
                size: 17,
                color: LcbColors.fieldHint,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
            style: TextStyle(
              fontSize: LcbType.title,
              color: LcbColors.dialogTitle,
            ),
          ),
        ),
        const SizedBox(height: 16),
        LcbDialogButton(
          label: '读取图标包',
          onPressed: () {
            final value = _controller.text.trim();
            if (value.isNotEmpty) Navigator.of(context).pop(value);
          },
        ),
      ],
    ),
  );
}

/// 1.1.9「WebDAV 服务器配置」弹框：地址 / 用户名 / 密码 / 目录，
/// 保存前可先测试连接；账号只写进本机 prefs，不进任何备份文件。
class _WebDavConfigDialog extends StatefulWidget {
  const _WebDavConfigDialog({required this.current});

  final WebDavSyncConfig current;

  @override
  State<_WebDavConfigDialog> createState() => _WebDavConfigDialogState();
}

class _WebDavConfigDialogState extends State<_WebDavConfigDialog> {
  late final TextEditingController _url = TextEditingController(
    text: widget.current.url,
  );
  late final TextEditingController _username = TextEditingController(
    text: widget.current.username,
  );
  late final TextEditingController _password = TextEditingController(
    text: widget.current.password,
  );
  late final TextEditingController _folder = TextEditingController(
    text: widget.current.folder,
  );
  late final TextEditingController _credentialPassphrase =
      TextEditingController(text: widget.current.credentialPassphrase);
  bool _testing = false;
  String? _status;

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _folder.dispose();
    _credentialPassphrase.dispose();
    super.dispose();
  }

  WebDavSyncConfig _buildConfig() => WebDavSyncConfig(
    url: _url.text.trim(),
    username: _username.text.trim(),
    password: _password.text,
    folder: _folder.text.trim().isEmpty ? 'LaiCuiBa' : _folder.text.trim(),
    autoSyncHistory: widget.current.autoSyncHistory,
    credentialBackup: widget.current.credentialBackup,
    credentialPassphrase: _credentialPassphrase.text,
  );

  Widget _field(
    TextEditingController controller,
    String hint, {
    bool obscure = false,
    Key? key,
  }) => LcbDialogField(
    key: key,
    controller: controller,
    hint: hint,
    obscureText: obscure,
  );

  Future<void> _test() async {
    if (_testing) return;
    final candidate = _buildConfig();
    if (!candidate.isConfigured) {
      setState(() => _status = '请填写服务器地址、账号和密码');
      return;
    }
    setState(() {
      _testing = true;
      _status = '正在连接…';
    });
    final client = WebDavSyncClient(config: candidate);
    try {
      await client.testConnection();
      if (!mounted) return;
      setState(() => _status = '连接成功');
    } on WebDavSyncException catch (e) {
      if (!mounted) return;
      setState(() => _status = e.message);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _status = '连接失败：$e');
    } finally {
      client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) => LcbDialogShell(
    title: 'WebDAV 服务器配置',
    bottomPadding: 20,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        _field(
          _url,
          'https://dav.example.com/dav/',
          key: const Key('webdav_url'),
        ),
        const SizedBox(height: 10),
        _field(_username, '用户名', key: const Key('webdav_username')),
        const SizedBox(height: 10),
        _field(
          _password,
          '密码 / 应用密码',
          obscure: true,
          key: const Key('webdav_password'),
        ),
        const SizedBox(height: 10),
        _field(_folder, '备份目录，默认 LaiCuiBa', key: const Key('webdav_folder')),
        const SizedBox(height: 10),
        _field(
          _credentialPassphrase,
          '凭据加密密码（留空用 WebDAV 密码）',
          obscure: true,
          key: const Key('webdav_credential_passphrase'),
        ),
        if (_status != null) ...[
          const SizedBox(height: 10),
          LText(
            _status!,
            style: TextStyle(
              fontSize: LcbType.body,
              color: _status == '连接成功' ? LcbColors.sysGreen : LcbColors.sysRed,
            ),
          ),
        ],
        const SizedBox(height: 16),
        LcbDialogButton(
          label: _testing ? '正在测试…' : '测试连接',
          height: 44,
          fill: LcbColors.dialogField,
          foreground: LcbColors.dialogTitle,
          onPressed: _testing ? null : _test,
        ),
        const SizedBox(height: 10),
        LcbDialogButton(
          label: '保存',
          onPressed: () {
            final candidate = _buildConfig();
            if (!candidate.isConfigured) {
              setState(() => _status = '请填写有效的服务器地址、账号和密码');
              return;
            }
            Navigator.of(context).pop(candidate);
          },
        ),
      ],
    ),
  );
}

/// 1.1.9「从 WebDAV 恢复」的类别勾选弹框：和上方导出一样可多选，
/// 只把勾上的类别写回，未勾类别保持本机现状。
class _WebDavRestoreScopeDialog extends StatefulWidget {
  const _WebDavRestoreScopeDialog({required this.categories});

  final List<(String, String)> categories;

  @override
  State<_WebDavRestoreScopeDialog> createState() =>
      _WebDavRestoreScopeDialogState();
}

class _WebDavRestoreScopeDialogState extends State<_WebDavRestoreScopeDialog> {
  late final Set<String> _picked = {
    for (final (_, key) in widget.categories) key,
  };

  void _toggle(String key) => setState(() {
    if (!_picked.add(key)) _picked.remove(key);
  });

  @override
  Widget build(BuildContext context) => LcbDialogShell(
    title: '恢复哪些类别？',
    bottomPadding: 20,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: LcbColors.dialogGroup,
            borderRadius: BorderRadius.circular(LcbRadius.sheet),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.categories.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: LcbColors.cardDivider,
                  ),
                ClickGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggle(widget.categories[i].$2),
                  child: SizedBox(
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Icon(
                            _picked.contains(widget.categories[i].$2)
                                ? CupertinoIcons.check_mark_circled_solid
                                : CupertinoIcons.circle,
                            size: 18,
                            color: _picked.contains(widget.categories[i].$2)
                                ? LcbColors.primaryDim
                                : LcbColors.settingsQuiet,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: LText(
                              widget.categories[i].$1,
                              style: TextStyle(
                                fontSize: LcbType.subtitle,
                                color: LcbColors.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        LcbDialogButton(
          label: _picked.length == widget.categories.length ? '全不选' : '全选',
          height: 44,
          fill: LcbColors.dialogField,
          foreground: LcbColors.dialogTitle,
          onPressed: () => setState(() {
            if (_picked.length == widget.categories.length) {
              _picked.clear();
            } else {
              _picked.addAll(widget.categories.map((item) => item.$2));
            }
          }),
        ),
        const SizedBox(height: 10),
        LcbDialogButton(
          label: '恢复所选（${_picked.length} 类）',
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.of(context).pop(Set<String>.from(_picked)),
        ),
      ],
    ),
  );
}

/// 强调色弹框色板断言锚点；argb=0 是默认内置紫项。
Key accentSwatchKey(int argb) => ValueKey('accent_swatch_$argb');

/// 「命名图标包」弹框断言锚点。
const iconPackNameShellKey = Key('icon_pack_name_shell');
const iconPackNameCloseKey = Key('icon_pack_name_close');
const iconPackNameFieldKey = Key('icon_pack_name_field');
const iconPackNameConfirmKey = Key('icon_pack_name_confirm');

class _IconPackNameDialog extends StatefulWidget {
  const _IconPackNameDialog({required this.current});

  final String current;

  @override
  State<_IconPackNameDialog> createState() => _IconPackNameDialogState();
}

class _IconPackNameDialogState extends State<_IconPackNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return LcbDialogShell(
      shellKey: iconPackNameShellKey,
      closeKey: iconPackNameCloseKey,
      title: '命名图标包',
      bottomPadding: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Container(
            key: iconPackNameFieldKey,
            height: 49,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: LcbColors.dialogField,
              borderRadius: BorderRadius.circular(LcbRadius.field),
            ),
            child: TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 1,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: '图标包名称',
                labelStyle: TextStyle(
                  fontSize: LcbType.title,
                  color: LcbColors.dialogQuiet,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        icon: Icon(
                          Icons.cancel,
                          size: 17,
                          color: LcbColors.quietLabel,
                        ),
                        onPressed: () => setState(() => _controller.clear()),
                      ),
              ),
              style: TextStyle(
                fontSize: LcbType.title,
                color: LcbColors.dialogTitle,
              ),
            ),
          ),
          const SizedBox(height: 22),
          LcbDialogButton(
            key: iconPackNameConfirmKey,
            label: '保存',
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}

/// 1.1.9「首页平台字数限制」弹框：标题右上 ×、一个带清除按钮的输入框、
/// 底部整条「完成」。原版没有「取消/保存」双按钮，也没有字段标签。
class _PlatformLimitDialog extends StatefulWidget {
  const _PlatformLimitDialog({required this.current});

  final String current;

  @override
  State<_PlatformLimitDialog> createState() => _PlatformLimitDialogState();
}

class _PlatformLimitDialogState extends State<_PlatformLimitDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LcbDialogShell(
      title: '首页平台字数限制',
      width: 480,
      child: Padding(
        padding: const EdgeInsets.only(top: LcbDialogShell.titleGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                filled: true,
                fillColor: LcbColors.altFieldFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(LcbRadius.control),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.cancel, size: 17, color: Colors.grey),
                  onPressed: () => _controller.clear(),
                ),
              ),
            ),
            const SizedBox(height: 22),
            LcbDialogButton(
              label: '完成',
              onPressed: () => Navigator.of(context).pop(_controller.text),
            ),
          ],
        ),
      ),
    );
  }
}

/// 组件「从地址导入」弹框的样式断言锚点。
const widgetAddressDialogShellKey = Key('widget_address_dialog_shell');
const widgetAddressDialogCloseKey = Key('widget_address_dialog_close');
const widgetAddressDialogConfirmKey = Key('widget_address_dialog_confirm');
const widgetAddressDialogFieldKey = Key('widget_address_dialog_field');

/// 1.1.9「组件 → 从地址导入」弹框：说明 + 带链接图标的输入框 + 整条「安装」。
/// 与自定义页面里的「导入组件仓库」共用 [LcbDialogShell] 统一外壳，不再单拼裸 Dialog。
class _WidgetAddressDialog extends StatefulWidget {
  const _WidgetAddressDialog();

  @override
  State<_WidgetAddressDialog> createState() => _WidgetAddressDialogState();
}

class _WidgetAddressDialogState extends State<_WidgetAddressDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LcbDialogShell(
      shellKey: widgetAddressDialogShellKey,
      closeKey: widgetAddressDialogCloseKey,
      title: '从地址导入',
      bottomPadding: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Text(
            '填写组件脚本（.js / .rex）的地址，也可以是列出多个组件地址的 JSON 仓库索引。'
            'REXENC 模块会提交到 Rex 解密服务自动处理。只安装来源可信的组件：组件可以访问网络。',
            style: TextStyle(
              fontSize: LcbType.body,
              height: 1.45,
              color: LcbColors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            key: widgetAddressDialogFieldKey,
            height: 48,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: LcbColors.dialogField,
              borderRadius: BorderRadius.circular(LcbRadius.card),
            ),
            child: TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 1,
              decoration: InputDecoration(
                hintText: 'https://example.com/widgets/demo.js',
                hintStyle: TextStyle(
                  fontSize: LcbType.title,
                  color: LcbColors.fieldHint,
                ),
                icon: Icon(Icons.link, size: 17, color: LcbColors.quietLabel),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              style: TextStyle(
                fontSize: LcbType.title,
                color: LcbColors.dialogTitle,
              ),
            ),
          ),
          const SizedBox(height: 22),
          LcbDialogButton(
            key: widgetAddressDialogConfirmKey,
            label: '安装',
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          ),
        ],
      ),
    );
  }
}

/// 1.1.9「外观 → 语言」专用弹框。尺寸、圆角和分隔线缩进按原版截图取样：
/// 白色外壳 560 宽、浅灰分组列表 526 宽、七行各 50 高，选中勾用原版的淡紫。
const aiTranslationDialogShellKey = Key('ai_translation_dialog_shell');
const aiTranslationDialogCloseKey = Key('ai_translation_dialog_close');
const aiTranslationDialogConfirmKey = Key('ai_translation_dialog_confirm');

class _AiTranslationDialog extends StatefulWidget {
  const _AiTranslationDialog({required this.store});

  final AppStore store;

  @override
  State<_AiTranslationDialog> createState() => _AiTranslationDialogState();
}

class _AiTranslationDialogState extends State<_AiTranslationDialog> {
  late final _base = TextEditingController(
    text: widget.store.settings.aiBaseUrl,
  );
  late final _model = TextEditingController(
    text: widget.store.settings.aiModel,
  );
  late final _key = TextEditingController(text: widget.store.settings.aiApiKey);
  late final _lang = TextEditingController(
    text: widget.store.settings.aiTargetLang,
  );

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    _lang.dispose();
    super.dispose();
  }

  Widget _field({
    required String label,
    String? hint,
    required TextEditingController controller,
    bool obscure = false,
  }) => Container(
    height: 49,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: LcbColors.dialogField,
      borderRadius: BorderRadius.circular(LcbRadius.field),
    ),
    child: TextField(
      controller: controller,
      obscureText: obscure,
      maxLines: 1,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(
          fontSize: LcbType.title,
          color: LcbColors.dialogQuiet,
        ),
        border: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.zero,
      ),
      style: TextStyle(fontSize: LcbType.title, color: LcbColors.dialogTitle),
    ),
  );

  void _save() {
    widget.store.updateSettings(
      widget.store.settings.copyWith(
        aiBaseUrl: _base.text.trim(),
        aiModel: _model.text.trim(),
        aiApiKey: _key.text.trim(),
        aiTargetLang: _lang.text.trim().isEmpty ? '简体中文' : _lang.text.trim(),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return LcbDialogShell(
      shellKey: aiTranslationDialogShellKey,
      closeKey: aiTranslationDialogCloseKey,
      title: 'AI 翻译字幕',
      bottomPadding: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          _field(
            label: '接口地址',
            hint: 'https://api.openai.com/v1',
            controller: _base,
          ),
          const SizedBox(height: 10),
          _field(label: '模型', controller: _model),
          const SizedBox(height: 10),
          _field(label: 'API Key（本机保存，翻译需填写）', controller: _key, obscure: true),
          const SizedBox(height: 10),
          _field(label: '翻译成', controller: _lang),
          const SizedBox(height: 14),
          Text(
            'Key 只保存在本机，不进备份。内核自己画字幕时拿不到文字，AI 翻译要换成 MPV 或 Exo；本客户端用的就是 MPV。'
            '图形字幕（PGS、VobSub）是图片，没有文字可翻。内封字幕要等句子出现才翻，会晚一两秒；字幕文字会发给你配置的大模型服务。',
            style: TextStyle(
              fontSize: LcbType.label,
              color: LcbColors.textSecondary,
            ),
          ),
          const SizedBox(height: 22),
          LcbDialogButton(
            key: aiTranslationDialogConfirmKey,
            label: '保存',
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}

enum _NodeInstallPhase { idle, downloading, installing, uninstalling }

/// Android-only section on the 第三方环境插件配置 page: shows the state of the
/// user-installed Node runtime (needed for 猫源) and lets the user install the
/// nodejs-mobile libnode.so, mirroring the original APK's Node install flow.
/// Never claims readiness it has not verified -- [NodeChannel.state] is the
/// single source of truth.
class _NodeRuntimeSection extends StatefulWidget {
  const _NodeRuntimeSection({this.channel, this.download});

  /// Injectable for widget tests; production uses the real MethodChannel.
  final NodeChannel? channel;

  /// Injectable for widget tests. Production downloads the official release.
  final Future<NodeState> Function()? download;

  @override
  State<_NodeRuntimeSection> createState() => _NodeRuntimeSectionState();
}

/// Test seam: the section is private to this page, but its install guard is
/// worth a widget test. Public signature keeps private row types out of the
/// page's API.
Widget nodeRuntimeSection({
  NodeChannel? channel,
  Future<NodeState> Function()? download,
}) => _NodeRuntimeSection(channel: channel, download: download);

class _NodeRuntimeSectionState extends State<_NodeRuntimeSection> {
  late final NodeChannel _node;
  NodeState? _state;
  String? _message;
  String _messageTitle = '安装失败';
  bool _busy = false;
  NodeDownloadController? _downloadController;
  _NodeInstallPhase _phase = _NodeInstallPhase.idle;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _node = widget.channel ?? NodeChannel();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final state = await _node.state();
      nodeStatus.value = state;
      if (mounted) setState(() => _state = state);
    } on Object catch (e) {
      if (mounted) setState(() => _message = '$e');
    }
  }

  Future<void> _installFromFile() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Node.js 运行环境', extensions: ['so', 'zip']),
      ],
    );
    if (file == null) return;
    setState(() {
      _busy = true;
      _message = null;
      _messageTitle = '安装失败';
    });
    try {
      final state = await _node.install(file.path);
      nodeStatus.value = state;
      if (mounted) setState(() => _state = state);
    } on Object catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<NodeState> _downloadAndInstall({
    required NodeDownloadController controller,
    required void Function(int received, int? total) onProgress,
  }) async {
    // Install into the persistent app data root, not the Android code_cache
    // that an app update wipes along with every installed runtime file.
    final targetDir = appDataRoot();
    final release = NodeRelease(
      install: _node.install,
      controller: controller,
      onProgress: onProgress,
      onInstalling: () async {
        if (mounted) setState(() => _phase = _NodeInstallPhase.installing);
      },
    );
    return release.downloadAndInstall(targetDir: targetDir);
  }

  void _reportProgress(int received, int? total) {
    if (!mounted) return;
    final value = (total != null && total > 0)
        ? (received / total).clamp(0.0, 1.0).toDouble()
        : null;
    // Rebuild only when the displayed percentage changes; a 55 MB transfer
    // otherwise calls setState for every HTTP chunk.
    final last = _progress;
    final pct = value == null ? -1 : (value * 100).round();
    final lastPct = last == null ? -1 : (last * 100).round();
    if (pct != lastPct) setState(() => _progress = value);
  }

  void _cancelDownload() => _downloadController?.cancel();

  /// 一键从官方 release（经代理前缀）下载并交给原生校验安装。
  /// 已装好或架构不支持时直接返回：再次点击不应白下 55 MB。
  Future<void> _download() async {
    final current = _state ?? await _node.state();
    if (mounted) setState(() => _state = current);
    if (!current.canDownload) return;

    final controller = NodeDownloadController();
    _downloadController = controller;
    setState(() {
      _phase = _NodeInstallPhase.downloading;
      _progress = 0;
      _message = null;
      _messageTitle = '安装失败';
    });
    try {
      final state = widget.download != null
          ? await widget.download!()
          : await _downloadAndInstall(
              controller: controller,
              onProgress: _reportProgress,
            );
      nodeStatus.value = state;
      if (mounted) setState(() => _state = state);
    } on NodeDownloadCancelled {
      // 用户主动取消不是失败：恢复待下载状态，也不要弹错误文案。
    } on Object catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      _downloadController = null;
      if (mounted) {
        setState(() {
          _phase = _NodeInstallPhase.idle;
          _progress = null;
        });
      }
    }
  }

  Future<void> _uninstall() async {
    final confirmed = await showLcbConfirmDialog(
      context: context,
      title: '卸载 Node.js 运行环境',
      message: '只删除本机已安装的 Node.js（约 60MB），已添加的资源不会受影响。',
      confirmLabel: '卸载并删除',
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _phase = _NodeInstallPhase.uninstalling;
      _message = null;
      _messageTitle = '卸载失败';
    });
    try {
      final state = await _node.uninstall();
      nodeStatus.value = state;
      if (mounted) setState(() => _state = state);
    } on Object catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _phase = _NodeInstallPhase.idle);
    }
  }

  Future<void> _copyDownloadUrl() async {
    await Clipboard.setData(const ClipboardData(text: NodeRelease.upstream));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已复制官方下载地址')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final ready = state?.ready == true;
    final canDownload = state?.canDownload ?? false;
    final downloading = _phase == _NodeInstallPhase.downloading;
    final installing = _phase == _NodeInstallPhase.installing;
    final uninstalling = _phase == _NodeInstallPhase.uninstalling;
    final installed = state?.installed ?? false;
    // 明确不支持（而非还在读取）时，状态行以下的安装内容一律不展示：
    // 这台设备根本没有可装的包，给出下载 / 从文件安装只会让人白折腾。
    final unsupported = state?.supported == false;
    final busy = _busy || installing || uninstalling;
    final cancelTitle = _progress == null
        ? '取消下载'
        : '取消下载（${(_progress! * 100).round()}%）';
    // 下载期间原版顶部状态仍是「未安装」；只有原生校验/解压阶段才显示安装中。
    final status = uninstalling
        ? '卸载中'
        : busy
        ? '安装中'
        : state == null
        ? '读取中'
        : ready
        ? '已安装'
        : canDownload
        ? '未安装'
        : '不支持';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Group(
          rows: [
            _Row(
              icon: CupertinoIcons.cube_box_fill,
              color: LcbColors.sysGreen,
              title: 'Node.js ${state?.version ?? NodeRelease.version}',
              subtitle: '用的是 nodejs-mobile 的安卓版（${state?.abi ?? 'arm64-v8a'}）',
              subtitleMaxLines: 2,
              value: status,
              readOnly: true,
            ),
          ],
        ),
        // 这段说明讲的是猫源 / drpy-node 为什么需要 Node.js，跟这台设备
        // 能不能装无关，所以不支持时也照常展示；只隐藏下面真正装不了的部分。
        const _Note(
          '猫源（地址常是 .../index.js.md5）和 drpy-node（DS）本地包都是用 Node.js 写的，'
          '要在本机的 Node.js 里运行。Node.js 有 60MB 左右，没有放进安装包；需要时在这里装一次。'
          '装好后猫源到 资源 - 添加里填地址；drpy-node 本地包在 资源 - 添加，ZIP 本地包 里导入压缩包。',
        ),
        if (!unsupported) ...[
          const _GroupLabel('安装'),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _NodeUrlBox(url: NodeRelease.upstream),
                if (downloading) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: SizedBox(
                      height: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(LcbRadius.hairline),
                        child: LinearProgressIndicator(
                          value: _progress,
                          backgroundColor: LcbColors.cardDivider,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            LcbColors.sysRed,
                          ),
                        ),
                      ),
                    ),
                  ),
                ] else
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 16,
                    endIndent: 16,
                    color: LcbColors.cardDivider,
                  ),
                if (downloading)
                  _Row(
                    icon: CupertinoIcons.xmark_circle_fill,
                    color: LcbColors.sysRed,
                    title: cancelTitle,
                    onTap: _cancelDownload,
                  )
                else if (uninstalling || installing)
                  _Row(
                    icon: uninstalling
                        ? CupertinoIcons.trash
                        : CupertinoIcons.cloud_download,
                    color: LcbColors.sysRed,
                    title: uninstalling ? '卸载中…' : '安装中…',
                    readOnly: true,
                  )
                else if (installed)
                  _Row(
                    icon: CupertinoIcons.trash,
                    color: LcbColors.sysRed,
                    title: '卸载并删除',
                    onTap: _uninstall,
                  )
                else
                  _Row(
                    icon: CupertinoIcons.cloud_download,
                    color: LcbColors.sysRed,
                    title: '下载并安装',
                    onTap: canDownload ? _download : null,
                  ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 66,
                  endIndent: 16,
                  color: LcbColors.cardDivider,
                ),
                _Row(
                  icon: CupertinoIcons.folder,
                  color: LcbColors.sysRed,
                  title: '从文件安装',
                  subtitle: '${NodeRelease.asset}，或解出来的 libnode.so',
                  subtitleMaxLines: 2,
                  onTap: busy || downloading ? null : _installFromFile,
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 66,
                  endIndent: 16,
                  color: LcbColors.cardDivider,
                ),
                _Row(
                  icon: CupertinoIcons.doc_on_doc,
                  color: LcbColors.sysRed,
                  title: '复制官方下载地址',
                  onTap: _copyDownloadUrl,
                ),
                if (_message != null) ...[
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 66,
                    endIndent: 16,
                    color: LcbColors.cardDivider,
                  ),
                  _Row(
                    icon: CupertinoIcons.exclamationmark_circle,
                    color: LcbColors.sysRed,
                    title: _messageTitle,
                    subtitle: _message!,
                    subtitleMaxLines: 2,
                  ),
                ],
              ],
            ),
          ),
          const _Note(
            '下载的是 nodejs-mobile 官方发布的压缩包（约 57MB），安装时会核对文件校验值。'
            '地址在 GitHub，国内可能要代理才下得到；可以把上面的地址换成镜像地址，'
            '或者在别处下载好 ${NodeRelease.asset} 再"从文件安装"。',
          ),
        ],
      ],
    );
  }
}

/// 安装分组顶部的灰底链接框，照 1.1.9 子页把官方 URL 整段摊开显示。
class _NodeUrlBox extends StatelessWidget {
  const _NodeUrlBox({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    // Line the link glyph up with the coloured icon discs in the rows below,
    // and centre it against the wrapped URL like 1.1.9 does.
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    final discCentre = (compact ? 12.0 : 16.0) + (compact ? 32.0 : 36.0) / 2;
    final left = discCentre - 14 - 9; // container padding + half the link icon
    return Padding(
      padding: EdgeInsets.fromLTRB(left, 14, compact ? 12 : 16, 4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: LcbColors.altFieldFill,
          borderRadius: BorderRadius.circular(LcbRadius.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(Icons.link, size: 18, color: LcbColors.settingsQuiet),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                url,
                style: TextStyle(
                  fontSize: LcbType.title,
                  height: 1.45,
                  color: LcbColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _tvControlIntro = '连接后手机上显示对方当前的界面，点哪里就等于在电视上点哪里；遥控器点不到的地方用它。';
const _tvControlCardBullets = [
  '手机上打开本应用：设置 › TV友好功能 › 扫码控制 › 控制，扫这个二维码。',
  '手机上会显示本机当前的界面，可以直接点、滑，也有方向键和输入框。',
  '扫过一次后手机会记住，下次在「控制」里直接点设备名就能连。',
];
const _tvControlBullets =
    '· 两台设备要在同一个局域网，被控设备上的本应用要开着。\n'
    '· 镜像的是本应用自己的界面；播放中的视频画面不会传到手机上，只能看到操作栏。\n'
    '· 画面和操作在局域网里明文传输，请只在信任的网络里使用。';

/// 1.1.9「扫码输入」子页：本机接收输入（电视显示二维码）与用本机打字
/// （手机扫电视二维码后直接打字）两段。接收端由 [TvLanHost] 常驻持有 input
/// 模式服务；手机端打字走 [TvLanClient.sendInput]，网页输入框由服务自带。
class _TvInputSection extends StatefulWidget {
  const _TvInputSection();

  @override
  State<_TvInputSection> createState() => _TvInputSectionState();
}

class _TvInputSectionState extends State<_TvInputSection>
    with WidgetsBindingObserver {
  int _tab = 0;
  bool _showQrOnInput = true;
  bool _autoTrigger = true;

  bool get _isForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 手机发来文字但电视当前没有聚焦输入框时，由这里给出提示；真正写入输入框
    // 在 TvLanBridge 里固定走 TvMirrorController.dispatchText，不随本页销毁失效。
    TvLanBridge.onUnfocusedInput = _onRemoteInput;
    unawaited(_loadSettings());
    unawaited(_preparePaired());
    // 有局域网才自动开启被控服务并显示二维码；没网只显示无网络图标与提示。
    // 放到帧后，避免 start()/stop() 通知设置页 ValueListenableBuilder 时正处在 build。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureReceiver();
    });
  }

  @override
  void dispose() {
    // tear-off 比较用 ==；identical 对新闭包恒为 false，回调永远清不掉。
    if (TvLanBridge.onUnfocusedInput == _onRemoteInput) {
      TvLanBridge.onUnfocusedInput = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    TvLanInputSession.instance.stopWatching();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final session = TvLanInputSession.instance;
    if (state == AppLifecycleState.resumed && _tab == 1) {
      session.startWatching();
    } else if (state != AppLifecycleState.resumed) {
      session.stopWatching();
    }
  }

  Future<void> _preparePaired() async {
    final session = TvLanInputSession.instance;
    await session.loadPaired();
    if (!mounted) return;
    if (_isForeground && _tab == 1) session.startWatching();
  }

  Future<void> _loadSettings() async {
    final showQr = await TvLanInputSettings.showQrOnInput();
    final auto = await TvLanInputSettings.autoTrigger();
    if (!mounted) return;
    setState(() {
      _showQrOnInput = showQr;
      _autoTrigger = auto;
    });
  }

  Future<void> _setShowQrOnInput(bool value) async {
    setState(() => _showQrOnInput = value);
    await TvLanInputSettings.setShowQrOnInput(value);
  }

  Future<void> _setAutoTrigger(bool value) async {
    setState(() => _autoTrigger = value);
    await TvLanInputSettings.setAutoTrigger(value);
  }

  /// 手机发来文字但电视当前没有聚焦输入框：只在电视端给一句可见提示。
  ///
  /// 能写进输入框的情况已由 [TvLanBridge.createServer] 的默认 onInput 写入，
  /// 不会走到这里；这里不再重复尝试写入。
  void _onRemoteInput(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('收到手机发来的文字：$text')),
    );
  }

  void _onInputClientsChanged() {
    if (mounted) setState(() {});
  }

  /// 给常驻服务挂上「已有手机连接」状态回调。
  ///
  /// 不再覆盖 `server.onInput`：之前挂的是依赖 State.mounted 的闭包，电视切到
  /// 别的页面输入时设置页已销毁，文字会被静默丢掉；现在写入输入框固定由
  /// [TvLanBridge.createServer] 的默认回调负责，本页只接收「没有输入框」的提示。
  void _attachServer(TvLanPairingServer? server) {
    if (server == null) return;
    server.onInputClientsChanged = _onInputClientsChanged;
  }

  /// 确保 input 模式常驻服务在跑；已有假服务且没有局域网地址时先停掉它。
  Future<void> _ensureReceiver() async {
    final host = TvLanHost.instance;
    final existing = host.server;
    if (existing != null && existing.addresses.isEmpty) {
      await host.stop();
      return;
    }
    if (host.isRunning(TvLanMode.input)) {
      _attachServer(host.server);
      return;
    }
    final addresses = await lanIpv4Addresses();
    if (!mounted) return;
    if (addresses.isEmpty) {
      if (host.isRunning(TvLanMode.input)) {
        await host.stop();
      }
      return;
    }
    try {
      await host.start(TvLanMode.input);
      _attachServer(host.server);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法启动扫码输入服务：$e')),
      );
    }
  }

  Future<void> _resetQr() async {
    final confirm = await showLcbConfirmDialog(
      context: context,
      title: '重置二维码？',
      message: '之前扫过码的手机全部失效，需要重新扫。',
      confirmLabel: '重置',
    );
    if (confirm != true || !mounted) return;
    final host = TvLanHost.instance;
    final wasInput = host.isRunning(TvLanMode.input);
    final previous = wasInput ? host.server : null;
    await host.stop();
    if (!mounted) return;
    if (!wasInput) {
      final addresses = await lanIpv4Addresses();
      if (!mounted) return;
      if (addresses.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有连到局域网，无法生成二维码')),
        );
        return;
      }
      await _ensureReceiver();
      return;
    }
    try {
      // 复用同一服务实例重新 start 并强制换随机 token：旧二维码与已记住
      // 这台电视的手机全部失效，需要重新扫。
      await host.start(
        TvLanMode.input,
        server: previous,
        rotateToken: true,
      );
      _attachServer(host.server);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('二维码已重置，请重新扫码')),
      );
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法重置二维码：$e')),
      );
    }
  }

  Future<void> _scanTvForTyping() async {
    if (lcbHasCameraScanner) {
      final result = await showLcbQrScanner(
        context,
        config: const LcbQrScanConfig(
          title: '扫描二维码',
          invalidNotice: '这不是「扫码输入」的二维码，请对准电视上的扫码输入二维码',
          hint: '扫电视上显示的二维码。手机和电视需要连在同一个局域网（同一个 Wi-Fi）。',
          manualFallbackLabel: '输入电视地址',
          permissionDetail: '请在系统设置里允许本应用使用相机，或改为手动输入电视地址。',
          unavailableDetail: '这台设备没有可用的相机，或相机暂时打不开。可以改为手动输入电视地址。',
          expectedMode: 'input',
        ),
      );
      if (!mounted || result == null) return;
      if (result.manual) {
        await _promptTvAddress();
        return;
      }
      final text = result.text?.trim();
      if (text != null && text.isNotEmpty) await _connectTyping(text);
      return;
    }
    await _promptTvAddress();
  }

  Future<void> _promptTvAddress() async {
    final raw = await showLcbInputDialog(
      context: context,
      title: '输入电视地址',
      hint: '粘贴电视「扫码输入 → 本机接收输入」二维码里的地址',
      current: '',
      presets: const [],
      confirmLabel: '连接',
    );
    if (raw == null || raw.trim().isEmpty) return;
    await _connectTyping(raw.trim());
  }

  Future<void> _connectTyping(String raw) async {
    final uri = TvLanClient.parsePairingUri(raw);
    if (uri == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请粘贴电视端二维码里的完整地址')),
      );
      return;
    }
    final mode = TvLanClient.modeOf(uri);
    if (mode != null && mode != TvLanMode.input) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这个二维码不是「扫码输入」的地址')),
      );
      return;
    }
    await _openTyping(uri);
  }

  /// 记住这台可输入设备（置顶）并打开打字弹框。
  Future<void> _openTyping(Uri uri, {String? deviceName}) async {
    final session = TvLanInputSession.instance;
    final key = '${uri.host}:${uri.port}';
    String? existingName;
    for (final device in session.paired) {
      if (device.key == key) {
        existingName = device.name;
        break;
      }
    }
    final fallbackName = deviceName ?? existingName ?? uri.host;
    await session.remember(uri, name: fallbackName);
    if (!mounted) return;
    if (_isForeground && _tab == 1) session.startWatching();
    if (!mounted) return;
    await showRemoteDialog<void>(
      context: context,
      builder: (_) => _TvInputTypingDialog(
        uri: uri,
        deviceName: fallbackName,
      ),
    );
  }

  Future<void> _removePaired(TvLanInputDevice device) async {
    final confirm = await showLcbConfirmDialog(
      context: context,
      title: '移除已配对设备？',
      message: '将不再记住「${device.name}」（${device.address}）。下次输入需要重新扫码。',
      confirmLabel: '移除',
    );
    if (confirm != true || !mounted) return;
    final session = TvLanInputSession.instance;
    await session.forget(device);
    if (!mounted) return;
    if (session.paired.isEmpty) session.stopWatching();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已移除「${device.name}」')),
    );
  }

  Widget _segment(String label, int value) {
    final selected = _tab == value;
    return ClickGestureDetector(
      key: Key('tv_input_tab:$value'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _tab = value);
        if (value == 0) {
          _ensureReceiver();
        } else if (_isForeground) {
          TvLanInputSession.instance.startWatching();
        }
      },
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? LcbColors.primaryDim : null,
          borderRadius: BorderRadius.circular(LcbRadius.card),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: LcbType.title,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : LcbColors.dialogTitle,
          ),
        ),
      ),
    );
  }

  Widget _bullet(String text) => Padding(
    padding: const EdgeInsets.only(top: 7),
    child: Text(
      '· $text',
      style: TextStyle(
        fontSize: LcbType.body,
        height: 1.5,
        color: LcbColors.settingsQuiet,
      ),
    ),
  );

  Widget _receiveRows() => _Group(
    rows: [
      _Row(
        key: const Key('tv_input_show_qr_row'),
        icon: CupertinoIcons.qrcode,
        color: LcbColors.sysGreen,
        title: '输入时显示二维码',
        subtitle: '关闭后仍可在这个页面扫码配对',
        toggle: true,
        toggleValue: _showQrOnInput,
        onToggle: (value) => unawaited(_setShowQrOnInput(value)),
      ),
      _Row(
        key: const Key('tv_input_reset_row'),
        icon: CupertinoIcons.arrow_2_circlepath,
        color: LcbColors.sysOrange,
        title: '重置二维码',
        subtitle: '之前扫过码的手机全部失效，需要重新扫',
        onTap: _resetQr,
      ),
    ],
  );

  Widget _typingRows() => _Group(
    rows: [
      _Row(
        key: const Key('tv_input_scan_row'),
        icon: CupertinoIcons.qrcode_viewfinder,
        color: LcbColors.sysBlue,
        title: '扫码',
        subtitle: '扫电视上的二维码，直接在手机上打字',
        onTap: _scanTvForTyping,
      ),
      _Row(
        key: const Key('tv_input_auto_trigger_row'),
        icon: CupertinoIcons.bolt_fill,
        color: LcbColors.sysOrange,
        title: '局域网自动触发',
        subtitle: '扫过码的电视一出现输入框，本机在前台时自动弹出输入窗口',
        subtitleMaxLines: 2,
        toggle: true,
        toggleValue: _autoTrigger,
        onToggle: (value) => unawaited(_setAutoTrigger(value)),
      ),
    ],
  );

  Widget _receiveCard(TvLanHost host) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    final running = host.isRunning(TvLanMode.input);
    final uri = running ? host.uri : null;
    // 有局域网直接显示二维码；连不上局域网时才回退到天线图标与提示。
    final hasLan = running && (host.server?.addresses.isNotEmpty ?? false);
    final showQr = hasLan && uri != null;
    final link = uri == null ? '' : TvLanClient.pairingLink(uri);
    const leftPad = 44.0;
    const qrWidth = 140.0;
    const gap = 44.0;
    const qrSize = 128.0;

    final qr = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(LcbRadius.card),
      ),
      child: QrImageView(
        data: link,
        key: const Key('tv_input_qr'),
        size: qrSize,
        version: QrVersions.auto,
        backgroundColor: Colors.white,
      ),
    );
    final placeholder = Icon(
      CupertinoIcons.antenna_radiowaves_left_right,
      size: 34,
      color: LcbColors.sidebarLabel,
    );
    final qrContent = showQr ? qr : placeholder;

    Widget status() {
      final connected = host.server?.hasInputClient ?? false;
      final address = uri;
      if (address == null) return const SizedBox.shrink();
      return Text(
        '本机地址 ${address.host}:${address.port} · ${connected ? '已有手机连接' : '等待扫码…'}',
        key: const Key('tv_input_status'),
        style: TextStyle(
          fontSize: LcbType.caption,
          height: 1.2,
          fontWeight: connected ? FontWeight.w600 : null,
          color: connected ? LcbColors.sysGreen : LcbColors.chevron,
        ),
      );
    }

    final warning = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? double.infinity : 200),
      child: Text(
        '没有连到局域网（当前只有移动数据或 VPN），请先连上和手机相同的 Wi-Fi 或网线',
        style: TextStyle(
          fontSize: LcbType.body,
          height: 1.25,
          color: LcbColors.settingsQuiet,
        ),
      ),
    );

    final copyColumn = <Widget>[
      // 窄屏与系统大字号叠加时标题放不下，等比缩小而不是折行或溢出。
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          '用手机扫码，给本机打字',
          style: TextStyle(
            fontSize: LcbType.display,
            fontWeight: FontWeight.w600,
            color: LcbColors.dialogTitle,
          ),
        ),
      ),
      _bullet('本机出现输入框（搜索、填地址、登录…）时，旁边都会显示这个二维码。'),
      _bullet('手机上用本应用扫：之后本机一出现输入框，手机会自动弹出输入窗口。'),
      _bullet('没装本应用的手机用微信或相机扫，会打开一个网页输入框。'),
      if (showQr) ...[
        const SizedBox(height: 11),
        status(),
      ],
    ];

    // 两端共用同一套卡片参数：仅排列方向随宽度变化（宽屏横排、窄屏竖排）。
    return _Card(
      radius: LcbRadius.sheetLarge,
      child: compact
          ? Padding(
              key: const Key('tv_input_card'),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: qrContent),
                  const SizedBox(height: 24),
                  ...copyColumn,
                  if (!showQr) ...[const SizedBox(height: 16), warning],
                ],
              ),
            )
          : SizedBox(
              key: const Key('tv_input_card'),
              height: 308,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(leftPad, 0, 32, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: qrWidth,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [qrContent],
                            ),
                          ),
                          const SizedBox(width: gap),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: copyColumn,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!showQr)
                    Positioned(left: 24, bottom: 22, child: warning),
                ],
              ),
            ),
    );
  }

  Widget _pairedRows(List<TvLanInputDevice> paired) {
    final session = TvLanInputSession.instance;
    return _Group(
      rows: [
        for (final device in paired)
          _Row(
            key: Key('tv_input_paired:${device.key}'),
            icon: CupertinoIcons.tv,
            color: LcbColors.sysIndigo,
            title: device.name,
            subtitle:
                '${device.uri.host} · ${session.isOnline(device) ? '在线' : '离线'}',
            onTap: () => unawaited(_openTyping(device.uri, deviceName: device.name)),
            onLongPress: () => unawaited(_removePaired(device)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: TvLanHost.instance,
      builder: (context, _) => ListenableBuilder(
        listenable: TvLanInputSession.instance,
        builder: (context, __) {
          final paired = TvLanInputSession.instance.paired;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                key: const Key('tv_input_segments'),
                height: 54,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: LcbColors.card,
                  borderRadius: BorderRadius.circular(LcbRadius.sheet),
                ),
                child: Row(
                  children: [
                    Expanded(child: _segment('本机接收输入', 0)),
                    Expanded(child: _segment('用本机打字', 1)),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (_tab == 0) ...[
                _receiveCard(TvLanHost.instance),
                const SizedBox(height: 22),
                _receiveRows(),
              ] else ...[
                _typingRows(),
                const _Note(
                  '在电视上打开搜索或任意输入框，扫它旁边的二维码；也可以在电视的这个页面里选“本机接收输入”显示二维码。',
                ),
                if (paired.isNotEmpty) ...[
                  const _GroupLabel('已配对的设备', topGap: 14),
                  _pairedRows(paired),
                  const _Note('点设备直接打开输入窗口，长按移除。只在本应用处于前台时检测。'),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 手机端连上电视台后的输入窗：文字走 `/api/input` 送到电视。
///
/// 弹框保持统一的 [LcbDialogShell] 样式；只有接收端当前聚焦在输入框上
/// （`/api/info` 的 `inputFocused`）时「发送并确认」才点亮。
class _TvInputTypingDialog extends StatefulWidget {
  const _TvInputTypingDialog({required this.uri, this.deviceName});

  final Uri uri;
  final String? deviceName;

  @override
  State<_TvInputTypingDialog> createState() => _TvInputTypingDialogState();
}

class _TvInputTypingDialogState extends State<_TvInputTypingDialog> {
  static const _pollInterval = Duration(milliseconds: 700);

  final _controller = TextEditingController();
  Timer? _pollTimer;
  HttpClient? _http;
  bool _polling = false;
  bool _sending = false;
  bool _focused = false;
  bool _online = false;
  bool _pairExpired = false;
  String? _deviceName;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _deviceName = widget.deviceName;
    _http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _pollTimer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
    unawaited(_poll());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _http?.close(force: true);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_polling || !mounted) return;
    _polling = true;
    try {
      final info = await TvLanClient.fetchInfo(widget.uri, http: _http);
      if (!mounted) return;
      final modeOk = info['mode'] == TvLanMode.input.name;
      final focused = modeOk && info['inputFocused'] == true;
      final rawName = info['device'];
      final name = rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : _deviceName;
      final changed = focused != _focused ||
          name != _deviceName ||
          !_online ||
          _pairExpired;
      _focused = focused;
      _online = true;
      _pairExpired = false;
      _deviceName = name;
      TvLanInputSession.instance.noteProbe(
        widget.uri,
        online: true,
        name: name,
      );
      if (changed && mounted) setState(() {});
    } on TvLanException catch (e) {
      if (!mounted) return;
      final expired = e.message == pairExpiredMessage;
      TvLanInputSession.instance.noteProbe(widget.uri, online: false);
      if (_online || _focused || expired != _pairExpired) {
        setState(() {
          _online = false;
          _focused = false;
          _pairExpired = expired;
        });
      }
    } on Object {
      if (!mounted) return;
      TvLanInputSession.instance.noteProbe(widget.uri, online: false);
      if (_online || _focused || _pairExpired) {
        setState(() {
          _online = false;
          _focused = false;
          _pairExpired = false;
        });
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (text.trim().isEmpty) {
      setState(() {
        _status = null;
        _error = '请输入要发送的文字';
      });
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
      _status = null;
    });
    try {
      await TvLanClient.sendInput(
        widget.uri,
        text,
        confirm: true,
        http: _http,
      );
      if (!mounted) return;
      _controller.clear();
      setState(() => _status = '已发送并确认');
    } on TvLanException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _openRemote() {
    final name = _deviceName ?? widget.uri.host;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _TvInputRemotePage(uri: widget.uri, deviceName: name),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = _deviceName;
    final title = name == null || name.isEmpty ? '用本机打字' : '输入到 $name';
    final canSend = _focused && _online && !_sending;
    final subtitle = _pairExpired
        ? '这台电视的配对已失效（可能重置过二维码或换过设备），请在电视上重新打开「本机接收输入」后再扫一次。'
        : _focused
            ? '对方已准备好输入，打完字点「发送并确认」送到电视。'
            : '对方现在没有输入框。在电视上打开搜索或任意输入框后，这里会自动接上。';
    return LcbDialogShell(
      title: title,
      width: 558,
      expand: true,
      bottomPadding: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Text(
            subtitle,
            key: const Key('tv_input_typing_subtitle'),
            style: TextStyle(
              fontSize: LcbType.bodyLarge,
              color: LcbColors.settingsQuiet,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          LcbDialogField(
            key: const Key('tv_input_typing_field'),
            controller: _controller,
            hint: '在这里输入',
            height: 52,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_status != null || _error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error ?? _status!,
              key: const Key('tv_input_typing_status'),
              style: TextStyle(
                fontSize: LcbType.caption,
                color: _error != null ? LcbColors.sysRed : LcbColors.sysGreen,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 114,
                child: LcbDialogButton(
                  key: const Key('tv_input_typing_remote'),
                  label: '遥控',
                  height: 52,
                  fill: LcbColors.primary.withValues(alpha: 0.14),
                  foreground: LcbColors.primary,
                  onPressed: _openRemote,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LcbDialogButton(
                  key: const Key('tv_input_typing_send'),
                  label: _sending ? '发送中…' : '发送并确认',
                  height: 52,
                  disabledFill: LcbColors.primaryDim.withValues(alpha: 0.5),
                  disabledForeground: Colors.white,
                  onPressed: canSend ? _send : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「遥控」按钮进入的画面遥控页：顶部返回 + 对方设备名 + 全屏按钮，
/// 下方按对方屏幕比例显示实时画面，点/滑画面与下方方向键都转成
/// [TvLanAction] 发给电视（扫码输入服务在 input 模式也接受画面与动作请求）。
class _TvInputRemotePage extends StatefulWidget {
  const _TvInputRemotePage({required this.uri, required this.deviceName});

  final Uri uri;
  final String deviceName;

  @override
  State<_TvInputRemotePage> createState() => _TvInputRemotePageState();
}

class _TvInputRemotePageState extends State<_TvInputRemotePage> {
  static const _infoPollInterval = Duration(milliseconds: 700);
  static const _repeatInterval = Duration(milliseconds: 350);

  late final TvLanControlSession _session;
  late String _name;
  final _frameKey = GlobalKey();
  final _textController = TextEditingController();
  Offset? _pointerStart;
  Offset? _pointerEnd;
  bool _expanded = false;
  bool _focused = false;
  bool _sendingText = false;
  /// 对方 `/api/info` 报的模式：input 才看 `inputFocused`，control 始终可发文字。
  String? _serverMode;
  /// 被控（control）模式：文字走 `/api/action` 的 text 动作而不是 `/api/input`。
  bool get _controlMode => _serverMode == TvLanMode.control.name;
  /// 是否可以直接打字：扫码输入看对方焦点，被控模式始终可用。
  bool get _typingReady => _focused || _controlMode;
  // 放大前记录原本方向，缩小/离开时明确锁回去。不能用空列表恢复：Android 上
  // 空列表是「跟随系统」，关闭自动旋转时屏幕会继续停在横屏，看起来像缩不回去。
  List<DeviceOrientation> _restOrientations = const [
    DeviceOrientation.portraitUp,
  ];
  Timer? _infoTimer;
  Timer? _repeatTimer;
  HttpClient? _http;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _name = widget.deviceName;
    _http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    _session = TvLanControlSession()
      ..pairingUri = widget.uri
      ..deviceName = widget.deviceName
      ..startPolling();
    _infoTimer = Timer.periodic(
      _infoPollInterval,
      (_) => unawaited(_pollInfo()),
    );
    unawaited(_pollInfo());
  }

  @override
  void dispose() {
    _stopRepeatOk();
    _infoTimer?.cancel();
    _infoTimer = null;
    _http?.close(force: true);
    _http = null;
    _textController.dispose();
    _session.stopPolling();
    _session.dispose();
    if (_expanded) {
      unawaited(SystemChrome.setPreferredOrientations(_restOrientations));
    }
    super.dispose();
  }

  /// 轮询对方 /api/info：接收端是否停在输入框（决定打字卡片可不可用）与设备名。
  Future<void> _pollInfo() async {
    if (_polling || !mounted) return;
    _polling = true;
    try {
      final info = await TvLanClient.fetchInfo(widget.uri, http: _http);
      if (!mounted) return;
      final rawMode = info['mode'];
      final mode = rawMode is String ? rawMode : null;
      final focused =
          mode == TvLanMode.input.name && info['inputFocused'] == true;
      final rawName = info['device'];
      final name = rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : _name;
      if (mode != _serverMode || focused != _focused || name != _name) {
        setState(() {
          _serverMode = mode;
          _focused = focused;
          _name = name;
        });
      }
    } on Object {
      if (!mounted) return;
      if (_focused || _serverMode != null) {
        setState(() {
          _focused = false;
          _serverMode = null;
        });
      }
    } finally {
      _polling = false;
    }
  }

  /// 放大（全屏遥控）时在手机上锁横屏，退出或离开页面恢复放大前的方向。
  Future<void> _setExpanded(bool value) async {
    if (_expanded == value) return;
    if (value) {
      _restOrientations = MediaQuery.orientationOf(context) == Orientation.portrait
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ];
    }
    setState(() => _expanded = value);
    if (!lcbIsMobilePlatform) return;
    await SystemChrome.setPreferredOrientations(
      value
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : _restOrientations,
    );
  }

  void _sendKey(String key) {
    unawaited(
      _session.sendAction(TvLanAction(type: TvLanActionType.key, key: key)),
    );
  }

  /// 「长按确认」：按下先发一次，之后每 350ms 连发确认键，松开即停。
  void _startRepeatOk() {
    _stopRepeatOk();
    _sendKey('ok');
    _repeatTimer = Timer.periodic(_repeatInterval, (_) => _sendKey('ok'));
  }

  void _stopRepeatOk() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  /// 打字卡片的「确认」：有文字就发文字并确认，空着就相当于遥控确认键。
  ///
  /// 扫码输入的对方走 `/api/input`；被控模式的电视只接受 `/api/action`，
  /// 文字用 `text` 动作送出后再补一个确认键。
  Future<void> _confirmTypedText() async {
    if (!_typingReady || _sendingText) return;
    final text = _textController.text;
    if (text.trim().isEmpty) {
      _sendKey('ok');
      return;
    }
    setState(() => _sendingText = true);
    try {
      if (_controlMode) {
        unawaited(
          _session.sendAction(
            TvLanAction(type: TvLanActionType.text, text: text),
          ),
        );
        _sendKey('ok');
      } else {
        await TvLanClient.sendInput(
          widget.uri,
          text,
          confirm: true,
          http: _http,
        );
      }
      if (!mounted) return;
      _textController.clear();
    } on TvLanException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sendingText = false);
    }
  }

  Size? _frameSize() {
    final box = _frameKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.size;
  }

  void _sendPointer(Offset start, Offset end, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final x = (start.dx / size.width).clamp(0.0, 1.0);
    final y = (start.dy / size.height).clamp(0.0, 1.0);
    final dx = ((end.dx - start.dx) / size.width).clamp(-1.0, 1.0);
    final dy = ((end.dy - start.dy) / size.height).clamp(-1.0, 1.0);
    if (dx * dx + dy * dy > 0.0016) {
      unawaited(
        _session.sendAction(
          TvLanAction(type: TvLanActionType.swipe, x: x, y: y, dx: dx, dy: dy),
        ),
      );
    } else {
      unawaited(
        _session.sendAction(TvLanAction(type: TvLanActionType.tap, x: x, y: y)),
      );
    }
  }

  Widget _frameView({required bool contain}) {
    final frame = _session.frame;
    if (frame == null) {
      return SizedBox(
        height: 220,
        child: Center(
          child: Text(
            '等待对方画面…',
            style: TextStyle(fontSize: LcbType.bodyLarge, color: LcbColors.sysGray),
          ),
        ),
      );
    }
    return GestureDetector(
      key: _frameKey,
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) => _pointerStart = d.localPosition,
      onTapUp: (d) {
        final start = _pointerStart ?? d.localPosition;
        _pointerStart = null;
        final size = _frameSize();
        if (size != null) _sendPointer(start, d.localPosition, size);
      },
      onPanStart: (d) => _pointerStart = d.localPosition,
      onPanUpdate: (d) => _pointerEnd = d.localPosition,
      onPanEnd: (_) {
        final start = _pointerStart;
        final end = _pointerEnd;
        _pointerStart = null;
        _pointerEnd = null;
        final size = _frameSize();
        if (start != null && end != null && size != null) {
          _sendPointer(start, end, size);
        }
      },
      child: Image.memory(
        frame,
        key: const Key('tv_input_remote_frame'),
        width: double.infinity,
        fit: contain ? BoxFit.contain : BoxFit.fitWidth,
        gaplessPlayback: true,
      ),
    );
  }

  Widget _header() {
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          const SizedBox(width: 6),
          ClickGestureDetector(
            key: const Key('tv_input_remote_back'),
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: SizedBox(
              width: 40,
              height: 44,
              child: Icon(
                CupertinoIcons.back,
                size: 24,
                color: LcbColors.text,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _name,
              key: const Key('tv_input_remote_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.heading,
                fontWeight: FontWeight.w700,
                color: LcbColors.text,
              ),
            ),
          ),
          ClickGestureDetector(
            key: const Key('tv_input_remote_expand'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_setExpanded(true)),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.open_in_full,
                size: 20,
                color: LcbColors.text,
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  /// 打字卡片：扫码输入须对方停在输入框，被控模式始终可输入；
  /// 不可用时置灰显示「（暂无输入框）」。
  Widget _typeCard() {
    final active = _typingReady && !_sendingText;
    // 原版主题主色是红色，这里跟随当前主题/自定义强调色，不写死红粉色。
    final accent = LcbColors.primary;
    return Container(
      key: const Key('tv_input_remote_type_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: LcbColors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Text(
              '对方出现输入框时，可以在这里直接打字',
              key: const Key('tv_input_remote_type_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                fontWeight: FontWeight.w600,
                height: 1.25,
                color: LcbColors.sysGray,
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 42,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: LcbColors.hoverFill,
                    borderRadius: BorderRadius.circular(LcbRadius.field),
                  ),
                  child: TextField(
                    key: const Key('tv_input_remote_field'),
                    controller: _textController,
                    enabled: active,
                    cursorColor: accent,
                    style: TextStyle(
                      fontSize: LcbType.subtitle,
                      height: 1.3,
                      color: LcbColors.dialogTitle,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: _typingReady ? '在这里输入' : '（暂无输入框）',
                      hintStyle: TextStyle(
                        fontSize: LcbType.subtitle,
                        height: 1.3,
                        color: LcbColors.textTertiary,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      filled: false,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ClickGestureDetector(
                key: const Key('tv_input_remote_type_confirm'),
                behavior: HitTestBehavior.opaque,
                onTap: active ? () => unawaited(_confirmTypedText()) : null,
                child: Container(
                  width: 78,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? accent : accent.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(LcbRadius.field),
                  ),
                  child: const Text(
                    '确认',
                    style: TextStyle(
                      fontSize: LcbType.section,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _padButton({
    required String id,
    String? label,
    IconData? icon,
    Widget? glyph,
    required VoidCallback onTap,
    bool primary = false,
    GestureLongPressStartCallback? onLongPressStart,
    GestureLongPressEndCallback? onLongPressEnd,
    VoidCallback? onLongPressCancel,
  }) => _TvInputRemotePadButton(
    key: Key(id),
    label: label,
    icon: icon,
    glyph: glyph,
    primary: primary,
    onTap: onTap,
    onLongPressStart: onLongPressStart,
    onLongPressEnd: onLongPressEnd,
    onLongPressCancel: onLongPressCancel,
  );

  /// 底部按键：返回 / 上 / 菜单；左 / 确认 / 右；快退 / 下 / 快进；长按确认 / 播放暂停。
  Widget _remotePad() {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_back',
                label: '返回',
                onTap: () => _sendKey('back'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_up',
                icon: CupertinoIcons.chevron_up,
                onTap: () => _sendKey('up'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_menu',
                label: '菜单',
                onTap: () => _sendKey('menu'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_left',
                icon: CupertinoIcons.chevron_left,
                onTap: () => _sendKey('left'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_ok',
                label: '确认',
                primary: true,
                onTap: () => _sendKey('ok'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_right',
                icon: CupertinoIcons.chevron_right,
                onTap: () => _sendKey('right'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_rewind',
                icon: Icons.fast_rewind,
                onTap: () => _sendKey('rewind'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_down',
                icon: CupertinoIcons.chevron_down,
                onTap: () => _sendKey('down'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_forward',
                icon: Icons.fast_forward,
                onTap: () => _sendKey('forward'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_long_ok',
                label: '长按确认',
                onTap: () => _sendKey('ok'),
                onLongPressStart: (_) => _startRepeatOk(),
                onLongPressEnd: (_) => _stopRepeatOk(),
                onLongPressCancel: _stopRepeatOk,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _padButton(
                id: 'tv_input_remote_key_play_pause',
                glyph: const _PlayPauseGlyph(),
                onTap: () => _sendKey('play_pause'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _expandedView() {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(child: Center(child: _frameView(contain: true))),
          Positioned(
            right: 10,
            top: 8,
            child: ClickGestureDetector(
              key: const Key('tv_input_remote_expand'),
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_setExpanded(false)),
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  Icons.close_fullscreen,
                  size: 22,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LcbColors.page,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _session,
          builder: (context, _) {
            if (_expanded) return _expandedView();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _frameView(contain: false),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            '直接在画面上点、滑，就等于在电视上操作。视频画面不会传过来。',
                            key: const Key('tv_input_remote_note'),
                            style: TextStyle(
                              fontSize: LcbType.bodyLarge,
                              height: 1.35,
                              color: LcbColors.sysGray,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: _typeCard(),
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: _remotePad(),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 手机遥控页的圆角按键：白底黑字（深色模式跟随卡片色），确认键跟随主题主色。
class _TvInputRemotePadButton extends StatelessWidget {
  const _TvInputRemotePadButton({
    super.key,
    this.label,
    this.icon,
    this.glyph,
    this.onTap,
    this.onLongPressStart,
    this.onLongPressEnd,
    this.onLongPressCancel,
    this.primary = false,
  });

  final String? label;
  final IconData? icon;
  final Widget? glyph;
  final VoidCallback? onTap;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressEndCallback? onLongPressEnd;
  final VoidCallback? onLongPressCancel;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? Colors.white : LcbColors.dialogTitle;
    return ClickGestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPressStart: onLongPressStart,
      onLongPressEnd: onLongPressEnd,
      onLongPressCancel: onLongPressCancel,
      child: Container(
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary ? LcbColors.primary : LcbColors.surface,
          borderRadius: BorderRadius.circular(LcbRadius.sheet),
        ),
        child:
            glyph ??
            (icon != null
                ? Icon(icon, size: 24, color: fg)
                : Text(
                    label ?? '',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: LcbType.section,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  )),
      ),
    );
  }
}

/// 播放/暂停二合一图标：左边实心播放三角，右边暂停双竖条（Material 没有
/// 这个组合字形，用 CustomPaint 画避免多引入图标资源）。
class _PlayPauseGlyph extends StatelessWidget {
  const _PlayPauseGlyph();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 22,
    height: 12,
    child: CustomPaint(painter: _PlayPausePainter(LcbColors.dialogTitle)),
  );
}

class _PlayPausePainter extends CustomPainter {
  const _PlayPausePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final h = size.height;
    final w = size.width;
    final triangle = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.36, h / 2)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(triangle, paint);
    final barW = w * 0.125;
    final barTop = h * 0.06;
    final barHeight = h * 0.88;
    final bar1 = w * 0.63;
    final bar2 = w - barW;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(bar1, barTop, barW, barHeight),
        const Radius.circular(0.8),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(bar2, barTop, barW, barHeight),
        const Radius.circular(0.8),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _PlayPausePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 1.1.9「扫码控制」子页：被控（本机显示二维码）与控制（本机扫码）两段，
/// 控制端另有扫码行与已记住设备。被控服务由 [TvLanHost] 常驻持有，
/// 离开本页后仍可继续被手机控制；控制会话由 [TvLanControlSession] 保持。
class _TvControlSection extends StatefulWidget {
  const _TvControlSection();

  @override
  State<_TvControlSection> createState() => _TvControlSectionState();
}

class _TvControlSectionState extends State<_TvControlSection> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    unawaited(TvLanControlSession.instance.loadRemembered());
    // 有局域网才自动开启被控服务并显示二维码；没网只显示无网络图标与提示。
    // 放到帧后，避免 stop() 通知设置页 ValueListenableBuilder 时正处在 build 阶段。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startControlled();
    });
  }

  @override
  void dispose() {
    TvLanControlSession.instance.stopPolling();
    super.dispose();
  }

  Future<void> _startControlled() async {
    // 已有服务且没有局域网地址（例如无网注入的假服务）：停掉它，不再另起真实服务。
    final existing = TvLanHost.instance.server;
    if (existing != null && existing.addresses.isEmpty) {
      await TvLanHost.instance.stop();
      return;
    }
    final addresses = await lanIpv4Addresses();
    if (!mounted) return;
    if (addresses.isEmpty) {
      // 没网时只留无网络图标与提示，不启动服务。
      if (TvLanHost.instance.isRunning(TvLanMode.control)) {
        await TvLanHost.instance.stop();
      }
      return;
    }
    if (TvLanHost.instance.isRunning(TvLanMode.control)) return;
    try {
      await TvLanHost.instance.start(TvLanMode.control);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法启动被控服务：$e')));
    }
  }

  Future<void> _connect(String raw) async {
    final session = TvLanControlSession.instance;
    final ok = await session.connect(raw);
    if (!mounted) return;
    if (!ok) {
      final error = session.error;
      if (error != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    final uri = session.pairingUri;
    if (uri == null) return;
    final name = session.deviceName ?? uri.host;
    // 连接成功后直接进入画面遥控页（与扫码输入弹框的「遥控」同一页面），
    // 本页只保留扫码与已配对设备列表；返回后记住的设备仍在列表里。
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TvInputRemotePage(uri: uri, deviceName: name),
      ),
    );
    if (!mounted) return;
    session.disconnect();
  }

  Future<void> _scanControlled() async {
    if (lcbHasCameraScanner) {
      final result = await showLcbQrScanner(context);
      if (!mounted || result == null) return;
      if (result.manual) {
        await _promptControlledAddress();
        return;
      }
      final text = result.text?.trim();
      if (text != null && text.isNotEmpty) {
        await _connect(text);
      }
      return;
    }
    await _promptControlledAddress();
  }

  Future<void> _promptControlledAddress() async {
    final raw = await showLcbInputDialog(
      context: context,
      title: '输入被控地址',
      hint: '粘贴被控设备「扫码控制 → 被控」二维码里的地址',
      current: '',
      presets: const [],
      confirmLabel: '连接',
    );
    if (raw == null || raw.trim().isEmpty) return;
    await _connect(raw.trim());
  }

  /// 忘记一台已记住的被控设备：二次确认后清掉本地记录并断开（如果正连着它）。
  Future<void> _forgetDevice(TvLanDevice device) async {
    final confirm = await showLcbConfirmDialog(
      context: context,
      title: '删除被控设备',
      message:
          '将不再记住「${device.name}」（${device.uri.host}:${device.uri.port}）。'
          '下次控制需要重新扫码或输入地址。',
      confirmLabel: '删除',
    );
    if (confirm != true || !mounted) return;
    await TvLanControlSession.instance.forget(device);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已删除被控设备「${device.name}」')),
    );
  }

  Widget _segment(String label, int value) {
    final selected = _tab == value;
    return ClickGestureDetector(
      key: Key('tv_control_tab:$value'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _tab = value);
        if (value == 0) _startControlled();
      },
      child: Container(
        height: 46,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? LcbColors.primaryDim : null,
          borderRadius: BorderRadius.circular(LcbRadius.sheet),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : LcbColors.dialogTitle,
          ),
        ),
      ),
    );
  }

  /// 卡片内的要点：每条单独排版，条目之间留 6px（原版实测行距 20.4、
  /// 条目间距 26.6）。
  Widget _cardBullet(String text, {bool first = false}) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 6),
    child: Text(
      '· $text',
      style: TextStyle(
        fontSize: LcbType.bodyLarge,
        height: 1.6,
        color: LcbColors.settingsQuiet,
      ),
    ),
  );

  /// 卡片下方的说明段落：段内按行折行，行高 20.4。
  Widget _bulletsNote({double top = 0}) => Padding(
    padding: EdgeInsets.fromLTRB(10, top, 10, 8),
    child: Text(
      _tvControlBullets,
      style: TextStyle(
        fontSize: LcbType.bodyLarge,
        height: 1.6,
        color: LcbColors.settingsQuiet,
      ),
    ),
  );

  /// 控制页顶部说明：紧贴扫码卡片下方 8px。
  Widget _introNote() => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
    child: Text(
      _tvControlIntro,
      style: TextStyle(
        fontSize: LcbType.bodyLarge,
        height: 1.35,
        color: LcbColors.settingsQuiet,
      ),
    ),
  );

  Widget _controlledCard(TvLanHost host) {
    final compact = shellUsesBottomNav(MediaQuery.sizeOf(context).width);
    final running = host.isRunning(TvLanMode.control);
    final uri = running ? host.uri : null;
    // 有局域网直接显示二维码；连不上局域网时才回退到投屏图标与提示。
    final hasLan = running && (host.server?.addresses.isNotEmpty ?? false);
    final showQr = hasLan && uri != null;
    final link = uri == null ? '' : TvLanClient.pairingLink(uri);
    const leftPad = 44.0;
    // 电脑端左槽与二维码同宽（两端同一尺寸的 186 二维码）。
    const qrWidth = 186.0;
    const gap = 44.0;

    // 两端共用同一套卡片参数：186 二维码自带 4px 留白（深色区 178）、
    // 20/w600 标题、13 号要点与地址状态行；仅排列方向随宽度变化。
    final qr = Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(LcbRadius.card),
      ),
      child: QrImageView(
        data: link,
        key: const Key('tv_control_qr'),
        size: 186,
        padding: const EdgeInsets.all(4),
        version: QrVersions.auto,
        backgroundColor: Colors.white,
      ),
    );
    final placeholder = Icon(
      Icons.cast,
      size: 34,
      color: LcbColors.settingsQuiet,
    );
    final qrContent = showQr ? qr : placeholder;

    final warning = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? double.infinity : 200),
      child: Text(
        '没有连到局域网（当前只有移动数据或 VPN），请先连上和手机相同的 Wi-Fi 或网线',
        style: TextStyle(
          fontSize: LcbType.body,
          height: 1.25,
          color: LcbColors.settingsQuiet,
        ),
      ),
    );

    final copyColumn = <Widget>[
      // 窄屏与系统大字号叠加时标题放不下，等比缩小而不是折行或溢出。
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          '用手机扫码控制本机',
          style: TextStyle(
            fontSize: LcbType.display,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: LcbColors.dialogTitle,
          ),
        ),
      ),
      const SizedBox(height: 10),
      _cardBullet(_tvControlCardBullets[0], first: true),
      _cardBullet(_tvControlCardBullets[1]),
      _cardBullet(_tvControlCardBullets[2]),
      if (showQr) ...[
        const SizedBox(height: 13),
        Text(
          '本机地址 ${uri.host}:${uri.port} · 等待扫码…',
          key: const Key('tv_control_status'),
          style: TextStyle(
            fontSize: LcbType.body,
            height: 1.2,
            color: LcbColors.chevron,
          ),
        ),
      ],
    ];

    if (compact) {
      return _Card(
        radius: LcbRadius.sheetLarge,
        child: Padding(
          key: const Key('tv_control_card'),
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: qrContent),
              const SizedBox(height: 64),
              ...copyColumn,
              if (!showQr) ...[const SizedBox(height: 16), warning],
            ],
          ),
        ),
      );
    }

    // 电脑端：卡片定高，二维码在左、文案在右，整体垂直居中；
    // 无局域网时提示固定在左下角。
    return _Card(
      radius: LcbRadius.sheetLarge,
      child: SizedBox(
        key: const Key('tv_control_card'),
        height: 308,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(leftPad, 0, 32, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: qrWidth,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [qrContent],
                      ),
                    ),
                    const SizedBox(width: gap),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: copyColumn,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!showQr) Positioned(left: 24, bottom: 22, child: warning),
          ],
        ),
      ),
    );
  }

  Widget _controllerView(TvLanControlSession session) {
    final devices = session.remembered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlCard(
          children: [
            _ControlRow(
              key: const Key('tv_control_scan_row'),
              icon: CupertinoIcons.qrcode_viewfinder,
              color: LcbColors.sysBlueDark,
              title: '扫码',
              subtitle: '扫描被控设备显示的二维码',
              onTap: _scanControlled,
            ),
          ],
        ),
        _introNote(),
        if (devices.isNotEmpty) ...[
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.only(left: 10, bottom: 13),
            child: Text(
              '已配对的设备',
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ),
          _ControlCard(
            children: [
              for (final device in devices)
                _ControlRow(
                  key: Key('tv_control_device:${device.key}'),
                  icon: CupertinoIcons.tv,
                  color: LcbColors.sysIndigo,
                  title: device.name,
                  subtitle: '${device.uri.host} · 未检测',
                  onTap: () => _connect(device.uri.toString()),
                  // 原版交互：点设备直接连接，长按移除（二次确认）。
                  onLongPress: () => _forgetDevice(device),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Text(
              '点设备直接连接，长按移除。',
              key: const Key('tv_control_device_hint'),
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                height: 1.35,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ),
          _bulletsNote(top: 22),
        ] else
          _bulletsNote(top: 23),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: TvLanHost.instance,
      builder: (context, _) => ListenableBuilder(
        listenable: TvLanControlSession.instance,
        builder: (context, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 54,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: LcbColors.card,
                borderRadius: BorderRadius.circular(LcbRadius.sheet),
              ),
              child: Row(
                children: [
                  Expanded(child: _segment('被控（本机显示二维码）', 0)),
                  Expanded(child: _segment('控制（本机扫码）', 1)),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (_tab == 0) ...[
              _controlledCard(TvLanHost.instance),
              _bulletsNote(top: 23),
            ] else
              _controllerView(TvLanControlSession.instance),
          ],
        ),
      ),
    );
  }
}

/// 1.1.19「网页端」子页：开关 + 入口地址/访问码/二维码卡片 + 使用说明。
///
/// 开关控制 [TvLanHost] 的网页端常驻服务；空闲/运行两态与宽窄屏共用同一套
/// 布局参数，页面宽度不同只影响换行，不改变字号与卡片样式。
class _TvWebSection extends StatefulWidget {
  const _TvWebSection();

  @override
  State<_TvWebSection> createState() => _TvWebSectionState();
}

class _TvWebSectionState extends State<_TvWebSection> {
  bool _busy = false;

  static const _intro =
      '开启后，同一局域网里的电脑可以用浏览器打开下面的地址，浏览你的收藏并直接播放，观看进度会记回手机。';

  static const _bullets = [
    '· 使用期间请让本应用停留在前台、不要锁屏（开启时会自动保持亮屏），否则系统可能暂停服务。',
    '· 视频经由手机转发给电脑，会占用手机的网络和电量。',
    '· 浏览器能播放的格式比手机少，放不了时可以在网页里复制播放地址，用电脑上的播放器打开。',
    '· 访问码每次开启都会更换；连续输错多次也会自动更换。',
  ];

  Future<void> _toggle(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (on) {
        await TvLanHost.instance.start(TvLanMode.web);
      } else {
        await TvLanHost.instance.stop();
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('无法开启网页服务：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyAddress(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('地址已复制')));
  }

  String _formatCode(String code) {
    if (code.length == 6) {
      return '${code.substring(0, 3)} ${code.substring(3)}';
    }
    return code;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: TvLanHost.instance,
      builder: (context, _) {
        final host = TvLanHost.instance;
        final running = host.isRunning(TvLanMode.web);
        final uri = running ? host.uri : null;
        final address = uri == null ? '' : 'http://${uri.host}:${uri.port}';
        final code = _formatCode(
          running ? (host.server?.accessCode ?? '') : '',
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Card(
              radius: LcbRadius.sheetLarge,
              child: ClickGestureDetector(
                key: const Key('tv_web_toggle'),
                behavior: HitTestBehavior.opaque,
                onTap: _busy ? null : () => _toggle(!running),
                child: SizedBox(
                  height: 66,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
                    child: Row(
                      children: [
                        _IconDisc(
                          icon: Icons.desktop_windows,
                          color: LcbColors.sysIndigo,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            '开启网页服务',
                            style: TextStyle(
                              fontSize: LcbType.section,
                              fontWeight: FontWeight.w600,
                              color: LcbColors.dialogTitle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _Switch(value: running, enabled: !_busy),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 0),
              child: Text(
                _intro,
                key: const Key('tv_web_intro'),
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  height: 1.32,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ),
            if (running) ...[
              const SizedBox(height: 23),
              _Card(
                radius: LcbRadius.sheetLarge,
                child: Padding(
                  key: const Key('tv_web_card'),
                  padding: const EdgeInsets.fromLTRB(16, 26, 16, 25),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '在电脑浏览器里打开',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: LcbType.bodyLarge,
                          height: 1.2,
                          color: LcbColors.settingsQuiet,
                        ),
                      ),
                      const SizedBox(height: 13),
                      ClickGestureDetector(
                        key: const Key('tv_web_url'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _copyAddress(address),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            address,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: LcbType.display,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                              color: LcbColors.primaryDim,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        '访问码',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: LcbType.bodyLarge,
                          height: 1.2,
                          color: LcbColors.settingsQuiet,
                        ),
                      ),
                      const SizedBox(height: 10),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          code,
                          key: const Key('tv_web_code'),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 46,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4,
                            height: 1.1,
                            color: LcbColors.dialogTitle,
                          ),
                        ),
                      ),
                      const SizedBox(height: 31),
                      Center(
                        child: QrImageView(
                          data: address,
                          key: const Key('tv_web_qr'),
                          size: 160,
                          padding: const EdgeInsets.all(3),
                          version: QrVersions.auto,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '平板或另一台手机可以直接扫码打开',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: LcbType.bodyLarge,
                          height: 1.2,
                          color: LcbColors.chevron,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 23, 10, 0),
                child: Text(
                  _bullets.join('\n'),
                  key: const Key('tv_web_bullets'),
                  style: TextStyle(
                    fontSize: LcbType.bodyLarge,
                    height: 1.57,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 扫码控制页的卡片：按原版实测用大圆角（28，与扫码输入页大卡片一致），行高 70。
class _ControlCard extends StatelessWidget {
  const _ControlCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: LcbColors.card,
        borderRadius: BorderRadius.circular(LcbRadius.sheetLarge),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 68,
                endIndent: 16,
                color: LcbColors.cardDivider,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 扫码控制页的列表行：高 70、36 圆盘图标、标题 16 / 副标题 13，
/// 右侧箭头距卡片右边 16。
class _ControlRow extends StatelessWidget {
  const _ControlRow({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return ClickGestureDetector(
      behavior: HitTestBehavior.opaque,
      focusDebugLabel: 'control-row:$title',
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        height: 70,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _IconDisc(icon: icon, color: color, size: 36),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.section,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.bodyLarge,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 17,
              color: LcbColors.chevron,
            ),
          ],
        ),
      ),
    );
  }
}
