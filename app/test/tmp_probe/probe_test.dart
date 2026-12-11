// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/ygg_core.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import '../support/git_fixture.dart';

void main() {
  test('dump', () async {
    final dir = await createPolyglotRepo();
    final a = await const IsolateAnalysisLoader()
        .start(
          ReviewTarget(
            LocalRangeSpec(repoPath: dir.path, base: 'main', head: 'feature'),
          ),
          (_) {},
        )
        .result;
    void dump(TreeNode n, int d) {
      final b = a.graph.blocks[n.blockId]!;
      print(
        '${'  ' * d}${n.kind.name} ${n.blockId} [${b.kind.name}/${b.changeType.name}] ${n.via?.confidence.name ?? ''}',
      );
      for (final c in n.children) {
        dump(c, d + 1);
      }
    }

    print('CALL');
    for (final r in a.forest.callTrees) {
      dump(r, 1);
    }
    print('DECL');
    for (final r in a.forest.declarations) {
      dump(r, 1);
    }
    print('OTHER');
    for (final r in a.forest.others) {
      dump(r, 1);
    }
    print(a.warnings);
    for (final r in a.diffs['src/server.rs#handle']!.rows) {
      print('${r.kind.name} ${r.baseLine} ${r.headLine} ${r.inHunk} ${r.text}');
    }
    dir.deleteSync(recursive: true);
  });
}
