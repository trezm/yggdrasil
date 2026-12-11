import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';

void main() {
  test('debug print', () {
    final s = buildSampleReview();
    void p(TreeNode n, int d) {
      final b = s.block(n.blockId);
      // ignore: avoid_print
      print(
        '${'  ' * d}${n.kind.name} ${b.qualifiedName} ${b.changeType.name} +${b.additions}-${b.deletions} ${n.via?.confidence.name ?? ''} rows=${s.diff(n.blockId).rows.length}',
      );
      for (final c in n.children) {
        p(c, d + 1);
      }
    }

    for (final r in s.analysis.forest.roots) {
      p(r, 0);
    }
  });
}
