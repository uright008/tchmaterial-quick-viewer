/// 分类记忆与箭头热区的回归用例。
///
/// 两个真实痛点：
///
/// * 窄屏下分类面板是 `showModalBottomSheet` 里临时创建的，状态留在面板内部
///   就会「关一次菜单，展开的分支全没了」；
/// * 展开箭头原来只有 22×22，手指稍偏就点空。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tchmaterial_quick_viewer/src/data/catalog_index.dart';
import 'package:tchmaterial_quick_viewer/src/data/local_store.dart';
import 'package:tchmaterial_quick_viewer/src/models/category.dart';
import 'package:tchmaterial_quick_viewer/src/state/category_expansion_controller.dart';
import 'package:tchmaterial_quick_viewer/src/ui/widgets/category_tree_panel.dart';

List<dynamic> wrap(List<dynamic> children) => [
  {'children': children},
];

Map<String, dynamic> node(
  String id,
  String name,
  String dimension, {
  List<dynamic>? kids,
}) => {
  'tag_id': id,
  'tag_name': name,
  'tag_dimension_id': dimension,
  'hierarchies': kids == null ? <dynamic>[] : wrap(kids),
};

/// 一条「电子教材 › 小学 › 语文 › 统编版 › 一年级 › 上册」的链。
List<dynamic> oneChain() => wrap([
  node(
    'elec',
    '电子教材',
    '5036342742',
    kids: [
      node(
        'primary',
        '小学',
        'zxxxd',
        kids: [
          node(
            'yuwen',
            '语文',
            'zxxxk',
            kids: [
              node(
                'tyb',
                '统编版',
                'zxxbb',
                kids: [
                  node('g1', '一年级', 'zxxnj', kids: [node('up', '上册', 'zxxcc')]),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  ),
]);

CatalogIndex buildIndex() =>
    buildCatalogIndex(root: parseTagHierarchy(oneChain()), books: const []);

/// 40 个兄弟分支 + 1 条目标分支：用来验证选中项在视口外时会被滚回来。
List<dynamic> manySiblings() => wrap([
  for (var i = 0; i < 40; i++)
    node(
      'stage-$i',
      '学段$i',
      'zxxxd',
      kids: [node('subject-$i', '学科$i', 'zxxxk')],
    ),
  node(
    'target',
    '目标学段',
    'zxxxd',
    kids: [
      node(
        'target-subject',
        '目标学科',
        'zxxxk',
        kids: [
          node(
            'target-edition',
            '目标版本',
            'zxxbb',
            kids: [
              node(
                'target-grade',
                '目标年级',
                'zxxnj',
                kids: [node('target-leaf', '目标册次', 'zxxcc')],
              ),
            ],
          ),
        ],
      ),
    ],
  ),
]);

Widget host(
  CatalogIndex index, {
  CategoryNode? selected,
  CategoryExpansionController? expansion,
  double height = 900,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 400,
      height: height,
      child: CategoryTreePanel(
        index: index,
        selected: selected,
        expansion: expansion,
        onSelect: (_) {},
      ),
    ),
  ),
);

void main() {
  group('CategoryExpansionController 持久化', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('展开状态与当前分类跨实例恢复', () async {
      final first = CategoryExpansionController(
        store: await SettingsStore.open(),
      );
      first.toggle('a');
      first.toggle('a/b');
      first.rememberSelected('a/b/c');
      await pumpEventQueue();

      final second = CategoryExpansionController(
        store: await SettingsStore.open(),
      );
      expect(second.expanded, containsAll(<String>['a', 'a/b']));
      expect(second.lastSelectedKey, 'a/b/c');

      // 收起同样要落盘，否则重启后又会「复活」。
      second.toggle('a/b');
      await pumpEventQueue();
      final third = CategoryExpansionController(
        store: await SettingsStore.open(),
      );
      expect(third.isExpanded('a/b'), isFalse);
      expect(third.isExpanded('a'), isTrue);
    });

    test('无限堆叠的展开记录会被截断', () async {
      final store = await SettingsStore.open();
      final controller = CategoryExpansionController(store: store);
      for (var i = 0; i < 1100; i++) {
        controller.toggle('node-$i');
      }
      await pumpEventQueue();

      final reopened = CategoryExpansionController(
        store: await SettingsStore.open(),
      );
      expect(reopened.expandedCount, lessThanOrEqualTo(1000));
      // 最新的记录优先保留。
      expect(reopened.isExpanded('node-1099'), isTrue);
      expect(reopened.isExpanded('node-0'), isFalse);
    });
  });

  group('分类面板记忆', () {
    testWidgets('首次创建就沿当前选中分类展开整条路径', (tester) async {
      final index = buildIndex();
      final leaf = index.root.descendants.firstWhere((n) => n.name == '上册');

      await tester.pumpWidget(host(index, selected: leaf));
      await tester.pumpAndSettle();

      expect(find.text('小学'), findsOneWidget);
      expect(find.text('语文'), findsOneWidget);
      expect(find.text('统编版'), findsOneWidget);
      expect(find.text('一年级'), findsOneWidget);
      expect(find.text('上册'), findsOneWidget);
    });

    testWidgets('选中项在视口外时会自动滚回可视区域', (tester) async {
      final index = buildCatalogIndex(
        root: parseTagHierarchy(manySiblings()),
        books: const [],
      );
      final leaf = index.root.descendants.firstWhere((n) => n.name == '目标册次');

      await tester.pumpWidget(host(index, selected: leaf, height: 300));
      await tester.pumpAndSettle();

      expect(
        find.text('目标册次'),
        findsOneWidget,
        reason: '打开菜单时应滚到当前分类，而不是停在列表顶部',
      );
    });

    testWidgets('关闭再打开菜单仍保留展开状态', (tester) async {
      final index = buildIndex();
      final memory = CategoryExpansionController();

      await tester.pumpWidget(host(index, expansion: memory));
      await tester.tap(find.byTooltip('展开').first);
      await tester.pumpAndSettle();
      expect(find.text('小学'), findsOneWidget);

      // 模拟底部弹层关闭：整个面板被销毁。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await tester.pumpWidget(host(index, expansion: memory));
      await tester.pumpAndSettle();
      expect(find.text('小学'), findsOneWidget, reason: '重新打开菜单时应当回到上次的展开状态');
    });

    testWidgets('展开箭头的点击热区至少 40×40', (tester) async {
      await tester.pumpWidget(host(buildIndex()));
      final arrow = find.byTooltip('展开').first;
      final size = tester.getSize(arrow);
      expect(size.width, greaterThanOrEqualTo(40));
      expect(size.height, greaterThanOrEqualTo(40));

      // 点在图标边缘（而不是正中）也应命中。
      await tester.tapAt(tester.getTopLeft(arrow) + const Offset(3, 3));
      await tester.pumpAndSettle();
      expect(find.text('小学'), findsOneWidget);
    });
  });
}
