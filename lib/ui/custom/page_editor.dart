import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../services/app_icons.dart';
import '../../services/spider_client.dart';
import '../../services/tmdb.dart';
import '../../services/widgets/widget_center.dart';
import '../../services/widgets/widget_models.dart';
import 'package:lai_cui_ba/ui/widgets/remote_dialog_scope.dart';
import 'package:lai_cui_ba/ui/widgets/remote_focusable.dart';

/// 1.1.9 的页面编辑器是设置里的子页面，右上 ✓ 保存。
/// 老调用方仍可用 [showPageEditor] 弹框；设置页直接嵌 [PageEditorContent]。
class PageEditorController {
  Future<void> Function()? save;
  VoidCallback? onSaved;
}

Future<bool> showPageEditor(
  BuildContext context, {
  CustomPage? page,
}) async {
  final controller = PageEditorController();
  final saved = await showRemoteDialog<bool>(
    context: context,
    barrierColor: const Color(0x60000000),
    builder: (ctx) {
      controller.onSaved = () => Navigator.of(ctx).pop(true);
      return AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(page == null ? '新建页面' : '编辑页面'),
        content: SizedBox(
          width: 620,
          child: PageEditorContent(page: page, controller: controller),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => controller.save?.call(),
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
  return saved ?? false;
}

class PageEditorContent extends StatefulWidget {
  const PageEditorContent({
    super.key,
    this.page,
    this.controller,
    this.embedded = false,
  });

  final CustomPage? page;
  final PageEditorController? controller;

  /// Embedded in a settings sub-page: the shell owns the title and ✓ action.
  final bool embedded;

  @override
  State<PageEditorContent> createState() => _PageEditorState();
}

class _PageEditorState extends State<PageEditorContent> {
  late final TextEditingController _name = TextEditingController(
    text: widget.page?.name ?? '',
  );
  late String _iconId = widget.page?.iconId ?? '';
  late final bool _translucent = widget.page?.translucent ?? false;
  late CarouselConfig _carousel = widget.page?.carousel ?? const CarouselConfig();
  late List<PageSection> _sections = [
    ...widget.page?.sections ?? const <PageSection>[],
  ];
  late final Future<List<SpiderClass>> _categories = StoreScope.of(
    context,
  ).homeCategoriesReal();
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller?.save = _save;
  }

  @override
  void dispose() {
    if (widget.controller?.save == _save) widget.controller?.save = null;
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final page = CustomPage(
      id: widget.page?.id ?? newPageId(),
      name: _name.text.trim(),
      iconId: _iconId,
      translucent: _translucent,
      carousel: _carousel,
      sections: _sections,
    );
    await WidgetCenter.savePage(StoreScope.of(context), page);
    if (!mounted) return;
    final onSaved = widget.controller?.onSaved;
    if (onSaved != null) {
      onSaved();
      return;
    }
    Navigator.of(context).pop(true);
  }

  Future<void> _pickIcon() async {
    final icons = await loadAppIcons();
    if (!mounted) return;
    final picked = await showRemoteDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('页面图标'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(''),
            child: const Text('默认图标'),
          ),
          for (final icon in icons)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(icon.id),
              child: Text(icon.name),
            ),
        ],
      ),
    );
    if (picked != null) setState(() => _iconId = picked);
  }

  Future<void> _editName() async {
    final controller = TextEditingController(text: _name.text);
    final picked = await showRemoteDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('名称'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(isDense: true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('完成'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    setState(() => _name.text = picked);
  }

  Future<void> _addSection() async {
    final categories = await _categories;
    if (!mounted) return;
    if (categories.isEmpty) {
      setState(() => _error = '这个资源没有分类，先给资源加一个可用的站点');
      return;
    }
    final edited = await showRemoteDialog<PageSection>(
      context: context,
      builder: (_) => _SectionEditor(
        categories: categories,
        section: PageSection(
          id: newSectionId(),
          categoryId: categories.first.typeId,
          categoryName: categories.first.name,
        ),
      ),
    );
    if (edited == null) return;
    setState(() {
      _sections = [..._sections, edited];
      _error = null;
    });
  }

  Future<void> _editSection(int index) async {
    final original = _sections[index];
    final categories = await _categories;
    if (!mounted) return;
    final edited = await showRemoteDialog<PageSection>(
      context: context,
      builder: (_) => _SectionEditor(
        categories: categories,
        section: original,
      ),
    );
    if (edited == null) return;
    setState(() => _sections = [
      for (var i = 0; i < _sections.length; i++)
        if (i == index) edited else _sections[i],
    ]);
  }

  /// 轮播图的数据源和组件区域共用一套取数出口；这里只是把展示方式固定为
  /// 轮播，避免用户选了网格却发现页面顶部仍然画 Banner。
  Future<void> _editCarousel() async {
    final categories = await _categories;
    if (!mounted) return;
    final section = _carousel.section ??
        PageSection(
          id: newSectionId(),
          title: '轮播图',
          view: SectionView.hero,
          categoryId: categories.isNotEmpty ? categories.first.typeId : '',
          categoryName: categories.isNotEmpty ? categories.first.name : '',
        );
    final edited = await showRemoteDialog<PageSection>(
      context: context,
      builder: (_) => _SectionEditor(
        categories: categories,
        section: section,
        heroOnly: true,
      ),
    );
    if (edited == null || !mounted) return;
    setState(() => _carousel = CarouselConfig(
      enabled: true,
      section: edited.copyWith(view: SectionView.hero),
    ));
  }

  void _move(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _sections.length) return;
    setState(() {
      final next = [..._sections];
      final item = next.removeAt(index);
      next.insert(target, item);
      _sections = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim().isEmpty ? '新页面' : _name.text.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.embedded) ...[
          Row(
            children: [
              Text(
                widget.page == null ? '新建页面' : '编辑页面',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: LcbColors.text,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(
                  CupertinoIcons.xmark,
                  size: 16,
                  color: LcbColors.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        const _SectionLabel('页面外观'),
        _card([
          _editorRow(
            title: '图标',
            trailing: const Icon(
              CupertinoIcons.square_grid_2x2,
              size: 16,
              color: LcbColors.settingsQuiet,
            ),
            onTap: _pickIcon,
          ),
          _editorRow(title: '名称', value: name, onTap: _editName),
        ]),
        const SizedBox(height: 16),
        const _SectionLabel('轮播图'),
        _card([
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text(
                    '启用轮播图',
                    style: TextStyle(fontSize: 15, color: LcbColors.text),
                  ),
                  const Spacer(),
                  Switch(
                    value: _carousel.enabled,
                    onChanged: (value) => setState(
                      () => _carousel = _carousel.copyWith(enabled: value),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_carousel.enabled)
            _editorRow(
              title: '数据源',
              value: _carouselLabel(_carousel.section),
              onTap: _editCarousel,
            ),
        ]),
        const SizedBox(height: 16),
        const _SectionLabel('组件'),
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 10, 12),
          child: Text(
            '点下方 + 新增组件区域：先选展示方式，再选数据来自哪个组件仓库、TMDB 或资源的分类。',
            style: TextStyle(fontSize: 12.5, color: LcbColors.settingsQuiet),
          ),
        ),
        for (var i = 0; i < _sections.length; i++) ...[
          _SectionRow(
            section: _sections[i],
            canMoveUp: i > 0,
            canMoveDown: i < _sections.length - 1,
            onEdit: () => _editSection(i),
            onUp: () => _move(i, -1),
            onDown: () => _move(i, 1),
            onDelete: () => setState(() => _sections.removeAt(i)),
          ),
          const SizedBox(height: 6),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: LcbColors.sysRed),
            ),
          ),
        const SizedBox(height: 18),
        Center(
          child: GestureDetector(
            onTap: _addSection,
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: LcbColors.searchFill,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                CupertinoIcons.add,
                size: 18,
                color: LcbColors.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(List<Widget> rows) => DecoratedBox(
    decoration: BoxDecoration(
      color: LcbColors.card,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(children: rows),
  );

  Widget _editorRow({
    required String title,
    String? value,
    Widget? trailing,
    required VoidCallback onTap,
  }) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 15, color: LcbColors.text),
            ),
            const Spacer(),
            if (value != null)
              Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            if (trailing != null) trailing,
            const SizedBox(width: 4),
            const Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: LcbColors.chevron,
            ),
          ],
        ),
      ),
    ),
  );
}

/// 页面编辑器「数据源」那一行显示的真实来源名，未选时明说未选择。
String _carouselLabel(PageSection? section) {
  if (section == null) return '未选择';
  return switch (section.source) {
    SectionSource.category => '资源 · ${section.categoryName.isEmpty ? '未选择分类' : section.categoryName}',
    SectionSource.tmdb =>
      'TMDB · ${TmdbPreset.of(section.categoryId).label}',
    SectionSource.widget => section.widgetId.isEmpty
        ? '组件仓库 · 未选择'
        : '组件仓库 · ${section.widgetId}',
  };
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12, color: LcbColors.textSecondary),
    ),
  );
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({
    required this.section,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onEdit,
    required this.onUp,
    required this.onDown,
    required this.onDelete,
  });

  final PageSection section;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onEdit;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final title = section.title.trim().isEmpty
        ? section.categoryName
        : section.title.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: LcbColors.card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: RemoteGestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onEdit,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? '未命名区域' : title,
                    style: const TextStyle(fontSize: 13.5, color: LcbColors.text),
                  ),
                  Text(
                    '${section.view.label} · ${section.source.label}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: LcbColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          _iconButton(CupertinoIcons.up_arrow, onUp, canMoveUp),
          _iconButton(CupertinoIcons.down_arrow, onDown, canMoveDown),
          _iconButton(CupertinoIcons.trash, onDelete, true),
        ],
      ),
    );
  }

  Widget _iconButton(IconData icon, VoidCallback onTap, bool enabled) =>
      IconButton(
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, size: 15),
        splashRadius: 14,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      );
}

class _SectionEditor extends StatefulWidget {
  const _SectionEditor({
    required this.categories,
    required this.section,
    this.heroOnly = false,
  });

  final List<SpiderClass> categories;
  final PageSection section;

  /// 页面顶部的轮播图只选数据源，展示方式固定为原版的轮播。
  final bool heroOnly;

  @override
  State<_SectionEditor> createState() => _SectionEditorState();
}

class _SectionEditorState extends State<_SectionEditor> {
  late final TextEditingController _title = TextEditingController(
    text: widget.section.title,
  );
  late SectionView _view = widget.section.view;
  late SectionSource _source = widget.section.source;
  late String _categoryId = widget.section.categoryId;
  late final List<WidgetInfo> _widgets = WidgetCenter.widgets(
    StoreScope.of(context),
  );
  late String _widgetId = widget.section.widgetId.isNotEmpty
      ? widget.section.widgetId
      : (_widgets.isNotEmpty ? _widgets.first.id : '');
  late String _moduleId = widget.section.moduleId.isNotEmpty
      ? widget.section.moduleId
      : (_widgets.isNotEmpty && _widgets.first.modules.isNotEmpty
          ? _widgets.first.modules.first.id
          : '');

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.categories;
    final selectedCategory = categories.any((c) => c.typeId == _categoryId)
        ? _categoryId
        : (categories.isNotEmpty ? categories.first.typeId : null);
    return AlertDialog(
      title: Text(widget.heroOnly ? '选择轮播数据源' : '组件区域'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.heroOnly) ...[
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: '组件标题（可留空）',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<SectionView>(
                initialValue: _view,
                decoration: const InputDecoration(
                  labelText: '展示方式',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final view in SectionView.values)
                    DropdownMenuItem(value: view, child: Text(view.label)),
                ],
                onChanged: (value) => setState(() => _view = value ?? _view),
              ),
              const SizedBox(height: 12),
            ],
            DropdownButtonFormField<SectionSource>(
              initialValue: _source,
              decoration: const InputDecoration(
                labelText: '数据来自',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final source in SectionSource.values)
                  DropdownMenuItem(
                    value: source,
                    child: Text(source.label),
                  ),
              ],
              onChanged: (value) => setState(() => _source = value ?? _source),
            ),
            if (_source == SectionSource.category) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedCategory,
                decoration: const InputDecoration(
                  labelText: '资源分类',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final category in categories)
                    DropdownMenuItem(
                      value: category.typeId,
                      child: Text(category.name),
                    ),
                ],
                onChanged: (value) => setState(() => _categoryId = value ?? ''),
              ),
            ],
            if (_source == SectionSource.tmdb) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: TmdbPreset.presets.any(
                  (preset) => preset.slug == _categoryId,
                )
                    ? _categoryId
                    : TmdbPreset.presets.first.slug,
                decoration: const InputDecoration(
                  labelText: 'TMDB 片单',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final preset in TmdbPreset.presets)
                    DropdownMenuItem(
                      value: preset.slug,
                      child: Text(preset.label),
                    ),
                ],
                onChanged: (value) => setState(
                  () => _categoryId = value ?? TmdbPreset.presets.first.slug,
                ),
              ),
            ],
            if (_source == SectionSource.widget) ...[
              const SizedBox(height: 12),
              if (_widgets.isEmpty)
                const Text(
                  '还没有导入组件仓库。可以在 设置 → 自定义页面 → 组件仓库 里导入。',
                  style: TextStyle(fontSize: 12, color: LcbColors.textSecondary),
                )
              else ...[
                DropdownButtonFormField<String>(
                  initialValue: _widgets.any((w) => w.id == _widgetId)
                      ? _widgetId
                      : _widgets.first.id,
                  decoration: const InputDecoration(
                    labelText: '组件',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final widget in _widgets)
                      DropdownMenuItem(
                        value: widget.id,
                        child: Text(widget.displayName),
                      ),
                  ],
                  onChanged: (value) {
                    final picked = _widgets.firstWhere(
                      (widget) => widget.id == value,
                      orElse: () => _widgets.first,
                    );
                    setState(() {
                      _widgetId = picked.id;
                      _moduleId = picked.modules.isNotEmpty
                          ? picked.modules.first.id
                          : '';
                    });
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _moduleId,
                  decoration: const InputDecoration(
                    labelText: '数据源',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final module in _widgets
                        .firstWhere(
                          (widget) => widget.id == _widgetId,
                          orElse: () => _widgets.first,
                        )
                        .modules)
                      DropdownMenuItem(
                        value: module.id,
                        child: Text(module.title),
                      ),
                  ],
                  onChanged: (value) => setState(() => _moduleId = value ?? ''),
                ),
              ],
            ],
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
            final category = categories.firstWhere(
              (candidate) => candidate.typeId == _categoryId,
              orElse: () => const SpiderClass(typeId: '', name: ''),
            );
            Navigator.of(context).pop(
              widget.section.copyWith(
                title: widget.heroOnly ? '轮播图' : _title.text.trim(),
                view: widget.heroOnly ? SectionView.hero : _view,
                source: _source,
                // TMDB 的 movie/tv 片单选择也放在 categoryId，区域列表靠它取真数据。
                categoryId: switch (_source) {
                  SectionSource.category => category.typeId,
                  SectionSource.tmdb => _categoryId,
                  SectionSource.widget => '',
                },
                categoryName: _source == SectionSource.category
                    ? category.name
                    : '',
                widgetId: _source == SectionSource.widget ? _widgetId : '',
                moduleId: _source == SectionSource.widget ? _moduleId : '',
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
