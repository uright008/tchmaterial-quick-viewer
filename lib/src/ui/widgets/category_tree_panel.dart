/// 分类树面板：把解析出的「学段 → 学科 → 版本 → 年级 → 册次」层级画出来。
///
/// 平台的分类深度并不统一（教学指南只到学科、部分教材多一层「年度」），所以这里
/// 用可展开的树而不是固定层级的级联选择器 —— 树能如实反映任意深度，级联选择器
/// 遇到不齐整的分支会出现空列。
library;

import 'package:flutter/material.dart';

import '../../data/catalog_index.dart';
import '../../models/category.dart';
import '../../state/category_expansion_controller.dart';

/// 一个可见行：节点 + 缩进深度。
typedef _Row = ({CategoryNode node, int depth});

class CategoryTreePanel extends StatefulWidget {
  const CategoryTreePanel({
    super.key,
    required this.index,
    required this.selected,
    required this.onSelect,
    this.expansion,
  });

  final CatalogIndex index;
  final CategoryNode? selected;
  final ValueChanged<CategoryNode> onSelect;

  /// 外部的展开状态记忆。
  ///
  /// 窄屏下分类面板是每次打开菜单时新建的，状态若留在面板内部，
  /// 关掉菜单就丢了。传 null 时面板自带一份**不持久化**的状态，
  /// 方便测试或单独预览。
  final CategoryExpansionController? expansion;

  @override
  State<CategoryTreePanel> createState() => _CategoryTreePanelState();
}

class _CategoryTreePanelState extends State<CategoryTreePanel> {
  /// 分类树列表的滚动控制器 —— 供 Scrollbar 与「滚回当前分类」使用。
  final ScrollController _scrollController = ScrollController();

  /// 只挂在当前选中行上，用于精确滚动定位。
  final GlobalKey _selectedRowKey = GlobalKey();

  late CategoryExpansionController _expansion;
  late bool _ownsExpansion;

  /// 避免同一帧里重复排队滚动。
  bool _revealScheduled = false;

  @override
  void initState() {
    super.initState();
    _expansion = widget.expansion ?? CategoryExpansionController();
    _ownsExpansion = widget.expansion == null;
    _expansion.addListener(_onExpansionChanged);
    // 面板可能在「数据 + 选中项都已就绪」时才创建（打开菜单），此时
    // didUpdateWidget 不会触发，必须自己沿选中路径展开并滚过去。
    _expandToSelected(notify: false);
    _scheduleRevealSelected();
  }

  @override
  void dispose() {
    _expansion.removeListener(_onExpansionChanged);
    if (_ownsExpansion) _expansion.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onExpansionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didUpdateWidget(CategoryTreePanel oldWidget) {
    super.didUpdateWidget(oldWidget);

    // 允许外部在运行期换一个记忆控制器（测试里会这样用）。
    if (widget.expansion != oldWidget.expansion) {
      _expansion.removeListener(_onExpansionChanged);
      if (_ownsExpansion) _expansion.dispose();
      _expansion = widget.expansion ?? CategoryExpansionController();
      _ownsExpansion = widget.expansion == null;
      _expansion.addListener(_onExpansionChanged);
    }

    // 外部（搜索、面包屑跳转、启动恢复）改变了选中项，或者目录数据从
    // 空索引异步到达时：展开到该节点的路径，并把它滚回可视区域。
    //
    // 比较用 uniqueKey：同一个 tag_id 在树里会出现多次（80 个「一年级」），
    // 用 id 比较会把「换了另一个同名的兄弟节点」误判成没变化。
    final selected = widget.selected;
    if (selected == null) return;
    final selectionChanged =
        selected.uniqueKey != oldWidget.selected?.uniqueKey;
    if (!selectionChanged && identical(widget.index, oldWidget.index)) return;

    // didUpdateWidget 之后马上就会 build，这里不再额外通知（否则可能在
    // 构建阶段触发 setState）。
    _expandToSelected(notify: false);
    _scheduleRevealSelected();
  }

  /// 把当前选中分类的整条路径展开。
  void _expandToSelected({bool notify = true}) {
    final selected = widget.selected;
    if (selected == null) return;
    _expansion.expandPath(
      selected.path.map((node) => node.uniqueKey),
      notify: notify,
    );
  }

  void _toggle(CategoryNode node) => _expansion.toggle(node.uniqueKey);

  /// 下一帧把选中行滚进可视区域。
  ///
  /// 打开菜单时面板从零开始构建，选中的分类可能在视口外几十行 —— 仅展开路径
  /// 是不够的，用户仍然看不到它。
  void _scheduleRevealSelected() {
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted) return;
      _revealSelected();
    });
  }

  void _revealSelected() {
    final selected = widget.selected;
    if (selected == null || !_scrollController.hasClients) return;

    // 选中行已经建出来了就直接精确对齐。
    if (_selectedRowKey.currentContext == null) {
      final rows = _visibleRows();
      final index = rows.indexWhere(
        (row) => row.node.uniqueKey == selected.uniqueKey,
      );
      if (index < 0) return; // 数据还没到，等 didUpdateWidget 再来。

      // 行高按主题估算：Material 3 + `visualDensity: compact` 下 dense
      // 单行约 40、带副标题约 56，外加每行上下各 1px 的内边距。
      const oneLineExtent = 42.0;
      const withSubtitleExtent = 58.0;
      var offset = 6.0; // ListView 顶部 padding
      offset += oneLineExtent; // 「全部教材」行
      for (var i = 0; i < index; i++) {
        final row = rows[i];
        offset += row.depth == 0 && row.node.children.isNotEmpty
            ? withSubtitleExtent
            : oneLineExtent;
      }
      final position = _scrollController.position;
      _scrollController.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
    }

    // 估算 / 主题差异可能留有几行偏差：等这一帧把选中行真正建出来后，
    // 再用 ensureVisible 精确对齐。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _selectedRowKey.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.32,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  List<_Row> _visibleRows() {
    final rows = <_Row>[];

    void walk(CategoryNode node, int depth) {
      rows.add((node: node, depth: depth));
      if (!_expansion.isExpanded(node.uniqueKey)) return;
      for (final child in node.children) {
        walk(child, depth + 1);
      }
    }

    for (final child in widget.index.root.children) {
      walk(child, 0);
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visibleRows();
    final total = widget.index.bookCount;
    final uncategorized = widget.index.uncategorizedCount;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
          child: Row(
            children: [
              Icon(
                Icons.account_tree_outlined,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text('教材分类', style: theme.textTheme.titleSmall),
              const Spacer(),
              Text(
                '$total 本',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          // 展开后节点可能上千，没有滚动条无法判断当前位置。
          child: Scrollbar(
            controller: _scrollController,
            thumbVisibility: true,
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: rows.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _AllBooksRow(
                    selected: widget.selected == null,
                    count: total,
                    onTap: () => widget.onSelect(widget.index.root),
                  );
                }
                if (index == rows.length + 1) {
                  if (uncategorized == 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      '其中 $uncategorized 本未归入平台分类',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                final row = rows[index - 1];
                final selected =
                    widget.selected?.uniqueKey == row.node.uniqueKey;
                return _CategoryRow(
                  key: selected ? _selectedRowKey : null,
                  node: row.node,
                  depth: row.depth,
                  selected: selected,
                  collapsed: !_expansion.isExpanded(row.node.uniqueKey),
                  onToggle: () => _toggle(row.node),
                  onSelect: () => widget.onSelect(row.node),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _AllBooksRow extends StatelessWidget {
  const _AllBooksRow({
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: ListTile(
        dense: true,
        selected: selected,
        selectedTileColor: theme.colorScheme.primaryContainer.withValues(
          alpha: 0.5,
        ),
        leading: const Icon(Icons.apps, size: 18),
        title: const Text('全部教材'),
        trailing: _CountBadge(count: count),
        onTap: onTap,
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    super.key,
    required this.node,
    required this.depth,
    required this.selected,
    required this.collapsed,
    required this.onToggle,
    required this.onSelect,
  });

  final CategoryNode node;
  final int depth;
  final bool selected;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback onSelect;

  /// 箭头可点范围。
  ///
  /// 原来是 22×22 的 `SizedBox`，鼠标/手指稍微偏一点就点空；M3 的 `ListTile`
  /// 本来就会给 leading 预留 40px 宽，放大到 40×40 不会让标题挪位。
  static const double _arrowHitSize = 40;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasChildren = node.children.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(
        left: 8 + depth * 12.0,
        right: 8,
        top: 1,
        bottom: 1,
      ),
      child: ListTile(
        dense: true,
        selected: selected,
        selectedTileColor: theme.colorScheme.primaryContainer.withValues(
          alpha: 0.5,
        ),
        contentPadding: const EdgeInsets.only(left: 4, right: 8),
        leading: SizedBox(
          width: _arrowHitSize,
          height: _arrowHitSize,
          child: hasChildren
              ? IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: _arrowHitSize,
                    height: _arrowHitSize,
                  ),
                  iconSize: 20,
                  visualDensity: VisualDensity.compact,
                  tooltip: collapsed ? '展开' : '收起',
                  icon: Icon(
                    collapsed ? Icons.chevron_right : Icons.keyboard_arrow_down,
                  ),
                  onPressed: onToggle,
                )
              : Center(
                  child: Icon(
                    Icons.circle,
                    size: 6,
                    color: theme.colorScheme.outlineVariant,
                  ),
                ),
        ),
        title: Text(
          node.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: node.isSynthetic ? FontWeight.w400 : null,
            color: node.isSynthetic ? theme.colorScheme.onSurfaceVariant : null,
          ),
        ),
        subtitle: depth == 0 && hasChildren
            ? Text(
                _dimensionHint(node),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            : null,
        trailing: _CountBadge(count: node.totalBookCount),
        onTap: onSelect,
      ),
    );
  }

  /// 生成「学段 › 学科 › 版本 › 年级」这样的层级提示。
  ///
  /// 沿第一个有子节点的分支往下走，最多 4 层就停。**不能递归整棵子树** ——
  /// 原来那种写法会在每次构建行时遍历该节点下的全部后代，「电子教材」下面是
  /// 1558 个节点，展开列表时每帧都要白跑一遍。
  String _dimensionHint(CategoryNode node) {
    final dims = <String>[];
    var cursor = node;

    while (dims.length < 4) {
      final next = cursor.children.isEmpty ? null : cursor.children.first;
      if (next == null) break;
      final label = next.dimension.label;
      if (label != '其他' && !dims.contains(label)) dims.add(label);
      cursor = next;
    }
    return dims.join(' › ');
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$count',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
