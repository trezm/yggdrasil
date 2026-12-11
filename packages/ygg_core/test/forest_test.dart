import 'dart:math';

import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

ChangeBlock block(
  String id, {
  BlockKind kind = BlockKind.callable,
  int line = 1,
  String path = 'f',
  bool isTest = false,
}) => ChangeBlock(
  id: id,
  kind: kind,
  changeType: ChangeType.modified,
  path: path,
  name: id,
  qualifiedName: id,
  headSpan: LineSpan(line, line),
  additions: 1,
  isTest: isTest,
);

CallEdge edge(String from, String to, [int line = 1]) => CallEdge(
  from: from,
  to: to,
  sites: [CallSite(side: DiffSide.head, line: line, column: 0, endColumn: 1)],
);

ChangeForest forestOf(List<String> ids, List<CallEdge> edges) =>
    forestOfTests(ids, const {}, edges);

ChangeForest forestOfTests(
  List<String> ids,
  Set<String> tests,
  List<CallEdge> edges,
) => buildForest(
  ChangeGraph(
    blocks: {
      for (var i = 0; i < ids.length; i++)
        ids[i]: block(ids[i], line: i + 1, isTest: tests.contains(ids[i])),
    },
    edges: edges,
  ),
);

/// `a(b(c) d~ e@)`: `~` repeat, `@` cycle.
String show(List<TreeNode> nodes) => nodes
    .map(
      (n) =>
          n.blockId +
          switch (n.kind) {
            TreeNodeKind.repeat => '~',
            TreeNodeKind.cycle => '@',
            TreeNodeKind.block =>
              n.children.isEmpty ? '' : '(${show(n.children)})',
          },
    )
    .join(' ');

void main() {
  test('chain', () {
    final f = forestOf(['a', 'b', 'c'], [edge('a', 'b'), edge('b', 'c')]);
    expect(show(f.callTrees), 'a(b(c))');
    expect(f.callTrees.single.via, isNull);
    expect(f.callTrees.single.children.single.via!.to, 'b');
  });

  test('diamond: the shared leaf repeats', () {
    final f = forestOf(
      ['a', 'b', 'c', 'd'],
      [edge('a', 'b', 1), edge('a', 'c', 2), edge('b', 'd'), edge('c', 'd')],
    );
    expect(show(f.callTrees), 'a(b(d) c(d~))');
  });

  test('self recursion makes no edge and no cycle node', () {
    final f = forestOf(['a'], [edge('a', 'a')]);
    expect(show(f.callTrees), 'a');
  });

  test('mutual recursion: one root, cycle leaf', () {
    final f = forestOf(['x', 'a', 'b'], [edge('b', 'a'), edge('a', 'b')]);
    // {a, b} is a root SCC entered at its first block (a); x is alone.
    expect(show(f.callTrees), 'a(b(a@)) x');
  });

  test('a cycle below a root is entered from the root', () {
    final f = forestOf(
      ['a', 'b', 'c'],
      [edge('a', 'c'), edge('c', 'b'), edge('b', 'c')],
    );
    expect(show(f.callTrees), 'a(c(b(c@)))');
  });

  test('roots ordered by reachable size, then path, then line', () {
    final graph = ChangeGraph(
      blocks: {
        'lone': block('lone', path: 'a', line: 9),
        'top': block('top', path: 'z'),
        'leaf': block('leaf', path: 'z', line: 2),
        'b2': block('b2', path: 'b', line: 5),
        'b1': block('b1', path: 'b', line: 3),
      },
      edges: [edge('top', 'leaf')],
    );
    expect(show(buildForest(graph).callTrees), 'top(leaf) lone b1 b2');
  });

  test('children follow call-site order', () {
    final f = forestOf(['a', 'b', 'c'], [edge('a', 'b', 5), edge('a', 'c', 2)]);
    expect(show(f.callTrees), 'a(c b)');
  });

  test('containers and other blocks are flat lists in block order', () {
    final graph = ChangeGraph(
      blocks: {
        'f#': block('f#', kind: BlockKind.fileScope),
        'f#T': block('f#T', kind: BlockKind.container),
        'f#g': block('f#g'),
        'g': block('g', kind: BlockKind.file),
        'f#U': block('f#U', kind: BlockKind.container),
      },
      edges: const [],
    );
    final f = buildForest(graph);
    expect(show(f.callTrees), 'f#g');
    expect(show(f.declarations), 'f#T f#U');
    expect(show(f.others), 'f# g');
  });

  test('tests get their own trees; code reached from tests repeats', () {
    final graph = ChangeGraph(
      blocks: {
        'tb': block('tb', isTest: true, line: 1),
        'a': block('a', line: 2),
        'b': block('b', line: 3),
        'ta': block('ta', isTest: true, line: 4),
        'helper': block('helper', isTest: true, line: 5),
        'lone': block('lone', isTest: true, line: 6),
      },
      edges: [
        edge('ta', 'a', 1),
        edge('ta', 'helper', 2),
        edge('tb', 'helper', 1),
        edge('tb', 'b', 2),
        edge('helper', 'b', 1),
        edge('a', 'b', 1),
      ],
    );
    final f = buildForest(graph);
    expect(show(f.callTrees), 'a(b)');
    // Roots from test-to-test edges, largest first; `helper` is called by
    // both tests and expanded under the first.
    expect(show(f.tests), 'tb(helper(b~) b~) ta(a~ helper~) lone');
  });

  test('a test never becomes the parent of code in the call trees', () {
    final graph = ChangeGraph(
      blocks: {'t': block('t', isTest: true), 'a': block('a', line: 2)},
      edges: [edge('t', 'a')],
    );
    final f = buildForest(graph);
    expect(show(f.callTrees), 'a');
    expect(show(f.tests), 't(a~)');
  });

  test('random graphs: every callable expanded exactly once', () {
    final random = Random(7);
    for (var round = 0; round < 200; round++) {
      final n = 1 + random.nextInt(25);
      final ids = [for (var i = 0; i < n; i++) 'n$i'];
      final pairs = <(int, int)>{};
      for (var e = random.nextInt(n * 3); e > 0; e--) {
        final from = random.nextInt(n), to = random.nextInt(n);
        if (from != to) pairs.add((from, to));
      }
      final tests = {
        for (final id in ids)
          if (random.nextInt(3) == 0) id,
      };
      final f = forestOfTests(ids, tests, [
        for (final (a, b) in pairs) edge(ids[a], ids[b], random.nextInt(50)),
      ]);
      final expanded = <String>[];
      void walk(TreeNode node, Set<String> ancestors) {
        if (node.kind == TreeNodeKind.block) {
          expanded.add(node.blockId);
        } else {
          expect(node.children, isEmpty);
          expect(
            ancestors.contains(node.blockId),
            node.kind == TreeNodeKind.cycle,
          );
        }
        for (final c in node.children) {
          walk(c, {...ancestors, node.blockId});
        }
      }

      for (final t in f.roots) {
        walk(t, {});
      }
      expect(expanded.toSet(), ids.toSet(), reason: 'round $round');
      expect(expanded, hasLength(n), reason: 'round $round');
      // No root is called from outside its own strongly connected component,
      // counting only edges within its group (code or tests).
      bool isTest(int v) => tests.contains(ids[v]);
      final within = {
        for (final (a, b) in pairs)
          if (isTest(a) == isTest(b)) (a, b),
      };
      final component = stronglyConnectedComponents([
        for (var i = 0; i < n; i++)
          [
            for (final (a, b) in within)
              if (a == i) b,
          ],
      ]);
      for (final root in [...f.callTrees, ...f.tests]) {
        final r = ids.indexOf(root.blockId);
        expect(isTest(r), f.tests.contains(root));
        for (final (a, b) in within) {
          if (b == r) expect(component[a], component[r]);
        }
      }
      // Code trees contain no tests; tests show code only as repeats.
      void check(TreeNode node, bool inTests) {
        final test = isTest(ids.indexOf(node.blockId));
        if (!inTests) expect(test, isFalse);
        if (inTests && !test) expect(node.kind, TreeNodeKind.repeat);
        for (final c in node.children) {
          check(c, inTests);
        }
      }

      for (final t in f.callTrees) {
        check(t, false);
      }
      for (final t in f.tests) {
        check(t, true);
      }
    }
  });

  test('deep chains do not overflow the stack', () {
    const n = 100000;
    final ids = [for (var i = 0; i < n; i++) 'n$i'];
    final f = forestOf(ids, [
      for (var i = 0; i + 1 < n; i++) edge(ids[i], ids[i + 1]),
      edge(ids[n - 1], ids[0]),
    ]);
    expect(f.callTrees, hasLength(1));
    var depth = 0;
    for (
      var node = f.callTrees.single;
      node.children.isNotEmpty;
      node = node.children.single
    ) {
      depth++;
    }
    expect(depth, n);
  });
}
