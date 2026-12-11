import 'dart:math';

import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';
import 'support/toy_language.dart';

/// `id kind changeType +a -d` per block.
List<String> summary(ReviewAnalysis a) => [
  for (final b in blocksOf(a))
    '${b.id} ${b.kind.name} ${b.changeType.name} +${b.additions} -${b.deletions}',
];

void main() {
  test('nested callables fold into the outermost', () {
    final a = analyze({
      'f.toy': (
        src('''
fn outer
  fn inner
    a()
  end
end
'''),
        src('''
fn outer
  fn inner
    b()
  end
end
'''),
      ),
    });
    expect(summary(a), ['f.toy#outer callable modified +1 -1']);
    final block = a.graph.blocks['f.toy#outer']!;
    expect(block.headSpan, const LineSpan(1, 5));
    expect(block.baseSpan, const LineSpan(1, 5));
    expect(block.symbolKind, SymbolKind.function);
  });

  test('method change vs class-level change', () {
    final a = analyze({
      'f.toy': (
        src('''
class Server
  const LIMIT
  fn handle
    x()
  end
end
'''),
        src('''
class Server
  const MAX
  fn handle
    y()
  end
end
'''),
      ),
    });
    expect(summary(a), [
      'f.toy#Server container modified +1 -1',
      'f.toy#Server.handle callable modified +1 -1',
    ]);
    final method = a.graph.blocks['f.toy#Server.handle']!;
    expect(method.scope, ['Server']);
    expect(method.name, 'handle');
    expect(method.language, 'toy');
  });

  test('lines outside definitions go to file scope', () {
    final a = analyze({
      'dir/f.toy': (
        src('''
import a
fn f
end
'''),
        src('''
import b
fn f
end
'''),
      ),
    });
    expect(summary(a), ['dir/f.toy# fileScope modified +1 -1']);
    final b = a.graph.blocks['dir/f.toy#']!;
    expect(
      (b.name, b.qualifiedName, b.symbolKind),
      ('f.toy', 'dir/f.toy', null),
    );
    expect((b.headSpan, b.baseSpan), (null, null));
  });

  test('pure deletion inside a function', () {
    final a = analyze({
      'f.toy': (
        src('''
fn f
  a()
  b()
end
'''),
        src('''
fn f
  a()
end
'''),
      ),
    });
    expect(summary(a), ['f.toy#f callable modified +0 -1']);
  });

  test('a doc-comment-only change belongs to the definition', () {
    final a = analyze({
      'f.toy': (
        src('''
fn g
end
# Does f.
fn f
end
'''),
        src('''
fn g
end
# Does f, better.
fn f
end
'''),
      ),
    });
    expect(summary(a), ['f.toy#f callable modified +1 -1']);
    expect(a.graph.blocks['f.toy#f']!.headSpan, const LineSpan(3, 5));
  });

  test('a removed function becomes a removed block', () {
    final a = analyze({
      'f.toy': (
        src('''
fn keep
end
fn gone
  x()
end
'''),
        src('''
fn keep
end
'''),
      ),
    });
    expect(summary(a), ['f.toy#gone callable removed +0 -3']);
    final b = a.graph.blocks['f.toy#gone']!;
    expect((b.headSpan, b.baseSpan), (null, const LineSpan(3, 5)));
  });

  test('a renamed function is removed + added', () {
    final a = analyze({
      'f.toy': (
        src('''
fn before
  x()
end
'''),
        src('''
fn after
  x()
end
'''),
      ),
    });
    expect(summary(a), [
      'f.toy#before callable removed +0 -1',
      'f.toy#after callable added +1 -0',
    ]);
  });

  test('definitions nested in a callable take no part in pairing', () {
    // `helper` moves from the top level into `outer`: at head it can own no
    // line, so the base `helper` is removed and its lines go to `outer`.
    final a = analyze({
      'f.toy': (
        src('''
fn outer
  a()
end
fn helper
  h()
end
'''),
        src('''
fn outer
  a()
  fn helper
    h()
  end
end
'''),
      ),
    });
    expect(blocksOf(a).map((b) => '${b.id} ${b.changeType.name}'), [
      'f.toy#outer modified',
      'f.toy#helper removed',
    ]);
    expect(a.graph.blocks['f.toy#helper']!.headSpan, isNull);
  });

  test('ordinals ignore definitions nested in a callable', () {
    // The nested `dup` does not count, so the top-level one is ordinal 0.
    final a = analyze({
      'f.toy': (
        src('''
fn outer
  fn dup
  end
end
fn dup
  a()
end
'''),
        src('''
fn outer
  fn dup
  end
end
fn dup
  b()
end
'''),
      ),
    });
    expect(blocksOf(a).map((b) => b.id), ['f.toy#dup']);
  });

  test('the pairing key keeps the exact container kind', () {
    // A struct added above an existing impl of the same name.
    final a = analyze({
      'f.toy': (
        'impl Foo\n  fn m\n  end\nend\n',
        'class Foo\nend\nimpl Foo\n  fn m\n  end\nend\n',
      ),
    });
    expect(summary(a), ['f.toy#Foo container added +2 -0']);
    expect(a.graph.blocks['f.toy#Foo']!.symbolKind, SymbolKind.type);
  });

  test('overloads pair by content, not by order', () {
    // TypeScript-like: a new overload is inserted before the existing ones;
    // the implementation must keep its implementation counterpart.
    final a = analyze({
      'f.ts.toy': (
        src('''
fn f
  sig_string
end
fn f
  sig_number
end
fn f
  impl1
  impl2
  impl3
end
'''),
        src('''
fn f
  sig_boolean
end
fn f
  sig_string
end
fn f
  sig_number
end
fn f
  impl1
  IMPL2
  impl3
end
'''),
      ),
    });
    final impl = blocksOf(
      a,
    ).singleWhere((b) => b.headSpan == const LineSpan(10, 14));
    expect(impl.changeType, ChangeType.modified);
    expect(impl.baseSpan, const LineSpan(7, 11));
    expect((impl.additions, impl.deletions), (1, 1));
    final added = blocksOf(a).where((b) => b.changeType == ChangeType.added);
    expect(added.single.headSpan!.end, lessThan(10));
    expect(
      blocksOf(a).where((b) => b.changeType == ChangeType.removed),
      isEmpty,
    );
  });

  test('a same-named definition inserted first comes out as added', () {
    final a = analyze({
      'f.toy': (
        src('''
impl Foo
  const A
end
impl Foo
  const B
  const C
end
'''),
        src('''
impl Foo
  const N
end
impl Foo
  const A
end
impl Foo
  const B
  const X
end
'''),
      ),
    });
    final edited = blocksOf(
      a,
    ).singleWhere((b) => b.headSpan == const LineSpan(7, 10));
    expect(edited.changeType, ChangeType.modified);
    expect(edited.baseSpan, const LineSpan(4, 7));
    expect((edited.additions, edited.deletions), (1, 1));
    final first = blocksOf(
      a,
    ).singleWhere((b) => b.headSpan == const LineSpan(1, 3));
    expect(first.changeType, ChangeType.added);
    expect(
      blocksOf(a).where((b) => b.changeType == ChangeType.removed),
      isEmpty,
    );
  });

  test('top-level declarations own their lines as container blocks', () {
    final a = analyze({
      'f.toy': (
        'const LIMIT\nclass C\n  const INNER\nend\n',
        'const MAX\nclass C\n  const OTHER\nend\n',
      ),
    });
    expect(summary(a), [
      'f.toy#LIMIT container removed +0 -1',
      'f.toy#MAX container added +1 -0',
      'f.toy#C container modified +1 -1',
    ]);
    expect(a.graph.blocks['f.toy#MAX']!.symbolKind, SymbolKind.constant);
    expect(a.forest.declarations.map((n) => n.blockId), [
      'f.toy#LIMIT',
      'f.toy#MAX',
      'f.toy#C',
    ]);
  });

  test('declarations inside a callable belong to the callable', () {
    final a = analyze({
      'f.toy': ('fn f\n  const A\nend\n', 'fn f\n  const B\nend\n'),
    });
    expect(summary(a), ['f.toy#f callable modified +1 -1']);
  });

  test('test code is marked by path and by an enclosing tests module', () {
    final a = analyze({
      'tests/api.toy': ('fn t\nend\n', 'fn t\n  x()\nend\n'),
      'src/lib.toy': (
        'fn f\nend\nmod tests\n  fn t\n  end\nend\n',
        'fn f\n  y()\nend\nmod tests\n  use x\n  fn t\n    z()\n  end\nend\n',
      ),
      'README.md': ('a\n', 'b\n'),
      'pkg/x_test.go': ('a\n', 'b\n'),
    });
    expect(
      {for (final b in blocksOf(a)) b.id: b.isTest},
      {
        'tests/api.toy#t': true,
        'src/lib.toy#f': false,
        'src/lib.toy#tests': true,
        'src/lib.toy#tests.t': true,
        'README.md': false,
        'pkg/x_test.go': true,
      },
    );
  });

  test('test paths', () {
    for (final p in [
      'tests/a.rs',
      'src/test/java/A.java',
      'web/__tests__/a.js',
      'spec/a_spec.rb',
      'benches/b.rs',
      'pkg/integration-test/a.go',
      'pkg/e2e_test/a.go',
      'x_test.go',
      'test_x.py',
      'x_test.py',
      'a/x.test.ts',
      'a/x.spec.js',
      'lib/x_test.dart',
      'conftest.py',
      'src/FooTest.java',
      // The wider lists: benchmarks, examples, mocks, helpers.
      'src/testing/a.go',
      'internal/testdata/x.go',
      'pkg/testutil/a.go',
      'pkg/testutils/a.go',
      'tests/fixtures/a.py',
      'src/mocks/a.ts',
      'src/__mocks__/a.ts',
      'e2e/a.ts',
      'bench/libs.ts',
      'benchmark/a.js',
      'benchmarks/a.py',
      'example/main.go',
      'examples/hello.rs',
      'src/x_tests.rs',
      'src/x_bench.go',
      'src/testing.rs',
      'src/testing_utils.py',
      'src/test_utils.py',
      'src/test_helpers.ts',
    ]) {
      expect(isTestPath(p), isTrue, reason: p);
    }
    for (final p in [
      'src/lib.rs',
      'src/testable.rs',
      'src/benchmarking.go',
      'src/examples.rs',
      'contest.py',
      'latest/a.go',
      'src/attest.dart',
      'protest_x.py',
    ]) {
      expect(isTestPath(p), isFalse, reason: p);
    }
  });

  test('definitions sharing a qualified name get ordinals', () {
    const base = '''
fn dup
  a()
end
fn dup
  b()
end
''';
    final second = analyze({'f.toy': (base, base.replaceFirst('b()', 'c()'))});
    expect(summary(second), ['f.toy#dup~1 callable modified +1 -1']);
    final both = analyze({
      'f.toy': (
        base,
        base.replaceFirst('a()', 'x()').replaceFirst('b()', 'y()'),
      ),
    });
    expect(blocksOf(both).map((b) => b.id), ['f.toy#dup', 'f.toy#dup~1']);
  });

  test('ids cannot collide', () {
    // Head keeps one `dup` (paired with base ordinal 0); the base's second
    // `dup` is removed and keeps its base ordinal. A container and a callable
    // with the same qualified name, and a file whose path looks like a block
    // id of another file, are disambiguated too.
    final a = analyze({
      'f.toy': (
        src('''
fn dup
  a()
end
fn dup
  b()
end
class X
end
fn X
end
impl Foo @Display
  fn fmt
  end
end
impl Foo @Debug
  fn fmt
  end
end
'''),
        src('''
fn dup
  z()
end
class X
  const A
end
fn X
  x()
end
impl Foo @Display
  fn fmt
    d()
  end
end
impl Foo @Debug
  fn fmt
    e()
  end
end
'''),
      ),
      'f.toy#X': ('a\n', 'b\n'),
    });
    final ids = blocksOf(a).map((b) => b.id).toList();
    expect(ids, [
      'f.toy#dup',
      'f.toy#dup~1',
      'f.toy#X',
      'f.toy#X~1',
      'f.toy#Foo.fmt@Display',
      'f.toy#Foo.fmt@Debug',
      'f.toy#X~2',
    ]);
    expect(a.graph.blocks['f.toy#dup~1']!.changeType, ChangeType.removed);
    expect(a.graph.blocks['f.toy#X']!.kind, BlockKind.container);
    expect(a.graph.blocks['f.toy#X~1']!.kind, BlockKind.callable);
    expect(a.graph.blocks['f.toy#Foo.fmt@Debug']!.qualifier, 'Debug');
    expect(a.graph.blocks['f.toy#X~2']!.kind, BlockKind.file);
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('added file', () {
    final a = analyze({
      'new.toy': (
        null,
        src('''
import x
fn f
end
'''),
      ),
    });
    expect(summary(a), [
      'new.toy#f callable added +2 -0',
      'new.toy# fileScope added +1 -0',
    ]);
  });

  test('removed file', () {
    final a = analyze({
      'old.toy': (
        src('''
import x
class C
  fn m
  end
end
'''),
        null,
      ),
    });
    expect(summary(a), [
      'old.toy#C container removed +0 -2',
      'old.toy#C.m callable removed +0 -2',
      'old.toy# fileScope removed +0 -1',
    ]);
    expect(a.files.single.status, FileStatus.removed);
  });

  test('unsupported language, binary and hunk-less files are file blocks', () {
    final a = analyze({'docs/README.md': ('a\n', 'b\nc\n')});
    expect(summary(a), ['docs/README.md file modified +2 -1']);
    final b = a.graph.blocks['docs/README.md']!;
    expect(
      (b.name, b.qualifiedName, b.language),
      ('README.md', 'docs/README.md', null),
    );

    final analysis = buildAnalysis(
      info: info,
      files: [
        const AnalyzedFile(
          change: FileChange(
            path: 'logo.png',
            status: FileStatus.added,
            isBinary: true,
          ),
        ),
        const AnalyzedFile(
          change: FileChange(
            path: 'big.toy',
            status: FileStatus.modified,
            additions: 7,
            deletions: 2,
          ),
        ),
        AnalyzedFile(change: changeOf('x.toy', 'fn a\nend\n', 'fn b\nend\n')),
      ],
    );
    expectValid(analysis);
    expect(summary(analysis), [
      'logo.png file added +0 -0',
      'big.toy file modified +7 -2',
      'x.toy file modified +1 -1',
    ]);
  });

  test('blocks are ordered by file, then position; removed ones in place', () {
    final a = analyze({
      'b.toy': ('x\n', 'y\n'),
      'a.toy': (
        src('''
fn one
  a()
end
fn two
end
fn three
  c()
end
'''),
        src('''
import q
fn one
  b()
end
fn three
  d()
end
'''),
      ),
    });
    expect(blocksOf(a).map((b) => b.id), [
      'b.toy#',
      'a.toy#one',
      'a.toy#two',
      'a.toy#three',
      'a.toy#',
    ]);
  });

  group('blank changed lines', () {
    /// `kind base/head text` per row of the diff of [id].
    List<String> rowsOf(ReviewAnalysis a, String id) => [
      for (final r in a.diffs[id]!.rows)
        '${r.kind.name} ${r.baseLine ?? '-'}/${r.headLine ?? '-'} '
            '${r.text.trim()}${r.inHunk ? ' H' : ''}',
    ];

    const impl = 'impl Server\n  fn a\n    y()\n  end\nend\n';

    test('a separator before an added method belongs to the method', () {
      final head =
          'impl Server\n  fn a\n    y()\n  end\n\n  fn b\n    x()\n  end\nend\n';
      final a = analyze({'f.toy': (impl, head)});
      expect(summary(a), ['f.toy#Server.b callable added +4 -0']);
      expect(rowsOf(a, 'f.toy#Server.b'), [
        'added -/5  H',
        'added -/6 fn b H',
        'added -/7 x() H',
        'added -/8 end H',
      ]);
      final attribution = attributeFile(
        changeOf('f.toy', impl, head),
        baseSymbols: parseToy(impl),
        headSymbols: parseToy(head),
      );
      expect(attribution.ownerOf(DiffSide.head, 5), 'f.toy#Server.b');
      // Unchanged lines of the container have no block.
      expect(attribution.ownerOf(DiffSide.head, 9), isNull);
    });

    test('a separator after an added method belongs to the method', () {
      final head =
          'impl Server\n  fn a\n    y()\n  end\n  fn b\n    x()\n  end\n\nend\n';
      final a = analyze({'f.toy': (impl, head)});
      expect(summary(a), ['f.toy#Server.b callable added +4 -0']);
      expect(rowsOf(a, 'f.toy#Server.b').last, 'added -/8  H');
    });

    test('a hunk of blank lines only keeps the default owner', () {
      final a = analyze({
        'f.toy': ('fn a\nend\nfn b\nend\n', 'fn a\nend\n\n\nfn b\nend\n'),
      });
      expect(summary(a), ['f.toy# fileScope modified +2 -0']);
    });

    test('blank lines around an added top-level constant', () {
      final a = analyze({
        'f.toy': ('fn a\nend\n', 'fn a\nend\n\nconst K\n\nfn c\nend\n'),
      });
      // The first blank line goes to `K` (the next non-blank line), the one
      // after `K` to `c`; no file-scope block.
      expect(summary(a), [
        'f.toy#K container added +2 -0',
        'f.toy#c callable added +3 -0',
      ]);
      expect(rowsOf(a, 'f.toy#c').first, 'added -/5  H');
    });

    test('a removed function takes its separator line', () {
      final a = analyze({
        'f.toy': (
          'fn a\nend\n\nfn b\n  x()\nend\n\nfn c\nend\n',
          'fn a\nend\n\nfn c\nend\n',
        ),
      });
      expect(summary(a), ['f.toy#b callable removed +0 -4']);
      expect(rowsOf(a, 'f.toy#b'), [
        'removed 4/- fn b H',
        'removed 5/- x() H',
        'removed 6/- end H',
        'removed 7/-  H',
      ]);
    });

    test('a removed blank line follows the pairing of its neighbour', () {
      final a = analyze({
        'f.toy': ('fn a\nend\n\n# doc\nfn b\nend\n', 'fn a\nend\nfn b\nend\n'),
      });
      expect(summary(a), ['f.toy#b callable modified +0 -2']);
      expect(rowsOf(a, 'f.toy#b'), [
        'removed 3/-  H',
        'removed 4/- # doc H',
        'context 5/3 fn b H',
        'context 6/4 end H',
      ]);
    });

    test('a blank line next to a class-level change stays with the class', () {
      final a = analyze({
        'f.toy': (
          'class S\n  fn a\n  end\nend\n',
          'class S\n  const L\n\n  fn a\n  end\nend\n',
        ),
      });
      expect(summary(a), ['f.toy#S container modified +2 -0']);
    });

    test('blank lines inside a callable are untouched', () {
      final a = analyze({
        'f.toy': (
          'fn a\n  x()\nend\nfn b\nend\n',
          'fn a\n  x()\n\nend\n\nfn b\nend\n',
        ),
      });
      // Line 3 is inside `a`; line 5 is a blank-only run outside it.
      expect(summary(a), [
        'f.toy#a callable modified +1 -0',
        'f.toy# fileScope modified +1 -0',
      ]);
    });
  });

  test('random programs keep the coverage invariant', () {
    final random = Random(42);
    for (var round = 0; round < 300; round++) {
      final base = randomProgram(random);
      final head = mutate(base, random);
      final second = randomProgram(random);
      analyze({
        'a.toy': (base, head),
        'b.toy': (second, mutate(second, random)),
        'c.toy': (null, second),
        'd.toy': (base, null),
      });
    }
  });

  test('ownerOf maps lines of both sides to blocks', () {
    const base = 'fn f\n  a()\nend\nfn g\n  b()\nend\n';
    const head = 'fn f\n  a2()\nend\nfn g\n  b()\nend\n';
    final attribution = attributeFile(
      changeOf('f.toy', base, head),
      baseSymbols: parseToy(base),
      headSymbols: parseToy(head),
    );
    expect(attribution.ownerOf(DiffSide.head, 2), 'f.toy#f');
    expect(attribution.ownerOf(DiffSide.base, 2), 'f.toy#f');
    expect(attribution.ownerOf(DiffSide.head, 5), isNull);
    expect(attribution.ownerOf(DiffSide.head, 99), isNull);
  });
}

String randomProgram(Random random) {
  const atoms = [
    'fn f',
    'fn g',
    'fn h',
    'class C',
    'class D',
    'impl C @T',
    'mod m',
    'end',
    'end',
    'end',
    '  a()',
    '  self.g()',
    '  C::h()',
    '  const K',
    '# doc',
    'import x',
    '',
  ];
  return [
    for (var i = random.nextInt(40); i > 0; i--)
      atoms[random.nextInt(atoms.length)],
  ].map((l) => '$l\n').join();
}

String mutate(String text, Random random) {
  final lines = [...splitLines(text)];
  for (var i = random.nextInt(6); i > 0; i--) {
    final at = lines.isEmpty ? 0 : random.nextInt(lines.length);
    switch (random.nextInt(3)) {
      case 0 when lines.isNotEmpty:
        lines.removeAt(at);
      case 1:
        lines.insert(at, randomProgram(random).split('\n').first);
      default:
        if (lines.isNotEmpty) lines[at] = '${lines[at]} x';
    }
  }
  return lines.map((l) => '$l\n').join();
}
