import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';

Iterable<TreeNode> _walk(Iterable<TreeNode> nodes) sync* {
  for (final n in nodes) {
    yield n;
    yield* _walk(n.children);
  }
}

void main() {
  final sample = buildSampleReview();
  final graph = sample.graph;
  final forest = sample.analysis.forest;

  test('every block appears in the forest exactly once as a block node', () {
    final nodes = _walk(forest.roots).toList();
    final primary = nodes
        .where((n) => n.kind == TreeNodeKind.block)
        .map((n) => n.blockId)
        .toList();
    expect(primary.toSet(), graph.blocks.keys.toSet());
    expect(primary.length, primary.toSet().length);
  });

  test('covers the required shapes', () {
    final nodes = _walk(forest.callTrees).toList();
    expect(forest.callTrees, hasLength(2));
    expect(forest.tests.map((t) => t.blockId), [
      'src/server.rs#tests::slow_requests_time_out',
    ]);
    expect(graph.blocks[forest.tests.single.blockId]!.isTest, isTrue);
    expect(forest.tests.single.children.single.kind, TreeNodeKind.repeat);
    expect(nodes.where((n) => n.kind == TreeNodeKind.repeat), isNotEmpty);
    expect(nodes.where((n) => n.kind == TreeNodeKind.cycle), isNotEmpty);
    expect(
      graph.edges.where((e) => e.confidence == EdgeConfidence.ambiguous),
      isNotEmpty,
    );
    final kinds = graph.blocks.values.map((b) => b.kind).toSet();
    expect(kinds, BlockKind.values.toSet());
    expect(
      graph.blocks.values.where((b) => b.changeType == ChangeType.removed),
      isNotEmpty,
    );
    int depth(TreeNode n) =>
        1 + n.children.fold(0, (m, c) => depth(c) > m ? depth(c) : m);
    expect(depth(forest.callTrees.first), greaterThanOrEqualTo(3));
  });

  test('line numbers and inHunk flags agree with the file texts', () {
    for (final MapEntry(key: id, value: diff)
        in sample.analysis.diffs.entries) {
      final block = graph.blocks[id]!;
      final texts = sample.analysis.texts[block.path];
      for (final row in diff.rows.where((r) => r.kind != DiffRowKind.gap)) {
        if (row.headLine case final h?) {
          expect(
            texts!.head!.split('\n')[h - 1],
            row.text,
            reason: '$id head $h',
          );
        }
        if (row.baseLine case final b?) {
          expect(
            texts!.base!.split('\n')[b - 1],
            row.text,
            reason: '$id base $b',
          );
        }
        if (row.kind != DiffRowKind.context) expect(row.inHunk, isTrue);
      }
    }
  });

  test('call sites point at the callee name', () {
    for (final e in graph.edges) {
      final caller = graph.blocks[e.from]!;
      final callee = graph.blocks[e.to]!;
      for (final site in e.sites) {
        final text = sample.analysis.texts[caller.path]!.on(site.side)!;
        final line = text.split('\n')[site.line - 1];
        expect(line.substring(site.column, site.endColumn), callee.name);
      }
    }
  });

  test('block counts match their rows', () {
    for (final MapEntry(key: id, value: diff)
        in sample.analysis.diffs.entries) {
      final block = graph.blocks[id]!;
      if (block.kind == BlockKind.container ||
          block.kind == BlockKind.fileScope) {
        continue;
      }
      expect(
        diff.rows.where((r) => r.kind == DiffRowKind.added).length,
        block.additions,
        reason: id,
      );
      expect(
        diff.rows.where((r) => r.kind == DiffRowKind.removed).length,
        block.deletions,
        reason: id,
      );
    }
  });

  test('comment anchors land on hunk rows of some block', () {
    for (final c in sample.comments.where((c) => c.anchor != null)) {
      final a = c.anchor!;
      final hit = sample.analysis.diffs.values
          .expand((d) => d.rows)
          .any(
            (r) =>
                r.kind != DiffRowKind.gap &&
                r.inHunk &&
                r.side == a.side &&
                r.line == a.line,
          );
      expect(hit, isTrue, reason: '${c.id}');
    }
  });

  test('highlight tokens are within their lines and sorted', () {
    for (final MapEntry(key: path, value: lines)
        in sample.headHighlights.entries) {
      final text = sample.analysis.texts[path]!.head!.split('\n');
      for (var i = 0; i < lines.length; i++) {
        var last = 0;
        for (final t in lines[i]) {
          expect(t.start, greaterThanOrEqualTo(last));
          expect(t.end, lessThanOrEqualTo(text[i].length));
          last = t.end;
        }
      }
    }
  });
}
