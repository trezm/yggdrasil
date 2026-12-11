/// The presentation forest (design §1.3).
library;

import '../model/change_graph.dart';
import 'call_graph.dart';

/// Builds the forest of [graph] (§1.3): call trees over its non-test
/// callable blocks, then trees rooted at its test callables, plus the flat
/// declaration and other-change lists, all in block order.
///
/// Every callable block is expanded ([TreeNodeKind.block]) exactly once in
/// the whole forest; code blocks reached from tests are `repeat` leaves.
ChangeForest buildForest(ChangeGraph graph) {
  final ids = graph.blocks.keys.toList();
  final callables = [
    for (final id in ids)
      if (graph.blocks[id]!.kind == BlockKind.callable) id,
  ];
  final index = {for (var i = 0; i < callables.length; i++) callables[i]: i};
  final isTest = [for (final id in callables) graph.blocks[id]!.isTest];

  // Children per callable: edges to other callables, in call-site order.
  final children = [
    for (final id in callables)
      [
        for (final e in graph.outgoing(id))
          if (e.to != id && index.containsKey(e.to)) e,
      ]..sort((a, b) => compareSites(a.sites.first, b.sites.first)),
  ];
  // Code trees follow only edges between code blocks.
  final codeChildren = [
    for (var v = 0; v < callables.length; v++)
      isTest[v]
          ? const <CallEdge>[]
          : [
              for (final e in children[v])
                if (!isTest[index[e.to]!]) e,
            ],
  ];

  final expanded = List<bool>.filled(callables.length, false);
  final callTrees = [
    for (final r in _roots(graph, callables, index, isTest, code: true))
      _expand(r, callables, codeChildren, index, expanded),
  ];
  final tests = [
    for (final r in _roots(graph, callables, index, isTest, code: false))
      _expand(r, callables, children, index, expanded),
  ];

  return ChangeForest(
    callTrees: callTrees,
    tests: tests,
    declarations: [
      for (final id in ids)
        if (graph.blocks[id]!.kind == BlockKind.container)
          TreeNode(blockId: id),
    ],
    others: [
      for (final id in ids)
        if (graph.blocks[id]!.kind case BlockKind.fileScope || BlockKind.file)
          TreeNode(blockId: id),
    ],
  );
}

/// The roots of the code ([code]) or test callables, over the edges between
/// members of that group: the entries of root SCCs, largest tree first, then
/// by path and line.
List<int> _roots(
  ChangeGraph graph,
  List<String> callables,
  Map<String, int> index,
  List<bool> isTest, {
  required bool code,
}) {
  final members = [
    for (var v = 0; v < callables.length; v++)
      if (isTest[v] != code) v,
  ];
  final local = {for (var i = 0; i < members.length; i++) members[i]: i};
  final succ = [
    for (final v in members)
      [
        for (final e in graph.outgoing(callables[v]))
          if (local[index[e.to]] case final w? when e.to != callables[v]) w,
      ],
  ];

  final component = stronglyConnectedComponents(succ);
  final hasIncoming = List<bool>.filled(members.length, false);
  for (var v = 0; v < succ.length; v++) {
    for (final w in succ[v]) {
      if (component[w] != component[v]) hasIncoming[component[w]] = true;
    }
  }
  // Entry of each root component: its first member in block order.
  final entryOf = <int, int>{};
  for (var v = 0; v < members.length; v++) {
    if (!hasIncoming[component[v]]) entryOf.putIfAbsent(component[v], () => v);
  }
  final roots = entryOf.values.toList();
  final reach = {for (final r in roots) r: _reachableCount(r, succ)};
  int lineOf(ChangeBlock b) => (b.headSpan ?? b.baseSpan)?.start ?? 0;
  roots.sort((x, y) {
    final c = reach[y]!.compareTo(reach[x]!);
    if (c != 0) return c;
    final bx = graph.blocks[callables[members[x]]]!;
    final by = graph.blocks[callables[members[y]]]!;
    final p = bx.path.compareTo(by.path);
    if (p != 0) return p;
    final l = lineOf(bx).compareTo(lineOf(by));
    return l != 0 ? l : x.compareTo(y);
  });
  return [for (final r in roots) members[r]];
}

/// Iterative depth-first expansion from [root]. Already expanded blocks
/// become `repeat` leaves, ancestors `cycle` leaves.
TreeNode _expand(
  int root,
  List<String> callables,
  List<List<CallEdge>> children,
  Map<String, int> index,
  List<bool> expanded,
) {
  final onPath = <int>{root};
  expanded[root] = true;
  final stack = [_Frame(root, null)];
  while (true) {
    final top = stack.last;
    final edges = children[top.node];
    if (top.next < edges.length) {
      final edge = edges[top.next++];
      final child = index[edge.to]!;
      if (onPath.contains(child)) {
        top.built.add(
          TreeNode(blockId: edge.to, kind: TreeNodeKind.cycle, via: edge),
        );
      } else if (expanded[child]) {
        top.built.add(
          TreeNode(blockId: edge.to, kind: TreeNodeKind.repeat, via: edge),
        );
      } else {
        expanded[child] = true;
        onPath.add(child);
        stack.add(_Frame(child, edge));
      }
      continue;
    }
    stack.removeLast();
    onPath.remove(top.node);
    final node = TreeNode(
      blockId: callables[top.node],
      children: top.built,
      via: top.via,
    );
    if (stack.isEmpty) return node;
    stack.last.built.add(node);
  }
}

final class _Frame {
  _Frame(this.node, this.via);

  final int node;
  final CallEdge? via;
  final List<TreeNode> built = [];
  int next = 0;
}

int _reachableCount(int root, List<List<int>> succ) {
  final seen = <int>{root};
  final queue = [root];
  for (var i = 0; i < queue.length; i++) {
    for (final w in succ[queue[i]]) {
      if (seen.add(w)) queue.add(w);
    }
  }
  return seen.length;
}

/// Tarjan's strongly connected components of the graph with successor lists
/// [succ], computed iteratively. Returns the component number of each
/// vertex; numbers are dense from 0.
List<int> stronglyConnectedComponents(List<List<int>> succ) {
  final n = succ.length;
  final indexOf = List<int>.filled(n, -1);
  final low = List<int>.filled(n, 0);
  final onStack = List<bool>.filled(n, false);
  final component = List<int>.filled(n, -1);
  final stack = <int>[];
  var counter = 0, components = 0;
  for (var start = 0; start < n; start++) {
    if (indexOf[start] >= 0) continue;
    // Call stack of (vertex, next successor position).
    final work = <(int, int)>[(start, 0)];
    indexOf[start] = low[start] = counter++;
    stack.add(start);
    onStack[start] = true;
    while (work.isNotEmpty) {
      final (v, pos) = work.last;
      if (pos < succ[v].length) {
        work[work.length - 1] = (v, pos + 1);
        final w = succ[v][pos];
        if (indexOf[w] < 0) {
          indexOf[w] = low[w] = counter++;
          stack.add(w);
          onStack[w] = true;
          work.add((w, 0));
        } else if (onStack[w] && indexOf[w] < low[v]) {
          low[v] = indexOf[w];
        }
        continue;
      }
      work.removeLast();
      if (work.isNotEmpty) {
        final parent = work.last.$1;
        if (low[v] < low[parent]) low[parent] = low[v];
      }
      if (low[v] == indexOf[v]) {
        int w;
        do {
          w = stack.removeLast();
          onStack[w] = false;
          component[w] = components;
        } while (w != v);
        components++;
      }
    }
  }
  return component;
}
