import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';
import 'support/toy_language.dart';

final class FakeSource implements ChangeSource {
  FakeSource(
    this.changes,
    this.texts, {
    this.failRead = const {},
    this.failInfo = false,
  });

  final List<FileChange> changes;

  /// `'base:path'` / `'head:path'` → text.
  final Map<String, String> texts;
  final Set<String> failRead;
  final bool failInfo;

  final List<String> reads = [];
  final Map<String, int> _inFlight = {};
  int maxFilesInFlight = 0;

  @override
  Future<ChangeSetInfo> info() async {
    if (failInfo) throw StateError('no info');
    return info0;
  }

  @override
  Future<List<FileChange>> files() async => changes;

  @override
  Future<String?> read(String path, DiffSide side) async {
    reads.add('${side.name}:$path');
    _inFlight.update(path, (n) => n + 1, ifAbsent: () => 1);
    if (_inFlight.length > maxFilesInFlight) {
      maxFilesInFlight = _inFlight.length;
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
    if (_inFlight.update(path, (n) => n - 1) == 0) _inFlight.remove(path);
    if (failRead.contains(path)) throw StateError('cannot read $path');
    return texts['${side.name}:$path'];
  }
}

const info0 = ChangeSetInfo(title: 'PR', baseSha: 'b', headSha: 'h');

/// A source whose changes are computed from `path: (base, head)` texts.
FakeSource sourceOf(
  Map<String, (String?, String?)> files, {
  Set<String> failRead = const {},
  Set<String> dropPatch = const {},
}) {
  final changes = <FileChange>[];
  final texts = <String, String>{};
  for (final MapEntry(key: path, value: (base, head)) in files.entries) {
    final change = changeOf(path, base, head);
    changes.add(
      dropPatch.contains(path)
          ? FileChange(
              path: path,
              status: change.status,
              additions: change.additions,
              deletions: change.deletions,
            )
          : change,
    );
    if (base != null) texts['base:$path'] = base;
    if (head != null) texts['head:$path'] = head;
  }
  return FakeSource(changes, texts, failRead: failRead);
}

final _main = (
  src('''
fn main
  serve()
end
'''),
  src('''
fn main
  serve()
  log()
end
'''),
);

final _server = (
  src('''
class Server
  fn serve
    handle()
  end
  fn handle
  end
end
'''),
  src('''
class Server
  fn serve
    self.handle()
  end
  fn handle
    work()
  end
end
'''),
);

void main() {
  test('happy path end to end', () async {
    final source = sourceOf({
      'src/main.toy': _main,
      'src/server.toy': _server,
      'README.md': ('old\n', 'new\n'),
    });
    final progress = <AnalysisProgress>[];
    final a = await analyzeChangeSet(
      source: source,
      analyzer: ToyAnalyzer(),
      onProgress: progress.add,
    );
    expectValid(a);
    expect(a.info.title, 'PR');
    expect(a.warnings, isEmpty);
    expect(a.files.map((f) => f.path), [
      'src/main.toy',
      'src/server.toy',
      'README.md',
    ]);
    expect(
      a.graph.edges.map((e) => '${e.from} -> ${e.to} ${e.confidence.name}'),
      [
        'src/main.toy#main -> src/server.toy#Server.serve ambiguous',
        'src/server.toy#Server.serve -> src/server.toy#Server.handle resolved',
      ],
    );
    expect(a.forest.callTrees, hasLength(1));
    expect(a.forest.callTrees.single.blockId, 'src/main.toy#main');
    expect(a.forest.others.single.blockId, 'README.md');
    expect(a.texts.keys, ['src/main.toy', 'src/server.toy', 'README.md']);
    expect(a.texts['README.md']!.base, 'old\n');

    final stages = progress.map((p) => p.stage).toList();
    expect(stages.toSet().toList(), AnalysisStage.values);
    for (var i = 1; i < stages.length; i++) {
      expect(stages[i].index, greaterThanOrEqualTo(stages[i - 1].index));
    }
    final reading = progress.where(
      (p) => p.stage == AnalysisStage.readingFiles,
    );
    expect(reading.map((p) => p.completed), [0, 1, 2, 3]);
    expect(reading.every((p) => p.total == 3), isTrue);
    final parsing = progress.where((p) => p.stage == AnalysisStage.parsing);
    expect(parsing.last.completed, parsing.last.total);
    expect(parsing.last.total, 3);
  });

  test('a file that fails to read or parse is degraded, not fatal', () async {
    final source = sourceOf(
      {'a.toy': _main, 'b.toy': _main, 'c.toy': _server},
      failRead: {'a.toy'},
    );
    final a = await analyzeChangeSet(
      source: source,
      analyzer: ToyAnalyzer(failOn: {'b.toy'}),
    );
    expectValid(a);
    expect(a.warnings, hasLength(2));
    expect(a.warnings[0], startsWith('a.toy: could not be read'));
    expect(a.warnings[1], startsWith('b.toy: could not be parsed'));
    expect(a.graph.blocks['a.toy']!.kind, BlockKind.file);
    expect(a.graph.blocks['b.toy']!.kind, BlockKind.file);
    expect(a.graph.blocks['c.toy#Server.serve']!.kind, BlockKind.callable);
    expect(a.texts.containsKey('a.toy'), isFalse);
    expect(a.texts['b.toy']!.head, _main.$2);
  });

  test('failures of info() and files() propagate', () async {
    final source = FakeSource(const [], const {}, failInfo: true);
    await expectLater(
      analyzeChangeSet(source: source, analyzer: ToyAnalyzer()),
      throwsStateError,
    );
  });

  test('missing patches are computed from the texts', () async {
    final source = sourceOf(
      {'s.toy': _server, 'same.txt': ('x\n', 'x\n')},
      dropPatch: {'s.toy', 'same.txt'},
    );
    final a = await analyzeChangeSet(source: source, analyzer: ToyAnalyzer());
    expectValid(a);
    final s = a.files.first;
    expect(s.hunks, isNotEmpty);
    expect((s.additions, s.deletions), (2, 1));
    expect(a.graph.blocks.keys, [
      's.toy#Server.serve',
      's.toy#Server.handle',
      'same.txt',
    ]);
    expect(a.files[1].hunks, isEmpty);
  });

  test('binary files are not read; huge texts are not parsed', () async {
    final huge = 'fn f\n${'  x()\n' * 300000}end\n';
    final source = FakeSource(
      [
        const FileChange(
          path: 'i.png',
          status: FileStatus.modified,
          isBinary: true,
        ),
        changeOf('big.toy', huge, '$huge\n'),
      ],
      {'base:big.toy': huge, 'head:big.toy': '$huge\n'},
    );
    final analyzer = ToyAnalyzer();
    final a = await analyzeChangeSet(source: source, analyzer: analyzer);
    expectValid(a);
    expect(source.reads.where((r) => r.endsWith('i.png')), isEmpty);
    expect(analyzer.parsed, isEmpty);
    expect(a.warnings, hasLength(2));
    expect(
      a.warnings.every((w) => w.contains('big.toy') && w.contains('too large')),
      isTrue,
    );
    expect(a.graph.blocks['big.toy']!.kind, BlockKind.file);
  });

  test('reads at most `concurrency` files at a time', () async {
    final files = {for (var i = 0; i < 20; i++) 'f$i.toy': _main};
    for (final concurrency in [1, 3, 6]) {
      final source = sourceOf(files);
      final a = await analyzeChangeSet(
        source: source,
        analyzer: ToyAnalyzer(),
        concurrency: concurrency,
      );
      expectValid(a);
      expect(source.maxFilesInFlight, concurrency);
      expect(source.reads, hasLength(40));
    }
    await expectLater(
      analyzeChangeSet(
        source: sourceOf(files),
        analyzer: ToyAnalyzer(),
        concurrency: 0,
      ),
      throwsArgumentError,
    );
  });

  test('buildAnalysis passes warnings through and degrades a failing file', () {
    final a = buildAnalysis(
      info: info,
      files: [
        // A hunk line beyond every span is fine; a removed line without a base
        // line number cannot be attributed and makes attribution throw.
        AnalyzedFile(
          change: const FileChange(
            path: 'bad.toy',
            status: FileStatus.modified,
            hunks: [
              Hunk(
                baseStart: 1,
                baseCount: 1,
                headStart: 1,
                headCount: 0,
                lines: [DiffLine(kind: DiffLineKind.removed, text: 'x')],
              ),
            ],
          ),
          baseText: 'x\n',
          baseSymbols: parseToy('x\n'),
        ),
      ],
      warnings: const ['earlier'],
    );
    expect(a.warnings.first, 'earlier');
    expect(a.warnings.last, startsWith('bad.toy: analysis failed'));
    expect(a.graph.blocks['bad.toy']!.kind, BlockKind.file);
  });
}
