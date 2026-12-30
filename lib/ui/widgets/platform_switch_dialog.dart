import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/spider_session.dart' show SpiderSearchSite;
import 'lcb_dialog_shell.dart' show LcbDialogShell;
import 'poster_art.dart' show PosterArt;
import 'remote_dialog_scope.dart' show showRemoteDialog;
import 'remote_focusable.dart' show ClickGestureDetector;

/// Signature of the real cross-site keyword search used by 换平台.
///
/// Mirrors [AppStore.searchRealStream] so the dialog can show how many of the
/// active source's sites have answered while results stream in.
typedef PlatformSearchStream = Stream<SpiderSearchSite>? Function(
  String keyword, {
  bool strict,
  void Function(int done, int total)? onProgress,
});

/// 详情页「换平台」：对齐原版 1.1.9 的跨站同名搜索弹框。
///
/// 原版把当前作品名并发发给当前源的所有站点，标题行显示 `正在其它平台找… done /
/// total`，完成后显示 `N 个平台有结果，选一个换过去`；下方是有结果的站点胶囊行，
/// 再下方是该站点命中的海报卡片，点卡片直接切到那一个站点的详情页。
Future<void> showPlatformSwitchDialog(
  BuildContext context, {
  required String title,
  required PlatformSearchStream? searchStream,
  required int totalSites,
  required void Function(MediaItem item)? openDetail,
  String? unavailableMessage,
}) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => PlatformSwitchDialog(
        title: title,
        searchStream: searchStream,
        totalSites: totalSites,
        openDetail: openDetail,
        unavailableMessage: unavailableMessage,
      ),
    );

class PlatformSwitchDialog extends StatefulWidget {
  const PlatformSwitchDialog({
    super.key,
    required this.title,
    required this.searchStream,
    required this.totalSites,
    this.openDetail,
    this.shellKey,
    this.closeKey,
    this.unavailableMessage,
  });

  final String title;
  final PlatformSearchStream? searchStream;
  final int totalSites;
  final void Function(MediaItem item)? openDetail;
  final Key? shellKey;
  final Key? closeKey;

  /// 无法发起跨平台查找时展示的真实原因（无搜索环境、直播源、缺运行时、
  /// 资源没有可搜索平台……）。有值时不显示「没有找到」，因为搜索根本没发生。
  final String? unavailableMessage;

  @override
  State<PlatformSwitchDialog> createState() => _PlatformSwitchDialogState();
}

class _PlatformSwitchDialogState extends State<PlatformSwitchDialog> {
  StreamSubscription<SpiderSearchSite>? _sub;
  final Map<String, List<MediaItem>> _bySite = {};
  String? _selectedSite;
  int _done = 0;
  int _total = 0;
  bool _complete = false;
  String? _unavailable;

  static const _fallbackUnavailable = '当前无法发起跨平台查找，请稍后再试。';

  @override
  void initState() {
    super.initState();
    _total = widget.totalSites;
    final search = widget.searchStream;
    if (search == null) {
      _complete = true;
      _unavailable = widget.unavailableMessage ?? _fallbackUnavailable;
      return;
    }
    final stream = search(
      widget.title,
      strict: false,
      onProgress: (done, total) {
        if (!mounted) return;
        setState(() {
          _done = done;
          if (total > 0) _total = total;
        });
      },
    );
    if (stream == null) {
      _complete = true;
      _unavailable = widget.unavailableMessage ?? _fallbackUnavailable;
      return;
    }
    _sub = stream.listen(
      (group) {
        if (!mounted || group.items.isEmpty) return;
        setState(() {
          _bySite.putIfAbsent(group.site, () => []).addAll(group.items);
          _selectedSite ??= group.site;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() => _complete = true);
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _complete = true);
      },
      cancelOnError: true,
    );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Widget _status() {
    if (_unavailable != null) {
      return Flexible(
        child: Text(
          '无法跨平台查找',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: LcbColors.settingsQuiet),
        ),
      );
    }
    if (!_complete) {
      final progress = _total > 0 ? ' $_done / $_total' : '';
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: LcbColors.primaryDim,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '正在其它平台找${widget.title}...$progress',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ),
        ],
      );
    }
    final count = _bySite.length;
    return Flexible(
      child: Text(
        count > 0
            ? '$count 个平台有结果，选一个换过去'
            : '没有找到其它平台的同名作品',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: LcbColors.settingsQuiet),
      ),
    );
  }

  Widget _chip(String site, bool selected) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ClickGestureDetector(
        key: ValueKey('platform-switch-chip-$site'),
        focusDebugLabel: 'platform-switch-chip',
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selectedSite = site),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? LcbColors.primaryDim : LcbColors.dialogField,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              site,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : LcbColors.text,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hitCard(MediaItem item) {
    final exact = item.title == widget.title;
    return SizedBox(
      width: 104,
      child: ClickGestureDetector(
        key: ValueKey('platform-switch-hit-${item.siteKey ?? ''}-${item.id}'),
        focusDebugLabel: 'platform-switch-hit',
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Navigator.of(context).pop();
          widget.openDetail?.call(item);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 104,
                height: 140,
                child: PosterArt(
                  seed: item.posterSeed,
                  image: item.image,
                  title: item.title,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: exact ? LcbColors.primaryDim : LcbColors.text,
              ),
            ),
            if (item.tag != null && item.tag!.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                item.tag!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: LcbColors.textTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sites = _bySite.keys.toList(growable: false);
    final hits = _selectedSite == null
        ? const <MediaItem>[]
        : (_bySite[_selectedSite] ?? const <MediaItem>[]);
    final scrollConfig = ScrollConfiguration.of(context);
    return LcbDialogShell(
      key: widget.shellKey,
      closeKey: widget.closeKey,
      title: '换平台',
      width: 700,
      expand: true,
      flexibleChild: true,
      bottomPadding: 24,
      titleActions: [_status()],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 胶囊行与顶部标题留出明显间距，对齐原版换平台弹框。
          const SizedBox(height: 12),
          if (sites.isNotEmpty)
            SizedBox(
              height: 38,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  scrollbars: false,
                  // 站点多时胶囊行横向溢出；桌面端默认不认鼠标拖动，显式放开
                  // 才能像原版那样左右滑动看全所有平台。
                  dragDevices: {
                    ...scrollConfig.dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: ListView.separated(
                  key: const ValueKey('platform-switch-chips'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  itemCount: sites.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) =>
                      _chip(sites[i], sites[i] == _selectedSite),
                ),
              ),
            ),
          const SizedBox(height: 14),
          if (hits.isEmpty)
            SizedBox(
              height: 150,
              child: Center(
                child: Text(
                  _unavailable ??
                      (_complete
                          ? '没有找到其它平台的同名作品，可以在「资源」页切换这个作品的站点。'
                          : '正在其它平台找${widget.title}...'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.start,
                  children: [for (final item in hits) _hitCard(item)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
