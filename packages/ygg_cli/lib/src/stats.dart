/// Counts and timings of one analysis (`--stats`).
library;

import 'package:ygg_core/model.dart';

/// How long each stage of the analysis took.
final class StageTimings {
  const StageTimings(this.stages, {required this.total});

  /// Duration per stage, in the order the stages ran. Only stages that ran
  /// are present.
  final Map<AnalysisStage, Duration> stages;

  /// From the first progress report to [StageTimer.finish].
  final Duration total;
}

/// Records [AnalysisProgress] reports and turns them into [StageTimings].
final class StageTimer {
  /// Creates a timer that reads the clock through [elapsed].
  StageTimer(this.elapsed);

  /// Reads the time since the start of the analysis.
  final Duration Function() elapsed;
  final _starts = <AnalysisStage, Duration>{};

  /// Pass to `analyzeChangeSet(onProgress: ...)`.
  void onProgress(AnalysisProgress progress) =>
      _starts.putIfAbsent(progress.stage, elapsed);

  /// The timings so far: each stage lasts until the next one starts; the
  /// last stage that is not [AnalysisStage.done] lasts until now.
  StageTimings finish() {
    final now = elapsed();
    final ordered = _starts.entries.toList()
      ..sort((a, b) => a.key.index.compareTo(b.key.index));
    final stages = <AnalysisStage, Duration>{};
    for (var i = 0; i < ordered.length; i++) {
      final MapEntry(key: stage, value: start) = ordered[i];
      if (stage == AnalysisStage.done) continue;
      final end = i + 1 < ordered.length ? ordered[i + 1].value : now;
      stages[stage] = end - start;
    }
    return StageTimings(stages, total: now);
  }
}

/// Shape of one forest section (call trees or test trees).
final class TreeCounts {
  const TreeCounts({
    required this.trees,
    required this.singleNodeTrees,
    required this.maxDepth,
    required this.repeatNodes,
    required this.cycleNodes,
  });

  /// Counts [roots].
  factory TreeCounts.of(List<TreeNode> roots) {
    var repeats = 0, cycles = 0, maxDepth = 0;
    void walk(TreeNode node, int depth) {
      if (depth > maxDepth) maxDepth = depth;
      switch (node.kind) {
        case TreeNodeKind.repeat:
          repeats++;
        case TreeNodeKind.cycle:
          cycles++;
        case TreeNodeKind.block:
          for (final child in node.children) {
            walk(child, depth + 1);
          }
      }
    }

    for (final tree in roots) {
      walk(tree, 1);
    }
    return TreeCounts(
      trees: roots.length,
      singleNodeTrees: roots.where((t) => t.children.isEmpty).length,
      maxDepth: maxDepth,
      repeatNodes: repeats,
      cycleNodes: cycles,
    );
  }

  /// Number of trees.
  final int trees;

  /// Trees that consist of their root only.
  final int singleNodeTrees;

  /// Nodes on the longest root-to-leaf path (0 without trees).
  final int maxDepth;

  /// [TreeNodeKind.repeat] nodes.
  final int repeatNodes;

  /// [TreeNodeKind.cycle] nodes.
  final int cycleNodes;
}

/// Structural counts of an analysis.
final class AnalysisCounts {
  const AnalysisCounts({
    required this.files,
    required this.blocksByKind,
    required this.blocksByChange,
    required this.codeCallables,
    required this.testCallables,
    required this.resolvedEdges,
    required this.ambiguousEdges,
    required this.callTrees,
    required this.testTrees,
  });

  /// Counts [analysis].
  factory AnalysisCounts.of(ReviewAnalysis analysis) {
    final byKind = {for (final k in BlockKind.values) k: 0};
    final byChange = {for (final c in ChangeType.values) c: 0};
    var tests = 0;
    for (final block in analysis.graph.blocks.values) {
      byKind[block.kind] = byKind[block.kind]! + 1;
      byChange[block.changeType] = byChange[block.changeType]! + 1;
      if (block.kind == BlockKind.callable && block.isTest) tests++;
    }
    final edges = analysis.graph.edges;
    final resolved = edges
        .where((e) => e.confidence == EdgeConfidence.resolved)
        .length;
    return AnalysisCounts(
      files: analysis.files.length,
      blocksByKind: byKind,
      blocksByChange: byChange,
      codeCallables: byKind[BlockKind.callable]! - tests,
      testCallables: tests,
      resolvedEdges: resolved,
      ambiguousEdges: edges.length - resolved,
      callTrees: TreeCounts.of(analysis.forest.callTrees),
      testTrees: TreeCounts.of(analysis.forest.tests),
    );
  }

  /// Changed files.
  final int files;

  /// Blocks per [BlockKind], every kind present.
  final Map<BlockKind, int> blocksByKind;

  /// Blocks per [ChangeType], every type present.
  final Map<ChangeType, int> blocksByChange;

  /// [BlockKind.callable] blocks that are not test code.
  final int codeCallables;

  /// [BlockKind.callable] blocks that are test code ([ChangeBlock.isTest]).
  final int testCallables;

  /// Edges with [EdgeConfidence.resolved].
  final int resolvedEdges;

  /// Edges with [EdgeConfidence.ambiguous].
  final int ambiguousEdges;

  /// The [ChangeForest.callTrees] section.
  final TreeCounts callTrees;

  /// The [ChangeForest.tests] section.
  final TreeCounts testTrees;

  /// All blocks.
  int get blocks => blocksByKind.values.fold(0, (a, b) => a + b);
}
