/// Forest construction for the sample (design §1.3, simplified: roots are
/// given explicitly).
library;

import 'package:ygg_core/model.dart';

/// Expands [roots] depth-first, children in call-site order ([order] holds
/// each edge's first call site position); roots that are test callables form
/// [ChangeForest.tests]. Throws when a callable is missing.
ChangeForest buildSampleForest(
  ChangeGraph graph,
  List<String> roots,
  Map<CallEdge, int> order,
) {
  final expanded = <String>{};
  TreeNode node(String id, CallEdge? via, List<String> ancestors) {
    if (ancestors.contains(id)) {
      return TreeNode(blockId: id, kind: TreeNodeKind.cycle, via: via);
    }
    if (!expanded.add(id)) {
      return TreeNode(blockId: id, kind: TreeNodeKind.repeat, via: via);
    }
    final out = [...graph.outgoing(id)]
      ..sort((a, b) => order[a]!.compareTo(order[b]!));
    return TreeNode(
      blockId: id,
      via: via,
      children: [
        for (final e in out) node(e.to, e, [...ancestors, id]),
      ],
    );
  }

  final trees = [for (final r in roots) node(r, null, const [])];
  final callables = graph.blocks.values.where(
    (b) => b.kind == BlockKind.callable,
  );
  for (final b in callables) {
    if (!expanded.contains(b.id)) {
      throw StateError('${b.id} is not in the forest');
    }
  }
  List<TreeNode> flat(bool Function(ChangeBlock) test) => [
    for (final b in graph.blocks.values)
      if (test(b)) TreeNode(blockId: b.id),
  ];
  bool isTest(TreeNode n) => graph.blocks[n.blockId]?.isTest ?? false;
  return ChangeForest(
    callTrees: [
      for (final t in trees)
        if (!isTest(t)) t,
    ],
    tests: [
      for (final t in trees)
        if (isTest(t)) t,
    ],
    declarations: flat((b) => b.kind == BlockKind.container),
    others: flat(
      (b) => b.kind == BlockKind.fileScope || b.kind == BlockKind.file,
    ),
  );
}
