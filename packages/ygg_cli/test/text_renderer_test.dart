import 'package:test/test.dart';
import 'package:ygg_cli/ygg_cli.dart';
import 'package:ygg_core/model.dart';

import 'sample_analysis.dart';

void main() {
  test('renders the forest with every marker', () {
    expect(const TextRenderer().render(sampleAnalysis()), '''
main ← feature  (0123456..fedcba9)  4 files  +14 −6
Add a parser
CALL TREES (2)
├─ ƒ main  src/a.rs:1  +2 −1
│  ├─ ƒ Parser::parse  src/a.rs:8  +3  [new]
│  │  └─ ƒ main  src/a.rs:1  ↻
│  ├─ ƒ helper  tools/b.py:3  +1 −1  ?
│  └─ ƒ old  src/a.rs:10  −4  [removed]
└─ ƒ run  tools/b.py:6  +2  [new]
   └─ ƒ Parser::parse  src/a.rs:8  ?  ↗
TESTS & EXAMPLES (1)
└─ ƒ test_run  tests/test_b.py:1  +2  [new]
   └─ ƒ run  tools/b.py:6  ↗
TYPES & DECLARATIONS (1)
└─ ◇ impl Config @Display  src/a.rs:12  +1
OTHER CHANGES (2)
├─ ▤ src/a.rs (file scope)  +1
└─ ▤ README.md  +2
legend: ? ambiguous edge   ↗ shown above   ↻ calls an ancestor
''');
  });

  test('edges, stats and warnings', () {
    final analysis = sampleAnalysis(warnings: ['x.rs: could not be parsed']);
    final text = TextRenderer(
      edges: true,
      counts: AnalysisCounts.of(analysis),
      timings: const StageTimings({
        AnalysisStage.fetchingChanges: Duration(milliseconds: 3),
        AnalysisStage.parsing: Duration(milliseconds: 40),
      }, total: Duration(milliseconds: 50)),
    ).render(analysis);
    expect(
      text,
      endsWith('''
legend: ? ambiguous edge   ↗ shown above   ↻ calls an ancestor
EDGES (6)
  src/a.rs#main → src/a.rs#Parser::parse  resolved  head:2:5
  src/a.rs#main → tools/b.py#helper  ambiguous  head:3:5
  src/a.rs#main → src/a.rs#old  resolved  head:4:5 base:4:5
  src/a.rs#Parser::parse → src/a.rs#main  resolved  head:9:9
  tools/b.py#run → src/a.rs#Parser::parse  ambiguous  head:7:5
  tests/test_b.py#test_run → tools/b.py#run  resolved  head:2:5
STATS
  files                   4
  blocks                  9  (callable 6, container 1, fileScope 1, file 1)
  change types            added 3, modified 5, removed 1
  callables               6  (code 5, test 1)
  edges                   6  (resolved 4, ambiguous 2)
  call trees              2  (single node 0, max depth 3, repeats 1, cycles 1)
  test trees              1  (single node 0, max depth 2, repeats 1, cycles 0)
  time fetchingChanges    3 ms
  time parsing            40 ms
  time total              50 ms
WARNINGS (1)
  x.rs: could not be parsed
'''),
    );
  });

  test('colour marks removed blocks and dims ambiguous and repeat nodes', () {
    final text = const TextRenderer(color: true).render(sampleAnalysis());
    expect(text, contains('\x1B[31mold\x1B[0m'));
    expect(text, contains('\x1B[2mƒ helper  tools/b.py:3  +1 −1  ?\x1B[0m'));
    expect(text, contains('\x1B[2mƒ Parser::parse  src/a.rs:8  ?  ↗\x1B[0m'));
  });

  test('an empty change set', () {
    final analysis = ReviewAnalysis(
      info: const ChangeSetInfo(
        title: 'HEAD ← HEAD',
        baseSha: 'aaaaaaaa',
        headSha: 'aaaaaaaa',
        baseLabel: 'HEAD',
        headLabel: 'HEAD',
      ),
      files: const [],
      graph: ChangeGraph(blocks: const {}, edges: const []),
      forest: const ChangeForest(),
      diffs: const {},
    );
    expect(const TextRenderer().render(analysis), '''
HEAD ← HEAD  (aaaaaaa..aaaaaaa)  0 files  +0 −0
No changes.
''');
  });
}
