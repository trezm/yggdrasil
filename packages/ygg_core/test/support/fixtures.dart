/// Building analyses from literal texts, and the invariants every analysis
/// must satisfy.
library;

import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'toy_language.dart';

const info = ChangeSetInfo(title: 't', baseSha: 'b', headSha: 'h');

/// [text] without its first character when that is a newline, so fixtures can
/// start on the line after `'''`.
String src(String text) => text.startsWith('\n') ? text.substring(1) : text;

/// The [FileChange] of [path] going from [base] to [head] (null: absent).
FileChange changeOf(String path, String? base, String? head) {
  final hunks = diffLines(base ?? '', head ?? '');
  var additions = 0, deletions = 0;
  for (final h in hunks) {
    for (final l in h.lines) {
      if (l.kind == DiffLineKind.added) additions++;
      if (l.kind == DiffLineKind.removed) deletions++;
    }
  }
  return FileChange(
    path: path,
    status: base == null
        ? FileStatus.added
        : head == null
        ? FileStatus.removed
        : FileStatus.modified,
    hunks: hunks,
    additions: additions,
    deletions: deletions,
  );
}

/// An [AnalyzedFile] for [path]; `*.toy` files get toy symbols.
AnalyzedFile fileOf(String path, String? base, String? head) {
  final toy = path.endsWith('.toy');
  return AnalyzedFile(
    change: changeOf(path, base, head),
    baseText: base,
    headText: head,
    baseSymbols: toy && base != null ? parseToy(base) : null,
    headSymbols: toy && head != null ? parseToy(head) : null,
  );
}

/// Analyses files given as `path: (base, head)`, then checks [expectValid].
ReviewAnalysis analyze(Map<String, (String?, String?)> files) {
  final analysis = buildAnalysis(
    info: info,
    files: [
      for (final MapEntry(key: path, value: (base, head)) in files.entries)
        fileOf(path, base, head),
    ],
  );
  expectValid(analysis);
  return analysis;
}

/// Blocks of [analysis] in order.
List<ChangeBlock> blocksOf(ReviewAnalysis analysis) =>
    analysis.graph.blocks.values.toList();

/// The coverage invariant and the structural guarantees of the model.
void expectValid(ReviewAnalysis analysis) {
  final blocks = analysis.graph.blocks;

  // Every changed line belongs to exactly one block.
  var additions = 0, deletions = 0;
  for (final f in analysis.files) {
    if (f.hunks.isEmpty) {
      additions += f.additions;
      deletions += f.deletions;
    }
    for (final h in f.hunks) {
      for (final l in h.lines) {
        if (l.kind == DiffLineKind.added) additions++;
        if (l.kind == DiffLineKind.removed) deletions++;
      }
    }
  }
  expect(
    blocks.values.fold(0, (s, b) => s + b.additions),
    additions,
    reason: 'additions covered',
  );
  expect(
    blocks.values.fold(0, (s, b) => s + b.deletions),
    deletions,
    reason: 'deletions covered',
  );
  for (final b in blocks.values.where((b) => b.kind != BlockKind.file)) {
    expect(b.additions + b.deletions, greaterThan(0), reason: b.id);
  }

  // Every block is in the forest exactly once as a block node.
  final seen = <String>[];
  void walk(TreeNode node) {
    expect(blocks, contains(node.blockId));
    if (node.kind == TreeNodeKind.block) {
      seen.add(node.blockId);
    } else {
      expect(node.children, isEmpty);
    }
    node.children.forEach(walk);
  }

  analysis.forest.roots.forEach(walk);

  // Code trees hold only code; test trees show code only as repeat leaves.
  void walkGroup(TreeNode node, {required bool tests}) {
    final block = blocks[node.blockId]!;
    expect(block.kind, BlockKind.callable);
    if (!tests || node.kind == TreeNodeKind.block) {
      expect(block.isTest, tests, reason: node.blockId);
    }
    for (final c in node.children) {
      walkGroup(c, tests: tests);
    }
  }

  for (final t in analysis.forest.callTrees) {
    walkGroup(t, tests: false);
  }
  for (final t in analysis.forest.tests) {
    walkGroup(t, tests: true);
  }
  expect(seen.toSet(), blocks.keys.toSet());
  expect(seen, hasLength(blocks.length));

  // Edges: callable to callable, no self edges, one per pair, sites present.
  final pairs = <(String, String)>{};
  for (final e in analysis.graph.edges) {
    expect(e.from, isNot(e.to));
    expect(blocks[e.from]!.kind, BlockKind.callable);
    expect(blocks[e.to]!.kind, BlockKind.callable);
    expect(pairs.add((e.from, e.to)), isTrue);
    if (!blocks[e.from]!.isTest) expect(blocks[e.to]!.isTest, isFalse);
    expect(e.sites, isNotEmpty);
  }

  // Every block has a diff showing exactly its own changed lines, and no
  // changed line is shown in two blocks.
  expect(analysis.diffs.keys.toSet(), blocks.keys.toSet());
  final shown = <(String, DiffSide, int), String>{};
  for (final b in blocks.values) {
    final rows = analysis.diffs[b.id]!.rows;
    // A file without hunks has nothing to show; its counts are the host's.
    if (b.kind == BlockKind.file && rows.isEmpty) continue;
    expect(
      rows.where((r) => r.kind == DiffRowKind.added).length,
      b.additions,
      reason: '${b.id} added rows',
    );
    expect(
      rows.where((r) => r.kind == DiffRowKind.removed).length,
      b.deletions,
      reason: '${b.id} removed rows',
    );
    for (final r in rows.where((r) => r.kind != DiffRowKind.context)) {
      if (r.kind == DiffRowKind.gap) continue;
      final other = shown[(b.path, r.side, r.line!)];
      expect(other, isNull, reason: '$r shown in ${b.id} and $other');
      shown[(b.path, r.side, r.line!)] = b.id;
    }
  }
}
