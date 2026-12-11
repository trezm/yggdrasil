import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/widgets/forest/forest_controller.dart';

ForestController _sample() {
  final s = buildSampleReview();
  return ForestController(forest: s.analysis.forest, graph: s.graph);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('everything starts expanded; rows include section headers', () {
    final c = _sample();
    addTearDown(c.dispose);
    expect(c.rows.first.isHeader, isTrue);
    expect(
      c.rows.where((r) => r.isHeader).map((r) => r.section),
      ForestSection.values,
    );
    // 22 call and test tree nodes (incl. repeat/cycle), 3 declarations,
    // 7 others.
    expect(c.rows.where((r) => !r.isHeader), hasLength(22 + 3 + 7));
  });

  test('section counts do not depend on what is expanded', () {
    final c = _sample();
    addTearDown(c.dispose);
    Map<ForestSection, int> counts() => {
      for (final r in c.rows.where((r) => r.isHeader)) r.section: r.count,
    };
    final expanded = counts();
    c.collapseAll();
    expect(counts(), expanded);
    // Repeat leaves are not counted: every block is counted exactly once.
    expect(
      expanded.values.reduce((a, b) => a + b),
      buildSampleReview().graph.blocks.length,
    );
  });

  test('large forests only expand roots', () {
    final s = buildSampleReview();
    final c = ForestController(
      forest: s.analysis.forest,
      graph: s.graph,
      largeForestThreshold: 5,
    );
    addTearDown(c.dispose);
    expect(c.isExpanded('src/main.rs#main'), isTrue);
    expect(c.isExpanded('src/server.rs#Server::run'), isFalse);
  });

  test('next / previous walk distinct visible blocks', () {
    final c = _sample();
    addTearDown(c.dispose);
    expect(c.next(null), 'src/main.rs#main');
    expect(c.next('src/main.rs#main'), 'src/config.rs#load');
    // parse_value appears twice (block + cycle); it is visited once.
    expect(c.next('src/config.rs#parse_array'), 'src/server.rs#Server::run');
    expect(c.previous('src/config.rs#load'), 'src/main.rs#main');
    expect(c.previous('src/main.rs#main'), isNull);
    final last = c.rows.last.blockId;
    expect(c.next(last), isNull);
    expect(c.previous(null), last);

    c.setExpanded('src/main.rs#main', false);
    expect(
      c.next('src/main.rs#main'),
      'web/src/views/requests.ts#renderRequests',
    );
    // The Tests section follows the call trees.
    expect(
      c.next('web/src/api/client.ts#ApiClient.withTimeout'),
      'src/server.rs#tests::slow_requests_time_out',
    );
  });

  test(
    'reveal expands ancestors, clears a hiding filter and moves the cursor',
    () {
      final c = _sample();
      addTearDown(c.dispose);
      c.collapseAll();
      const target = 'src/auth.rs#validate_header';
      expect(c.rows.any((r) => r.blockId == target), isFalse);
      c.filter = 'retry';
      c.reveal(target);
      expect(c.filter, isEmpty);
      final index = c.indexOfBlock(target);
      expect(index, greaterThan(0));
      expect(c.rows[index].node!.kind, TreeNodeKind.block);
      expect(c.cursorKey, c.rows[index].key);
    },
  );

  test('setData keeps expansion of surviving blocks', () {
    final c = _sample();
    addTearDown(c.dispose);
    c.setExpanded('src/server.rs#Server::run', false);
    final s = buildSampleReview();
    c.setData(s.analysis.forest, s.graph);
    expect(c.isExpanded('src/server.rs#Server::run'), isFalse);
    expect(c.isExpanded('src/main.rs#main'), isTrue);
  });
}
