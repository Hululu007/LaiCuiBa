import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../widgets/remote_focusable.dart';

/// One searchable setting row, lifted from the real settings row builders so
/// the index can never drift from what the settings page actually shows.
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.title,
    required this.subtitle,
    required this.path,
    required this.subPage,
  });

  final String title;
  final String? subtitle;

  /// Original-style breadcrumb, e.g. 设置·数据与存储·数据.
  final String path;

  /// Sub-page id to open when the result is tapped. Empty means the settings
  /// root itself.
  final String subPage;

  bool matches(String query) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return title.toLowerCase().contains(q) ||
        (subtitle?.toLowerCase().contains(q) ?? false) ||
        path.toLowerCase().contains(q);
  }
}

/// Original 1.0.6 搜索设置 view. It opens INSIDE the settings content area —
/// the sidebar / bottom navigation stays fixed — and the shell header shows
/// the ← 搜索设置 title. No Scaffold, no AppBar, no Navigator route.
class SettingsSearchView extends StatefulWidget {
  const SettingsSearchView({
    super.key,
    required this.entries,
    required this.onPick,
  });

  final List<SettingsSearchEntry> entries;
  final void Function(SettingsSearchEntry entry) onPick;

  @override
  State<SettingsSearchView> createState() => _SettingsSearchViewState();
}

class _SettingsSearchViewState extends State<SettingsSearchView> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<SettingsSearchEntry> get _results =>
      widget.entries.where((e) => e.matches(_query)).toList();

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 40,
          decoration: BoxDecoration(
            color: LcbColors.searchFill,
            borderRadius: BorderRadius.circular(LcbRadius.control),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(
                CupertinoIcons.search,
                size: 17,
                color: LcbColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const ValueKey('settings-search-field'),
                  controller: _controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: '搜索设置项',
                    border: InputBorder.none,
                    isDense: true,
                  ),
                  style: TextStyle(fontSize: LcbType.title, color: LcbColors.text),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
              ),
              if (_query.isNotEmpty)
                ClickGestureDetector(
                  key: const ValueKey('settings-search-clear'),
                  onTap: () {
                    _controller.clear();
                    setState(() => _query = '');
                  },
                  child: Padding(
padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(
                      CupertinoIcons.clear_circled_solid,
                      size: 16,
                      color: LcbColors.textTertiary,
                    ),
                  ),
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Text(
            '${results.length} 个结果',
            key: const ValueKey('settings-search-count'),
            style: TextStyle(fontSize: LcbType.caption, color: LcbColors.settingsQuiet),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: results.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) =>
                _SettingsSearchResult(entry: results[i], onPick: widget.onPick),
          ),
        ),
      ],
    );
  }
}

class _SettingsSearchResult extends StatelessWidget {
  const _SettingsSearchResult({required this.entry, required this.onPick});

  final SettingsSearchEntry entry;
  final void Function(SettingsSearchEntry entry) onPick;

  @override
  Widget build(BuildContext context) {
    return ClickGestureDetector(
      key: ValueKey('settings-search-result-${entry.title}'),
      onTap: () => onPick(entry),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: LcbColors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                CupertinoIcons.settings,
                size: 18,
                color: LcbColors.primary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: LcbType.title,
                      fontWeight: FontWeight.w500,
                      color: LcbColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.path,
                    style: TextStyle(
                      fontSize: LcbType.caption,
                      color: LcbColors.settingsQuiet,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: LcbColors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
