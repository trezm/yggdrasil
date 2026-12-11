// Opens real repositories through the production loading path (background
// isolate, LocalGitChangeSource, TreeSitterAnalyzer) and checks structural
// invariants of the result. Prints one measurement line per repository.
// Skipped for repositories that are not present on this machine.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/review_spec.dart';

const _root = '/tmp/claude-0/s/805548968771/scratchpad/repos';
const _repos = ['thruster', 'gin', 'flask', 'express', 'zod'];
const _range = ('HEAD~40', 'HEAD');

Iterable<TreeNode> _walk(Iterable<TreeNode> nodes) sync* {
  for (final n in nodes) {
    yield n;
    yield* _walk(n.children);
  }
}

void main() {
  for (final name in _repos) {
    final path = '$_root/$name';
    test(
      name,
      skip: Directory(path).existsSync() ? false : '$path is not present',
      timeout: const Timeout(Duration(minutes: 3)),
      () async {
        final stages = <AnalysisStage>{};
        final watch = Stopwatch()..start();
        final analysis = await IsolateAnalysisLoader()
            .start(
              ReviewTarget(
                LocalRangeSpec(
                  repoPath: path,
                  base: _range.$1,
                  head: _range.$2,
                ),
              ),
              (p) => stages.add(p.stage),
            )
            .result;
        watch.stop();

        final graph = analysis.graph;
        final forest = analysis.forest;
        final nodes = _walk(forest.roots).toList();
        final primary = [
          for (final n in nodes)
            if (n.kind == TreeNodeKind.block) n.blockId,
        ];
        final ambiguous = graph.edges
            .where((e) => e.confidence == EdgeConfidence.ambiguous)
            .length;
        int depth(TreeNode n) =>
            1 + n.children.fold(0, (m, c) => depth(c) > m ? depth(c) : m);
        final deepest = forest.callTrees.fold(
          0,
          (m, t) => depth(t) > m ? depth(t) : m,
        );
        final fanIn = {
          for (final id in graph.blocks.keys) id: graph.incoming(id).length,
        };
        final busiest = fanIn.entries.reduce(
          (a, b) => a.value >= b.value ? a : b,
        );
        // ignore: avoid_print
        print(
          'REPO $name ${_range.$1}..${_range.$2}: '
          'files=${analysis.files.length} blocks=${graph.blocks.length} '
          'edges=${graph.edges.length} (ambiguous $ambiguous) '
          'trees=${forest.roots.length} '
          '(call ${forest.callTrees.length}, tests ${forest.tests.length}, '
          'decl ${forest.declarations.length}, other ${forest.others.length}) '
          'deepest=$deepest maxFanIn=${busiest.value} (${busiest.key}) '
          'time=${watch.elapsedMilliseconds}ms '
          'warnings=${analysis.warnings.length}'
          '${analysis.warnings.isEmpty ? '' : ' ${analysis.warnings.take(3)}'}',
        );

        expect(stages, isNotEmpty, reason: 'progress is streamed');
        expect(primary.toSet(), graph.blocks.keys.toSet());
        expect(primary, hasLength(primary.toSet().length));
        expect(analysis.diffs.keys.toSet(), graph.blocks.keys.toSet());
        for (final e in graph.edges) {
          expect(graph.blocks, contains(e.from));
          expect(graph.blocks, contains(e.to));
        }
      },
    );
  }
}
