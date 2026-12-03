import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/follow_client.dart';
import '../../services/short_drama_follow.dart';
import '../../services/store.dart';
import '../../services/tmdb.dart';
import 'package:lai_cui_ba/ui/widgets/remote_dialog_scope.dart';

class FavoritePick {
  const FavoritePick({this.folderId, this.newFolderName});

  final String? folderId;
  final String? newFolderName;
}

/// 换平台：原版会跨源搜同名作品。当前没有跨源搜索服务，给真空态，
/// 不列看起来像结果其实没数据的卡片。
Future<void> showPlatformDialog(BuildContext context, String title) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('换平台 · $title'),
        content: const SizedBox(
          width: 400,
          child: Text(
            '正在搜索其他平台…\n\n当前没有可用的跨源搜索结果。可以在「资源」页切换有这个作品的站点。',
            style: TextStyle(fontSize: 13, color: LcbColors.textSecondary),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );

/// 一集可交给下载工具的地址。
///
/// 对需要 `play()` 二次解析的源，detail 里的 url 只是交给 playerContent 的 id，
/// 直接复制会给用户一个假地址；那一类必须由调用方传入解析器拿真实地址。
/// 其余源直接取 detail 里已经写好的 URL。解析不出来就返回空串，绝不编造。
Future<String> resolveDownloadUrl({
  required PlayLine? line,
  required int index,
  Future<String> Function(int index)? resolveUrl,
}) async {
  if (resolveUrl != null) return resolveUrl(index);
  if (line == null || index < 0 || index >= line.episodes.length) return '';
  return line.episodes[index].url;
}

/// 一键复制时逐集解析：顺序执行，避免对同一源同时发一堆 play 请求。
///
/// 失败的集跳过并计数，不让一集失败把整批地址都吞掉。每条保留原始下标，
/// 这样跳过中间集后仍能按集号找回剧集名——只返回 URL 列表会把对应关系丢掉。
Future<({List<({int index, String url})> entries, int failed})>
    resolveAllDownloadUrls({
  required int count,
  required PlayLine? line,
  Future<String> Function(int index)? resolveUrl,
}) async {
  final entries = <({int index, String url})>[];
  var failed = 0;
  for (var i = 0; i < count; i++) {
    final url = await resolveDownloadUrl(
      line: line,
      index: i,
      resolveUrl: resolveUrl,
    );
    if (url.isEmpty) {
      failed++;
    } else {
      entries.add((index: i, url: url));
    }
  }
  return (entries: entries, failed: failed);
}

/// 把解析结果写成「剧集名<TAB>URL」每行一条，纯文本，交给用户自己的下载工具。
///
/// 下载器不会解析 URL 里嵌的名字，所以名字单独放一列：人眼能看出是哪一集，
/// 常见脚本 `while read -r name url` 也能直接拆开批量命名。剧集名里的 TAB /
/// 换行压成空格，避免破坏每行的两列结构；数量对不上时回退为「第N集」。
String formatDownloadList(
  List<String> episodes,
  List<({int index, String url})> entries,
) {
  final lines = <String>[];
  for (final entry in entries) {
    final name = entry.index >= 0 && entry.index < episodes.length
        ? episodes[entry.index].replaceAll(RegExp(r'[\t\n\r]'), ' ').trim()
        : '第${entry.index + 1}集';
    lines.add('$name\t${entry.url}');
  }
  return lines.join('\n');
}

/// 下载：不内置下载器，把真实播放地址交给用户自己的下载工具。
///
/// 原版有「交给下载工具 / 复制播放地址 / 已交给下载工具」这套明文，模块清单里
/// 也有 `services/download/external_downloader.dart`。Windows 构建没有应用间
/// 下载 intent，因此这一步落到剪贴板，由用户粘贴到常用工具；不假装已经启动
/// 了外部下载器。
Future<void> showDownloadDialog(
  BuildContext context,
  List<String> episodes, {
  PlayLine? line,
  Future<String> Function(int index)? resolveUrl,
}) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => _DownloadDialog(
        episodes: episodes,
        line: line,
        resolveUrl: resolveUrl,
      ),
    );

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({
    required this.episodes,
    required this.line,
    required this.resolveUrl,
  });

  final List<String> episodes;
  final PlayLine? line;
  final Future<String> Function(int index)? resolveUrl;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  bool _copying = false;

  Future<void> _copyOne(int index) async {
    // 在 await 之前取 messenger：异步解析期间弹框可能被关掉。
    final messenger = ScaffoldMessenger.maybeOf(context);
    final url = await resolveDownloadUrl(
      line: widget.line,
      index: index,
      resolveUrl: widget.resolveUrl,
    );
    if (url.isEmpty) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('没有返回播放地址，请换一条线路')),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    messenger?.showSnackBar(const SnackBar(content: Text('已复制地址')));
  }

  Future<void> _copyAll() async {
    if (_copying) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _copying = true);
    try {
      final result = await resolveAllDownloadUrls(
        count: widget.episodes.length,
        line: widget.line,
        resolveUrl: widget.resolveUrl,
      );
      if (result.entries.isEmpty) {
        messenger?.showSnackBar(
          const SnackBar(content: Text('没有返回播放地址，请换一条线路')),
        );
        return;
      }
      await Clipboard.setData(
        ClipboardData(
          text: formatDownloadList(widget.episodes, result.entries),
        ),
      );
      final message = result.failed == 0
          ? '已复制 ${result.entries.length} 个播放地址'
          : '已复制 ${result.entries.length} 个播放地址，${result.failed} 个解析失败';
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      title: Row(
        children: [
          const Expanded(
            child: Text(
              '下载',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: LcbColors.text,
              ),
            ),
          ),
          Text(
            '共 ${widget.episodes.length} 集',
            style: const TextStyle(
              fontSize: 12,
              color: LcbColors.textSecondary,
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: LcbColors.card,
                borderRadius: BorderRadius.circular(
                  LcbMetrics.settingsCardRadius,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Expanded(
                    child: Text(
                      '复制播放地址，交给下载工具',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: LcbColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _copying ? null : _copyAll,
                    icon: Icon(
                      _copying ? Icons.hourglass_top : Icons.copy_all,
                      size: 15,
                    ),
                    label: Text(_copying ? '正在解析…' : '复制全部'),
                    style: FilledButton.styleFrom(
                      backgroundColor: LcbColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      minimumSize: const Size(0, 40),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: LcbColors.card,
                  borderRadius: BorderRadius.circular(
                    LcbMetrics.settingsCardRadius,
                  ),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: widget.episodes.length,
                  separatorBuilder: (_, __) => const Divider(
                    height: 1,
                    thickness: 1,
                    indent: 52,
                    endIndent: 12,
                    color: LcbColors.cardDivider,
                  ),
                  itemBuilder: (_, i) => ListTile(
                    dense: true,
                    leading: Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: LcbColors.surface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: LcbColors.textSecondary,
                        ),
                      ),
                    ),
                    title: Text(
                      '${i + 1}. ${widget.episodes[i]}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: LcbColors.text,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: '复制本集',
                      icon: const Icon(
                        Icons.copy_all,
                        size: 18,
                        color: LcbColors.primaryDim,
                      ),
                      onPressed: () => _copyOne(i),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 18),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

/// 追更：原版会去 Trakt / Bangumi 匹配。
///
/// 生产由详情页传 [store] 与 TMDB Key，走真实流程：有账号 → 按片名在 TMDB
/// 搜索并让用户确认匹配 → 通过 [FollowClient] 加入/取消追更。没有账号或没有
/// TMDB Key 时如实说明，不假装匹配成功。
///
/// [store] 为空时（例如没有 StoreScope 的 widget 测试）保持旧的如实空态。
Future<void> showFollowDialog(
  BuildContext context,
  String title, {
  AppStore? store,
  String tmdbApiKey = '',
  MediaItem? item,
}) {
  // 1.1.9「在作品详情页点『追更』，选择『短剧』」。短剧追更走原资源，不需要
  // Trakt/Bangumi 账号；先让用户选哪种，再分别走各自的真实链路。
  if (store != null && item != null) {
    return _chooseFollowKind(context, title, store, tmdbApiKey, item);
  }
  if (store == null || store.followPlatform == FollowPlatform.none) {
    return showRemoteDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('追更'),
        content: SizedBox(
          width: 400,
          child: Text(
            '还没有登录 Trakt 或 Bangumi 账号。\n\n'
            '请先到 设置 → 账号管理 登录后，再把「$title」加入追更。',
            style: const TextStyle(
              fontSize: 13,
              color: LcbColors.textSecondary,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
  return showRemoteDialog<void>(
    context: context,
    builder: (_) => _FollowDialog(
      title: title,
      store: store,
      tmdbApiKey: tmdbApiKey,
    ),
  );
}

/// 追更方式选择。短剧走资源快照，平台走 Trakt/Bangumi 真 API。
Future<void> _chooseFollowKind(
  BuildContext context,
  String title,
  AppStore store,
  String tmdbApiKey,
  MediaItem item,
) async {
  final choice = await showRemoteDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('追更'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '「$title」用哪种方式追更？',
              style: const TextStyle(fontSize: 13.5),
            ),
            const SizedBox(height: 10),
            const Text(
              '短剧：从原资源跟踪季数和集数，支持整季上新与逐集更新，不需要账号。\n'
              '平台：登录 Trakt 或 Bangumi 后按账号追更。',
              style: TextStyle(
                fontSize: 12,
                color: LcbColors.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop('short'),
          child: const Text('短剧'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop('platform'),
          child: const Text('平台'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (choice == 'short') {
    await _toggleShortDramaFollow(context, store, item);
  } else if (choice == 'platform') {
    if (store.followPlatform == FollowPlatform.none) {
      if (context.mounted) {
        await showRemoteDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('追更'),
            content: const SizedBox(
              width: 380,
              child: Text(
                '还没有登录 Trakt 或 Bangumi 账号。\n\n'
                '请先到 设置 → 账号管理 登录，再按平台追更。',
                style: TextStyle(
                  fontSize: 13,
                  color: LcbColors.textSecondary,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('知道了'),

              ),
            ],
          ),
        );
      }
      return;
    }
    if (context.mounted) {
      return showRemoteDialog<void>(
        context: context,
        builder: (_) => _FollowDialog(
          title: title,
          store: store,
          tmdbApiKey: tmdbApiKey,
        ),
      );
    }
  }
}

/// 加入 / 取消短剧追更。没有站点或资源 id 时如实说明，不写一条永远查不了的快照。
Future<void> _toggleShortDramaFollow(
  BuildContext context,
  AppStore store,
  MediaItem item,
) async {
  final key = ShortDramaFollow.keyOf(item);
  final followed = store.isShortDramaFollowed(key);
  String message;
  if (followed) {
    await store.removeShortDramaFollow(key);
    message = '已取消短剧追更';
  } else {
    if ((item.siteKey ?? '').isEmpty || item.id.isEmpty) {
      message = '这个作品没有可用的播放资源，不能加入短剧追更';
    } else {
      await store.addShortDramaFollow(
        ShortDramaFollow.fromMedia(
          item,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      message = '已加入短剧追更';
    }
  }
  if (!context.mounted) return;
  await showRemoteDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('短剧追更'),
      content: SizedBox(width: 320, child: Text(message)),

      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

class _FollowDialog extends StatefulWidget {
  const _FollowDialog({
    required this.title,
    required this.store,
    required this.tmdbApiKey,
  });

  final String title;
  final AppStore store;
  final String tmdbApiKey;

  @override
  State<_FollowDialog> createState() => _FollowDialogState();
}

class _FollowDialogState extends State<_FollowDialog> {
  List<MediaItem> _matches = const [];
  bool _searching = false;
  bool _acting = false;
  String? _message;
  FollowClient? _client;

  @override
  void initState() {
    super.initState();
    final platform = widget.store.followPlatform;
    final account = widget.store.followAccount(platform);
    if (account != null) {
      _client = FollowClient(
        platform: platform,
        token: account.accessToken,
      );
    }
    _search();
  }

  Future<void> _search() async {
    if (widget.tmdbApiKey.trim().isEmpty) {
      setState(() => _message = '请先到 设置 → 账号管理 配置 TMDB API Key，才能匹配作品');
      return;
    }
    setState(() {
      _searching = true;
      _message = null;
    });
    try {
      final matches = await TmdbService.search(
        widget.tmdbApiKey,
        widget.title,
        kind: 'tv',
      );
      if (!mounted) return;
      setState(() {
        _matches = matches.take(5).toList();
        _searching = false;
      });
      if (_matches.isEmpty) {
        setState(() => _message = 'TMDB 没有找到匹配的作品，换个片名或稍后再试');
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _message = 'TMDB 匹配失败：$error';
      });
    }
  }

  Future<void> _toggle(MediaItem match, bool followed) async {
    final client = _client;
    if (client == null || _acting) return;
    final tmdbId = match.id.replaceFirst('tmdb-', '');
    final key = 'follow-${client.platform.storageKey}-$tmdbId';
    setState(() => _acting = true);
    try {
      FollowEntry? existing;
      for (final entry in widget.store.follows) {
        if (entry.key == key) {
          existing = entry;
          break;
        }
      }
      if (followed && existing != null) {
        await client.removeFollow(
          externalId: existing.externalId,
          tmdbId: tmdbId,
        );
        await widget.store.removeFollow(key);
      } else {
        await client.addFollow(
          externalId: tmdbId,
          tmdbId: tmdbId,
          title: match.title,
        );
        await widget.store.addFollow(FollowEntry(
          key: key,
          title: match.title,
          platform: client.platform,
          externalId: tmdbId,
          tmdbId: tmdbId,
          poster: match.image ?? '',
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ));
      }
      if (!mounted) return;
      setState(() {
        _acting = false;
        _message = followed ? '已取消追更' : '已加入追更';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _acting = false;
        _message = '追更操作失败：$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        const Expanded(child: Text('追更')),
        Text(
          widget.store.followPlatform.label,
          style: const TextStyle(fontSize: 12, color: LcbColors.textSecondary),
        ),
      ],
    ),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '正在 ${widget.store.followPlatform.label} 里匹配「${widget.title}」',
            style: const TextStyle(fontSize: 12.5, color: LcbColors.textSecondary),
          ),
          const SizedBox(height: 12),
          if (_searching)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _matches.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final match = _matches[i];
                  final key = 'follow-${widget.store.followPlatform.storageKey}-'
                      '${match.id.replaceFirst('tmdb-', '')}';
                  final followed = widget.store.isFollowed(key);
                  return ListTile(
                    dense: true,
                    title: Text(match.title),
                    subtitle: match.year == null
                        ? null
                        : Text('${match.year}', style: const TextStyle(fontSize: 12)),
                    trailing: FilledButton.tonal(
                      onPressed: _acting ? null : () => _toggle(match, followed),
                      child: Text(followed ? '取消追更' : '加入追更'),
                    ),
                  );
                },
              ),
            ),
          if (_message != null) ...[
            const SizedBox(height: 10),
            Text(
              _message!,
              style: const TextStyle(fontSize: 12.5, color: LcbColors.primary),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ],
  );
}

/// 收藏到：原版是收藏夹选择而非直接翻转一个布尔值。
Future<FavoritePick?> showFavoriteFolderDialog(
  BuildContext context,
  List<FavoriteFolder> folders,
) => showRemoteDialog<FavoritePick>(
  context: context,
  builder: (_) => _FavoriteFolderDialog(folders: folders),
);

class _FavoriteFolderDialog extends StatefulWidget {
  const _FavoriteFolderDialog({required this.folders});

  final List<FavoriteFolder> folders;

  @override
  State<_FavoriteFolderDialog> createState() => _FavoriteFolderDialogState();
}

class _FavoriteFolderDialogState extends State<_FavoriteFolderDialog> {
  String? _selected;
  bool _creating = false;
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('收藏到'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final folder in widget.folders)
            ListTile(
              dense: true,
              leading: Icon(
                _selected == folder.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 18,
                color: _selected == folder.id
                    ? LcbColors.primary
                    : LcbColors.textSecondary,
              ),
              title: Text(folder.name),
              onTap: () => setState(() {
                _selected = folder.id;
                _creating = false;
              }),
            ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.create_new_folder, size: 18),
            title: const Text('新建收藏夹'),
            selected: _creating,
            onTap: () => setState(() => _creating = true),
          ),
          if (_creating)
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '收藏夹名称',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () {
          if (_creating) {
            final name = _controller.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop(FavoritePick(newFolderName: name));
          } else {
            Navigator.of(context).pop(FavoritePick(folderId: _selected));
          }
        },
        child: const Text('确定'),
      ),
    ],
  );
}
