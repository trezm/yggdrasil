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
  Server.serve()
end
'''),
  src('''
fn main
  Server.serve()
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
        'src/main.toy#main -> src/server.toy#Server.serve resolved',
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

  test('missing patches of added and removed files', () async {
    final source = sourceOf(
      {'new.toy': (null, _main.$2), 'old.toy': (_server.$1, null)},
      dropPatch: {'new.toy', 'old.toy'},
    );
    final a = await analyzeChangeSet(source: source, analyzer: ToyAnalyzer());
    expectValid(a);
    expect(a.files.map((f) => (f.status, f.additions, f.deletions)), [
      (FileStatus.added, 4, 0),
      (FileStatus.removed, 0, 7),
    ]);
    expect(a.graph.blocks.keys, [
      'new.toy#main',
      'old.toy#Server',
      'old.toy#Server.serve',
      'old.toy#Server.handle',
    ]);
    expect(a.texts['new.toy']!.base, isNull);
    expect(a.texts['old.toy']!.head, isNull);
  });

  test('no fallback when a side that exists was not read', () async {
    final change = changeOf('m.toy', _main.$1, _main.$2);
    final source = FakeSource(
      [
        FileChange(
          path: 'm.toy',
          status: FileStatus.modified,
          additions: change.additions,
          deletions: change.deletions,
        ),
      ],
      {'head:m.toy': _main.$2},
    );
    final a = await analyzeChangeSet(source: source, analyzer: ToyAnalyzer());
    expectValid(a);
    expect(a.files.single.hunks, isEmpty);
    expect(a.graph.blocks.keys, ['m.toy']);
    expect(a.graph.blocks['m.toy']!.additions, 1);
  });

  test('an added empty file stays a whole-file block', () async {
    final source = FakeSource(
      [const FileChange(path: 'empty.toy', status: FileStatus.added)],
      {'head:empty.toy': ''},
    );
    final a = await analyzeChangeSet(source: source, analyzer: ToyAnalyzer());
    expectValid(a);
    expect(a.files.single.hunks, isEmpty);
    expect(a.graph.blocks.keys, ['empty.toy']);
    expect(a.diffs['empty.toy']!.rows, isEmpty);
  });

  test('Rust-shaped symbols: the resolution table end to end', () {
    // src/server.rs (head; base has the same definitions, other bodies):
    //  1 impl Server {
    //  2     fn new() -> Self { Server {} }
    //  3     fn run(&self) {
    //  4         self.handle();
    //  5         util::parse();
    //  6         Vec::new();
    //  7         Self::new();
    //  8     }
    //  9     fn handle(&self) {}
    // 10 }
    const serverDefs = [
      SymbolDef(
        name: 'Server',
        kind: SymbolKind.impl,
        span: LineSpan(1, 10),
        nameLine: 1,
      ),
      SymbolDef(
        name: 'new',
        kind: SymbolKind.method,
        span: LineSpan(2, 2),
        nameLine: 2,
        scope: ['Server'],
        qualifiedName: 'Server::new',
      ),
      SymbolDef(
        name: 'run',
        kind: SymbolKind.method,
        span: LineSpan(3, 8),
        nameLine: 3,
        scope: ['Server'],
        qualifiedName: 'Server::run',
      ),
      SymbolDef(
        name: 'handle',
        kind: SymbolKind.method,
        span: LineSpan(9, 9),
        nameLine: 9,
        scope: ['Server'],
        qualifiedName: 'Server::handle',
      ),
    ];
    CallRef ref(
      String name,
      String receiver,
      int line,
      int column, {
      bool viaPath = false,
    }) => CallRef(
      name: name,
      receiver: receiver,
      viaPath: viaPath,
      line: line,
      column: column,
      endColumn: column + name.length,
    );
    final serverBase = [for (var i = 1; i <= 10; i++) 'line $i\n'].join();
    final serverHead = serverBase
        .replaceFirst('line 2\n', 'new\n')
        .replaceFirst('line 4\n', 'calls\n')
        .replaceFirst('line 9\n', 'handle\n');
    const utilBase = 'fn parse() {\n}\n';
    const utilHead = 'fn parse() {\n    x();\n}\n';
    const utilDefs = [
      SymbolDef(
        name: 'parse',
        kind: SymbolKind.function,
        span: LineSpan(1, 3),
        nameLine: 1,
      ),
    ];
    final a = buildAnalysis(
      info: info,
      files: [
        AnalyzedFile(
          change: changeOf('src/server.rs', serverBase, serverHead),
          baseText: serverBase,
          headText: serverHead,
          baseSymbols: const FileSymbols(
            language: 'rust',
            defs: serverDefs,
            calls: [],
          ),
          headSymbols: FileSymbols(
            language: 'rust',
            defs: serverDefs,
            calls: [
              ref('handle', 'self', 4, 13),
              ref('parse', 'util', 5, 14, viaPath: true),
              ref('new', 'Vec', 6, 13, viaPath: true),
              ref('new', 'Self', 7, 14, viaPath: true),
            ],
          ),
        ),
        AnalyzedFile(
          change: changeOf('src/util.rs', utilBase, utilHead),
          baseText: utilBase,
          headText: utilHead,
          baseSymbols: const FileSymbols(
            language: 'rust',
            defs: [
              SymbolDef(
                name: 'parse',
                kind: SymbolKind.function,
                span: LineSpan(1, 2),
                nameLine: 1,
              ),
            ],
            calls: [],
          ),
          headSymbols: const FileSymbols(
            language: 'rust',
            defs: utilDefs,
            calls: [],
          ),
        ),
      ],
    );
    expectValid(a);
    expect(
      a.graph.edges.map(
        (e) =>
            '${e.from} -> ${e.to} ${e.confidence.name} '
            '${e.sites.map((s) => '${s.line}:${s.column}').join(',')}',
      ),
      [
        'src/server.rs#Server::run -> src/server.rs#Server::handle resolved 4:13',
        'src/server.rs#Server::run -> src/util.rs#parse resolved 5:14',
        'src/server.rs#Server::run -> src/server.rs#Server::new resolved 7:14',
      ],
    );
    expect(a.forest.callTrees.map((t) => t.blockId), [
      'src/server.rs#Server::run',
    ]);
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

  test('one warning names the parsed files with syntax errors', () {
    FileSymbols broken(String text) {
      final s = parseToy(text);
      return FileSymbols(
        language: s.language,
        defs: s.defs,
        calls: s.calls,
        bindings: s.bindings,
        hasErrors: true,
      );
    }

    AnalyzedFile file(String path, {bool errors = true, bool parsed = true}) {
      const base = 'fn f\nend\n', head = 'fn f\n  x(\nend\n';
      return AnalyzedFile(
        change: changeOf(path, base, head),
        baseText: base,
        headText: head,
        baseSymbols: parsed ? parseToy(base) : null,
        headSymbols: parsed ? (errors ? broken(head) : parseToy(head)) : null,
      );
    }

    final few = buildAnalysis(
      info: info,
      files: [file('a.toy'), file('b.toy', errors: false), file('c.toy')],
    );
    expectValid(few);
    expect(few.warnings, [
      'Syntax errors in 2 files, results may be incomplete: a.toy, c.toy',
    ]);

    final many = buildAnalysis(
      info: info,
      files: [for (var i = 0; i < 7; i++) file('f$i.toy')],
    );
    expect(many.warnings, [
      'Syntax errors in 7 files, results may be incomplete: '
          'f0.toy, f1.toy, f2.toy, f3.toy, f4.toy and 2 more',
    ]);

    final none = buildAnalysis(
      info: info,
      files: [file('u.toy', parsed: false)],
    );
    expect(none.warnings, isEmpty);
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
