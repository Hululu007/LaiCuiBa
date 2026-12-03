import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/follow_client.dart';
import '../../services/store.dart';
import '../widgets/follow_account_dialogs.dart';
import '../widgets/remote_dialog_scope.dart';

/// 追剧页：追更列表与剧集更新日历。
///
/// 原版明文「把作品加入追更，更新会显示在这里的日历上」「日 没有追更的剧集更新」。
/// 这里按账号真实拉取：未登录时给出去哪登录的说明，不显示假日历；
/// 已登录但没有更新时如实空态。
class FollowCalendarPage extends StatefulWidget {
  const FollowCalendarPage({super.key, this.clientFactory});

  /// 测试可注入假 client；生产用 store 里的账号构造。
  final FollowClient Function(FollowAccount account)? clientFactory;

  @override
  State<FollowCalendarPage> createState() => _FollowCalendarPageState();
}

class _FollowCalendarPageState extends State<FollowCalendarPage> {
  List<FollowCalendarEntry> _calendar = const [];
  bool _loading = false;
  String? _error;
  FollowPlatform? _loadedFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadIfNeeded();
  }

  Future<void> _loadIfNeeded() async {
    final store = StoreScope.of(context);
    final platform = store.followPlatform;
    final account = platform == FollowPlatform.none
        ? null
        : store.followAccount(platform);
    if (account == null || !account.isLoggedIn) {
      if (_loadedFor != null) {
        setState(() {
          _loadedFor = null;
          _calendar = const [];
          _error = null;
        });
      }
      return;
    }
    if (_loadedFor == platform && !_loading) return;
    _loadedFor = platform;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = widget.clientFactory?.call(account) ??
          FollowClient(
            platform: platform,
            token: account.accessToken,
          );
      final entries = await client.fetchCalendar(
        nowMs: DateTime.now().millisecondsSinceEpoch,
        follows: store.follows,
      );
      if (!mounted) return;
      setState(() {
        _calendar = entries;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // Trakt token 有效期 7 天；401 时明确引导重新登录，不让用户以为没更新。
        _error = '$error'.contains('401')
            ? '账号登录已失效，请到 设置 → 账号管理 重新登录'
            : '没有取到日历：$error';
      });
    }
  }

  Future<void> _refresh() async {
    _loadedFor = null;
    await _loadIfNeeded();
  }

  /// 空态的登录按钮：让用户选平台，走真授权/真令牌校验，结果写进 store。
  Future<void> _chooseLogin(BuildContext context, AppStore store) async {
    final platform = await showRemoteDialog<FollowPlatform>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('选择追更平台'),
        content: const SizedBox(
          width: 320,
          child: Text(
            'Trakt 用设备码在浏览器授权，Bangumi 用个人令牌。'
            '凭据只保存在本机，不进备份。',
            style: TextStyle(fontSize: 13, color: LcbColors.textSecondary),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(FollowPlatform.trakt),
            child: const Text('Trakt'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(FollowPlatform.bangumi),
            child: const Text('Bangumi'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (platform == null || !context.mounted) return;
    FollowAccount? account;
    if (platform == FollowPlatform.trakt) {
      account = await showTraktLoginDialog(
        context,
        buildClient: () => FollowClient(
          platform: platform,
          token: '',
        ),
      );
    } else if (platform == FollowPlatform.bangumi) {
      account = await showBangumiLoginDialog(
        context,
        buildClient: (token) => FollowClient(
          platform: platform,
          token: token,
        ),
      );
    }
    if (account == null || !mounted) return;
    await store.saveFollowAccount(account);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final platform = store.followPlatform;
    final account = platform == FollowPlatform.none
        ? null
        : store.followAccount(platform);
    if (account == null || !account.isLoggedIn) {
      return Center(
        child: _EmptyHint(
          icon: CupertinoIcons.calendar,
          title: '还没有登录 Trakt 或 Bangumi',
          subtitle: '登录任意一个后，在影视详情页点「追更」把作品加入追更，'
              '更新会显示在这里的日历上。到 设置 → 账号管理 登录。',
          action: Padding(
            padding: const EdgeInsets.only(top: 22),
            child: SizedBox(
              width: 168,
              height: 42,
              child: ElevatedButton(
                onPressed: () => _chooseLogin(context, store),
                style: ElevatedButton.styleFrom(
                  backgroundColor: LcbColors.primaryDim,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  '去登录',
                  style: TextStyle(fontSize: 15, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '追更中  ${store.follows.length} 部 · ${platform.label}',
                    style: const TextStyle(
                      fontSize: 14,
                      color: LcbColors.textSecondary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '刷新日历',
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: _loading ? null : _refresh,
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: _EmptyHint(
                          icon: CupertinoIcons.wifi_slash,
                          title: _error!,
                          subtitle: '点右上角刷新重试',
                        ),
                      )
                    : _calendar.isEmpty
                        ? const Center(
                            child: _EmptyHint(
                              icon: CupertinoIcons.calendar,
                              title: '没有追更的剧集更新',
                              subtitle: '追更的作品有新集播出时会出现在这里',
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                            itemCount: _calendar.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final entry = _calendar[i];
                              return ListTile(
                                dense: true,
                                leading: Container(
                                  width: 44,
                                  alignment: Alignment.center,
                                  child: Text(
                                    entry.airDate.length >= 10
                                        ? entry.airDate.substring(5, 10)
                                        : entry.airDate,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: LcbColors.textSecondary,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  entry.showTitle,
                                  style: const TextStyle(fontSize: 14),
                                ),
                                subtitle: Text(
                                  '${entry.episodeLabel} ${entry.episodeTitle}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: LcbColors.textSecondary,
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

/// 与收藏页共用的空态提示（本文件内私有，避免跨文件耦合）。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 48),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 52, color: LcbColors.textSecondary.withAlpha(120)),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, color: LcbColors.text),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12.5,
            color: LcbColors.textSecondary,
            height: 1.5,
          ),
        ),
        if (action != null) action!,
      ],
    ),
  );
}
