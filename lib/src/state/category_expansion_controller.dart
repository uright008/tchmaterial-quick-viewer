/// 分类树的展开状态与「当前分类」记忆。
///
/// 展开状态原来住在 [CategoryTreePanel] 的 State 里，而面板在窄屏是以
/// `showModalBottomSheet` 的形式临时创建的：**每次打开菜单都是一棵全新、
/// 全部收起的树**，用户得重新点开一路分支才能看到刚才浏览的分类。把状态提到
/// 面板之外并落盘后：
///
/// * 关闭 / 重开分类菜单，展开的分支原样保留；
/// * 重启应用后仍记得上次展开到哪里；
/// * 面板打开时能沿当前选中分类的路径自动展开并滚回它（见面板实现）。
///
/// 键统一使用 [CategoryNode.uniqueKey] 而不是 `id`，原因见该属性的注释。
/// 「已展开」集合为空表示只显示第一级 —— 这个语义在数据异步到达时也必须安全，
/// 否则面板刚创建就会把整棵 1558 行的树铺开。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/local_store.dart';

class CategoryExpansionController extends ChangeNotifier {
  /// [store] 为 null 时只在内存里记，适合测试或独立预览面板。
  CategoryExpansionController({SettingsStore? store})
    // 具名参数不能以下划线开头，所以无法写成 `this._store`。
    // ignore: prefer_initializing_formals
    : _store = store {
    _expanded = _store?.readExpandedCategoryKeys() ?? <String>{};
    _lastSelectedKey = _store?.readSelectedCategoryKey();
  }

  final SettingsStore? _store;

  late Set<String> _expanded;
  String? _lastSelectedKey;

  bool _disposed = false;

  /// 释放后不再发通知：写偏好是异步的，窗口关闭时可能还在飞。
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// 当前展开的节点（只读视图）。
  Set<String> get expanded => Set.unmodifiable(_expanded);

  int get expandedCount => _expanded.length;

  /// 上次选中的分类节点；`null` 表示「全部教材」。
  String? get lastSelectedKey => _lastSelectedKey;

  bool isExpanded(String uniqueKey) => _expanded.contains(uniqueKey);

  /// 展开 / 收起一个节点，并立即持久化。
  void toggle(String uniqueKey) {
    if (!_expanded.remove(uniqueKey)) _expanded.add(uniqueKey);
    _persistExpanded();
    _safeNotify();
  }

  /// 把一串节点（通常是某个节点的 `path`）全部展开。
  ///
  /// 返回是否真的改变了状态，调用方可以据此避免多余的滚动。
  /// `notify: false` 用于 `didUpdateWidget` 这类「马上就要重建」的场景，
  /// 避免在构建阶段同步触发 setState。
  bool expandPath(Iterable<String> uniqueKeys, {bool notify = true}) {
    var changed = false;
    for (final key in uniqueKeys) {
      if (key.isEmpty) continue;
      if (_expanded.add(key)) changed = true;
    }
    if (!changed) return false;
    _persistExpanded();
    if (notify) _safeNotify();
    return true;
  }

  /// 记住当前选中的分类（持久化，不额外通知 —— 选中变化本身由
  /// `CatalogController` 发出通知）。
  void rememberSelected(String? uniqueKey) {
    if (_lastSelectedKey == uniqueKey) return;
    _lastSelectedKey = uniqueKey;
    unawaited(_store?.writeSelectedCategoryKey(uniqueKey));
  }

  void _persistExpanded() {
    unawaited(_store?.writeExpandedCategoryKeys(_expanded));
  }
}
