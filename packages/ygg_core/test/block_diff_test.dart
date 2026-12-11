import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';
import 'support/toy_language.dart';

/// One row per line: marker, base/head line, text, `H` when in a hunk; gaps as
/// `… n`.
List<String> show(BlockDiff diff) => [
  for (final r in diff.rows)
    r.kind == DiffRowKind.gap
        ? '… ${r.hiddenLines}'
        : '${switch (r.kind) {
                DiffRowKind.added => '+',
                DiffRowKind.removed => '-',
                _ => ' ',
              }}${r.baseLine ?? '-'}/${r.headLine ?? '-'} ${r.text.trim()}'
              '${r.inHunk ? ' H' : ''}',
];

String lines(int from, int to, [String prefix = 'x']) =>
    [for (var i = from; i <= to; i++) '$prefix$i\n'].join();

void main() {
  test('callable: whole function, removals interleaved, inHunk flags', () {
    final base = 'fn f\n  a()\n  b()\n${lines(1, 8, '  s')}end\nfn g\nend\n';
    final head =
        'fn f\n  a()\n  B()\n${lines(1, 7, '  s')}  t()\nend\nfn g\nend\n';
    final a = analyze({'f.toy': (base, head)});
    expect(show(a.diffs['f.toy#f']!), [
      ' 1/1 fn f H',
      ' 2/2 a() H',
      '-3/- b() H',
      '+-/3 B() H',
      ' 4/4 s1 H',
      ' 5/5 s2 H',
      ' 6/6 s3 H',
      ' 7/7 s4',
      ' 8/8 s5 H',
      ' 9/9 s6 H',
      ' 10/10 s7 H',
      '-11/- s8 H',
      '+-/11 t() H',
      ' 12/12 end H',
    ]);
  });

  test('removed callable: its base lines', () {
    final a = analyze({
      'f.toy': ('fn keep\nend\nfn gone\n  g()\nend\n', 'fn keep\nend\n'),
    });
    expect(show(a.diffs['f.toy#gone']!), [
      '-3/- fn gone H',
      '-4/- g() H',
      '-5/- end H',
    ]);
  });

  test('file scope: owned changes with context and gaps', () {
    final base = 'import a\n${lines(1, 12)}fn f\n  q()\nend\nimport z\n';
    final head = 'import b\n${lines(1, 12)}fn f\n  r()\nend\nimport y\n';
    final a = analyze({'f.toy': (base, head)});
    expect(show(a.diffs['f.toy#']!), [
      '-1/- import a H',
      '+-/1 import b H',
      ' 2/2 x1 H',
      ' 3/3 x2 H',
      ' 4/4 x3 H',
      '… 11',
      ' 16/16 end H',
      '-17/- import z H',
      '+-/17 import y H',
    ]);
    // The function's change is a separate block and not shown here; the
    // context rows within three rows of the owned change are.
    expect(show(a.diffs['f.toy#f']!), [
      ' 14/14 fn f H',
      '-15/- q() H',
      '+-/15 r() H',
      ' 16/16 end H',
    ]);
  });

  test('container: class-level change with context', () {
    final a = analyze({
      'f.toy': (
        'class C\n  const A\n${lines(1, 8, '  y')}  fn m\n  end\nend\n',
        'class C\n  const B\n${lines(1, 8, '  y')}  fn m\n  end\nend\n',
      ),
    });
    expect(show(a.diffs['f.toy#C']!), [
      ' 1/1 class C H',
      '-2/- const A H',
      '+-/2 const B H',
      ' 3/3 y1 H',
      ' 4/4 y2 H',
      ' 5/5 y3 H',
    ]);
  });

  test('file block: hunks with gaps', () {
    final base = lines(1, 20);
    final head = base.replaceFirst('x2\n', 'X2\n').replaceFirst('x18\n', '');
    final a = analyze({'notes.txt': (base, head)});
    expect(show(a.diffs['notes.txt']!), [
      ' 1/1 x1 H',
      '-2/- x2 H',
      '+-/2 X2 H',
      ' 3/3 x3 H',
      ' 4/4 x4 H',
      ' 5/5 x5 H',
      '… 9',
      ' 15/15 x15 H',
      ' 16/16 x16 H',
      ' 17/17 x17 H',
      '-18/- x18 H',
      ' 19/18 x19 H',
      ' 20/19 x20 H',
    ]);
  });

  test('missing or disagreeing head text degrades to hunk rows', () {
    final base = 'fn f\n  a()\n${lines(1, 10, '  s')}  b()\nend\n';
    final head = 'fn f\n  A()\n${lines(1, 10, '  s')}  B()\nend\n';
    final expected = [
      ' 1/1 fn f H',
      '-2/- a() H',
      '+-/2 A() H',
      ' 3/3 s1 H',
      ' 4/4 s2 H',
      ' 5/5 s3 H',
      '… 4',
      ' 10/10 s8 H',
      ' 11/11 s9 H',
      ' 12/12 s10 H',
      '-13/- b() H',
      '+-/13 B() H',
      ' 14/14 end H',
    ];
    for (final headText in [
      null,
      'something else\n',
      head.replaceFirst('A()', 'Z()'),
    ]) {
      final analysis = buildAnalysis(
        info: info,
        files: [
          AnalyzedFile(
            change: changeOf('f.toy', base, head),
            baseText: base,
            headText: headText,
            baseSymbols: parseToy(base),
            headSymbols: parseToy(head),
          ),
        ],
      );
      expectValid(analysis);
      expect(show(analysis.diffs['f.toy#f']!), expected, reason: headText);
    }
  });

  test('fingerprint: stable under shifts, sensitive to content', () {
    const f = 'fn f\n  a()\nend\n';
    String fp(String base, String head) =>
        analyze({'f.toy': (base, head)}).diffs['f.toy#f']!.fingerprint;
    final original = fp(f, f.replaceFirst('a()', 'b()'));
    final shifted = fp(
      'fn g\nend\n$f',
      'fn g\n  new()\n  lines()\nend\n${f.replaceFirst('a()', 'b()')}',
    );
    expect(shifted, original);
    expect(fp(f, f.replaceFirst('a()', 'c()')), isNot(original));
    expect(original, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('fingerprint is 64-bit FNV-1a over kind and text', () {
    expect(fingerprintRows(const []), 'cbf29ce484222325');
    expect(
      fingerprintRows(const [
        DiffRow(kind: DiffRowKind.context, text: 'ignored', headLine: 1),
        DiffRow(kind: DiffRowKind.added, text: 'a', headLine: 2),
        DiffRow(kind: DiffRowKind.removed, text: 'äb', baseLine: 9),
      ]),
      '09c6e07b0940a74b',
    );
  });
}
