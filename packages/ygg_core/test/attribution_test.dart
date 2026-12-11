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
