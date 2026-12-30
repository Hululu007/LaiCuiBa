import 'package:flutter/foundation.dart';

/// 资源页的共享状态：当前分组标签、文件夹下钻、搜索词、多选。
///
/// 顶栏的放大镜 / 对勾圆圈活在 shell 的 header 里，卡片列表活在内容列，
/// 两边共用这一个对象——所以由 shell 持有、各自读一份，不层层传参。
///
/// 这里只放「影响的只是看到的列表」的临时状态：退出多选、清空搜索、回到
/// 顶层文件夹都能立刻回到原样，不动任何源数据。资源排列、分组顺序与
/// 「显示“全部”分组」是长期偏好，存在 [AppSettings] 里。
class LcbResources extends ChangeNotifier {
  /// 当前选中的分组标签 id。null = 还没手动选过，界面落在第一个标签
  /// （开启「全部」时是“全部”，否则是第一个分组）。
  String? _activeGroup;
  String? get activeGroup => _activeGroup;

  void selectGroup(String id) {
    if (_activeGroup == id) return;
    _activeGroup = id;
    notifyListeners();
  }

  /// 文件夹视图里当前打开的文件夹（分组名或 Node.js 伪分组名）。null 表示
  /// 停留在文件夹网格。
  String? _folderOpen;
  String? get folderOpen => _folderOpen;

  void openFolder(String name) {
    if (_folderOpen == name) return;
    _folderOpen = name;
    notifyListeners();
  }

  void closeFolder() {
    if (_folderOpen == null) return;
    _folderOpen = null;
    notifyListeners();
  }

  /// 搜索条的展开态与输入内容。
  bool _filtering = false;
  bool get filtering => _filtering;

  String _query = '';
  String get query => _query;
  bool get hasQuery => _query.trim().isNotEmpty;

  void toggleFilter() {
    _filtering = !_filtering;
    // 收起时把词清掉：否则再打开会看见上一次的过滤结果，却以为列表短了。
    if (!_filtering) _query = '';
    notifyListeners();
  }

  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    notifyListeners();
  }

  /// 多选删除态。
  bool _selecting = false;
  bool get selecting => _selecting;

  final Set<String> _selected = <String>{};
  Set<String> get selected => Set.unmodifiable(_selected);
  int get selectedCount => _selected.length;

  void toggleSelecting() {
    _selecting = !_selecting;
    if (!_selecting) _selected.clear();
    notifyListeners();
  }

  void toggleSelected(String id) {
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    _selected
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  void clearSelected() {
    if (_selected.isEmpty) return;
    _selected.clear();
    notifyListeners();
  }

  /// Drops the transient view state when the page is left.
  ///
  /// 搜索词、多选和文件夹下钻只对离开前那一屏有意义：回来时还看见被过滤
  /// 的短列表、或者一屏勾选框，都会让人以为资源少了。选中的分组标签保留，
  /// 分组被删时页面会自己落回第一个标签。
  void resetView() {
    var changed = false;
    if (_filtering || _query.isNotEmpty) {
      _filtering = false;
      _query = '';
      changed = true;
    }
    if (_selecting || _selected.isNotEmpty) {
      _selecting = false;
      _selected.clear();
      changed = true;
    }
    if (_folderOpen != null) {
      _folderOpen = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}
