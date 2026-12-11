import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:ygg_core/model.dart';

/// The sections of the tree pane, in display order.
enum ForestSection {
  callTrees('Call trees'),
  tests('Tests & examples'),
  declarations('Types & declarations'),
  others('Other changes');

  const ForestSection(this.title);

  /// Display title.
  final String title;
}

/// One visible line of the tree pane: a section header or a tree node.
@immutable
final class ForestRow {
  ForestRow.header(this.section, {required this.count})
    : node = null,
      key = 'header:${section.name}',
      parentKey = null,
      depth = 0,
      hasChildren = false,
      expanded = false,
      isMatch = true;

  const ForestRow.node(
    this.section, {
    required TreeNode this.node,
    required this.key,
    required this.parentKey,
    required this.depth,
    required this.hasChildren,
    required this.expanded,
    this.isMatch = true,
  }) : count = 0;

  final ForestSection section;

  /// Null for section headers.
  final TreeNode? node;

  /// Unique, stable for a given forest: the node's index path, e.g. `c0.2.1`.
  final String key;

  /// Key of the parent node row; null for roots and headers.
  final String? parentKey;

  /// Nesting level; 0 for roots.
  final int depth;

  /// Whether the node has children (only [TreeNodeKind.block] nodes can).
  final bool hasChildren;

  /// Whether the children are currently shown.
  final bool expanded;

  /// For headers: the number of distinct blocks shown in the section.
  final int count;

  /// False for rows shown only because a descendant matches the filter.
  final bool isMatch;

  bool get isHeader => node == null;
  String? get blockId => node?.blockId;
}

/// State of a [ForestView] that outlives rebuilds: expansion, filter, the
/// flattened visible rows, the keyboard cursor and the scroll position.
///
/// Created and disposed by the caller.
class ForestController extends ChangeNotifier {
  /// Creates a controller for [forest]. Everything is expanded unless the
  /// forest has more than [largeForestThreshold] nodes, in which case only the
  /// roots are.
  ForestController({
    required ChangeForest forest,
    required ChangeGraph graph,
    this.largeForestThreshold = 400,
  }) : _forest = forest,
       _graph = graph {
    _index();
    _expandDefault();
  }

  /// Height of every row, headers included. Fixed so that scroll offsets can
  /// be computed from row indices.
  static const double rowExtent = 26;

  /// Node count above which only roots start expanded.
  final int largeForestThreshold;

  /// Scroll position of the tree list. Owned by this controller.
  final ScrollController scrollController = ScrollController();

  ChangeForest _forest;
  ChangeGraph _graph;
  final Set<String> _expanded = {};
  String _filter = '';
  String? _cursorKey;
  List<ForestRow>? _rows;
  List<String>? _visibleBlocks;

  /// Key of the primary ([TreeNodeKind.block]) row of each block.
  final Map<String, String> _primaryKey = {};

  /// Block ids of the ancestors of each node key, outermost first.
  final Map<String, List<String>> _ancestors = {};
  int _nodeCount = 0;

  ChangeForest get forest => _forest;
  ChangeGraph get graph => _graph;

  /// Replaces the data. Expansion of blocks that still exist is kept.
  void setData(ChangeForest forest, ChangeGraph graph) {
    if (identical(forest, _forest) && identical(graph, _graph)) return;
    _forest = forest;
    _graph = graph;
    _index();
    _expanded.removeWhere((id) => !_graph.blocks.containsKey(id));
    _changed();
  }

  /// The current filter text.
  String get filter => _filter;
  set filter(String value) {
    if (value == _filter) return;
    _filter = value;
    _changed();
  }

  bool get isFiltering => _filter.trim().isNotEmpty;

  /// The key of the row the keyboard cursor is on, if any.
  String? get cursorKey => _cursorKey;
  set cursorKey(String? key) {
    if (key == _cursorKey) return;
    _cursorKey = key;
    notifyListeners();
  }

  /// The visible rows: section headers followed by their visible nodes.
  List<ForestRow> get rows => _rows ??= _flatten();

  /// Whether the node of [blockId] shows its children (ignoring the filter).
  bool isExpanded(String blockId) => _expanded.contains(blockId);

  /// Expands or collapses the node of [blockId].
  void setExpanded(String blockId, bool expanded) {
    final changed = expanded
        ? _expanded.add(blockId)
        : _expanded.remove(blockId);
    if (changed) _changed();
  }

  /// Expands every node.
  void expandAll() {
    _expanded.addAll(_primaryKey.keys);
    _changed();
  }

  /// Collapses every node.
  void collapseAll() {
    _expanded.clear();
    _changed();
  }

  /// The block after [blockId] among the distinct blocks in visible order;
  /// the first one when [blockId] is null or not visible; null at the end.
  String? next(String? blockId) {
    final blocks = _visibleBlockIds();
    if (blocks.isEmpty) return null;
    final at = blockId == null ? -1 : blocks.indexOf(blockId);
    if (at < 0) return blocks.first;
    return at + 1 < blocks.length ? blocks[at + 1] : null;
  }

  /// The block before [blockId] among the distinct blocks in visible order;
  /// the last one when [blockId] is null or not visible; null at the start.
  String? previous(String? blockId) {
    final blocks = _visibleBlockIds();
    if (blocks.isEmpty) return null;
    final at = blockId == null ? -1 : blocks.indexOf(blockId);
    if (at < 0) return blocks.last;
    return at > 0 ? blocks[at - 1] : null;
  }

  /// The index in [rows] of the row to highlight for [blockId]: the cursor
  /// row when it shows that block, else its first visible row; -1 if hidden.
  int indexOfBlock(String blockId) {
    final rows = this.rows;
    if (_cursorKey != null) {
      final at = rows.indexWhere((r) => r.key == _cursorKey);
      if (at >= 0 && rows[at].blockId == blockId) return at;
    }
    final primary = rows.indexWhere((r) => r.key == _primaryKey[blockId]);
    return primary >= 0
        ? primary
        : rows.indexWhere((r) => r.blockId == blockId);
  }

  /// Makes the primary row of [blockId] visible: expands its ancestors, clears
  /// a filter that hides it, moves the cursor to it and scrolls it into view.
  void reveal(String blockId) {
    final key = _primaryKey[blockId];
    if (key == null) return;
    _expanded.addAll(_ancestors[key]!);
    _rows = null;
    if (!rows.any((r) => r.key == key)) _filter = '';
    _cursorKey = key;
    _changed();
    SchedulerBinding.instance.addPostFrameCallback((_) => _scrollTo(key));
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// Scrolls the row with [key] into view, if it is visible and attached.
  void scrollToKey(String key) => _scrollTo(key);

  void _scrollTo(String key) {
    if (!scrollController.hasClients) return;
    final index = rows.indexWhere((r) => r.key == key);
    if (index < 0) return;
    final position = scrollController.position;
    final top = index * rowExtent;
    final bottom = top + rowExtent;
    final viewport = position.viewportDimension;
    double? target;
    if (top < position.pixels) {
      target = top;
    } else if (bottom > position.pixels + viewport) {
      target = bottom - viewport;
    }
    if (target != null) {
      scrollController.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    }
  }

  void _changed() {
    _rows = null;
    _visibleBlocks = null;
    notifyListeners();
  }

  List<String> _visibleBlockIds() => _visibleBlocks ??= [
    ...{for (final r in rows) ?r.blockId},
  ];

  void _index() {
    _primaryKey.clear();
    _ancestors.clear();
    _nodeCount = 0;
    void visit(TreeNode node, String key, List<String> ancestors) {
      _nodeCount++;
      _ancestors[key] = ancestors;
      if (node.kind == TreeNodeKind.block) {
        _primaryKey.putIfAbsent(node.blockId, () => key);
      }
      for (var i = 0; i < node.children.length; i++) {
        visit(node.children[i], '$key.$i', [...ancestors, node.blockId]);
      }
    }

    for (final (section, roots) in _sections()) {
      for (var i = 0; i < roots.length; i++) {
        visit(roots[i], '${section.name}$i', const []);
      }
    }
  }

  void _expandDefault() {
    final large = _nodeCount > largeForestThreshold;
    for (final (_, roots) in _sections()) {
      for (final root in roots) {
        if (large) {
          if (root.children.isNotEmpty) _expanded.add(root.blockId);
        } else {
          _expandSubtree(root);
        }
      }
    }
  }

  void _expandSubtree(TreeNode node) {
    if (node.children.isEmpty) return;
    _expanded.add(node.blockId);
    for (final c in node.children) {
      _expandSubtree(c);
    }
  }

  Iterable<(ForestSection, List<TreeNode>)> _sections() => [
    (ForestSection.callTrees, _forest.callTrees),
    (ForestSection.tests, _forest.tests),
    (ForestSection.declarations, _forest.declarations),
    (ForestSection.others, _forest.others),
  ];

  bool _matches(String blockId, String query) {
    final b = _graph.blocks[blockId];
    if (b == null) return blockId.toLowerCase().contains(query);
    return b.name.toLowerCase().contains(query) ||
        b.qualifiedName.toLowerCase().contains(query) ||
        b.path.toLowerCase().contains(query);
  }

  List<ForestRow> _flatten() {
    final query = _filter.trim().toLowerCase();
    final out = <ForestRow>[];
    for (final (section, roots) in _sections()) {
      final nodes = <ForestRow>[];
      for (var i = 0; i < roots.length; i++) {
        _emit(section, roots[i], '${section.name}$i', null, 0, query, nodes);
      }
      if (nodes.isEmpty) continue;
      // Unfiltered, the header counts the section's blocks whether or not
      // their rows are expanded; while filtering, the blocks that are shown.
      final count = query.isEmpty
          ? _blockCount(roots)
          : {for (final n in nodes) n.blockId}.length;
      out
        ..add(ForestRow.header(section, count: count))
        ..addAll(nodes);
    }
    return out;
  }

  /// The number of blocks expanded under [roots]. Repeat and cycle leaves
  /// point at a block that is counted where it is expanded.
  static int _blockCount(List<TreeNode> roots) {
    var count = 0;
    void visit(TreeNode node) {
      if (node.kind == TreeNodeKind.block) count++;
      node.children.forEach(visit);
    }

    roots.forEach(visit);
    return count;
  }

  /// Appends the visible rows of [node]'s subtree; returns whether any row
  /// was added. While filtering, a node is shown when it or a descendant
  /// matches, and nodes with matching descendants are shown expanded.
  bool _emit(
    ForestSection section,
    TreeNode node,
    String key,
    String? parentKey,
    int depth,
    String query,
    List<ForestRow> out,
  ) {
    final hasChildren = node.children.isNotEmpty;
    if (query.isEmpty) {
      final expanded = hasChildren && _expanded.contains(node.blockId);
      out.add(
        ForestRow.node(
          section,
          node: node,
          key: key,
          parentKey: parentKey,
          depth: depth,
          hasChildren: hasChildren,
          expanded: expanded,
        ),
      );
      if (expanded) {
        for (var i = 0; i < node.children.length; i++) {
          _emit(
            section,
            node.children[i],
            '$key.$i',
            key,
            depth + 1,
            query,
            out,
          );
        }
      }
      return true;
    }
    final at = out.length;
    final children = <ForestRow>[];
    var childMatched = false;
    for (var i = 0; i < node.children.length; i++) {
      childMatched |= _emit(
        section,
        node.children[i],
        '$key.$i',
        key,
        depth + 1,
        query,
        children,
      );
    }
    final matches = _matches(node.blockId, query);
    if (!childMatched && !matches) return false;
    out.insert(
      at,
      ForestRow.node(
        section,
        node: node,
        key: key,
        parentKey: parentKey,
        depth: depth,
        hasChildren: hasChildren,
        expanded: childMatched,
        isMatch: matches,
      ),
    );
    out.addAll(children);
    return true;
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }
}
