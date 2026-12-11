import 'dart:math';

import 'package:test/test.dart';
import 'package:ygg_core/diff.dart';
import 'package:ygg_core/model.dart';

String text(List<String> lines) => lines.map((l) => '$l\n').join();

String render(List<Hunk> hunks) => [
  for (final h in hunks) ...[
    '@@ -${h.baseStart},${h.baseCount} +${h.headStart},${h.headCount} @@',
    for (final l in h.lines) '$l',
  ],
].join('\n');

/// Applies [hunks] to [base], checking every line number on the way.
List<String> apply(List<String> base, List<Hunk> hunks) {
  final out = <String>[];
  var next = 1;
  for (final h in hunks) {
    final withBase = h.lines.where((l) => l.baseLine != null);
    final firstBase = withBase.isEmpty ? null : withBase.first.baseLine;
    expect(firstBase, h.baseCount == 0 ? null : h.baseStart);
    while (next < (h.baseCount == 0 ? h.baseStart + 1 : h.baseStart)) {
      out.add(base[next++ - 1]);
    }
    expect(out.length + 1, h.headCount == 0 ? h.headStart + 1 : h.headStart);
    for (final l in h.lines) {
      switch (l.kind) {
        case DiffLineKind.context:
          expect(l.baseLine, next);
          expect(base[next++ - 1], l.text);
          out.add(l.text);
          expect(l.headLine, out.length);
        case DiffLineKind.removed:
          expect(l.baseLine, next);
          expect(base[next++ - 1], l.text);
        case DiffLineKind.added:
          out.add(l.text);
          expect(l.headLine, out.length);
      }
    }
    expect(h.lines.where((l) => l.baseLine != null).length, h.baseCount);
    expect(h.lines.where((l) => l.headLine != null).length, h.headCount);
  }
  while (next <= base.length) {
    out.add(base[next++ - 1]);
  }
  return out;
}

int lcs(List<String> a, List<String> b) {
  final dp = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      dp[i][j] = a[i - 1] == b[j - 1]
          ? dp[i - 1][j - 1] + 1
          : max(dp[i - 1][j], dp[i][j - 1]);
    }
  }
  return dp[a.length][b.length];
}

void main() {
  test('identical and empty texts have no hunks', () {
    expect(diffLines('', ''), isEmpty);
    expect(diffLines('a\nb\n', 'a\nb\n'), isEmpty);
    expect(diffLines('a\r\nb', 'a\nb\n'), isEmpty);
  });

  test('insert in the middle', () {
    expect(
      render(diffLines(text(['a', 'b', 'c']), text(['a', 'x', 'b', 'c']))),
      '@@ -1,3 +1,4 @@\n a\n+x\n b\n c',
    );
  });

  test('delete, with limited context', () {
    final base = text([for (var i = 1; i <= 10; i++) '$i']);
    final head = text([
      for (var i = 1; i <= 10; i++)
        if (i != 6) '$i',
    ]);
    expect(
      render(diffLines(base, head, context: 1)),
      '@@ -5,3 +5,2 @@\n 5\n-6\n 7',
    );
  });

  test('replace', () {
    expect(
      render(diffLines(text(['a', 'b', 'c']), text(['a', 'B', 'c']))),
      '@@ -1,3 +1,3 @@\n a\n-b\n+B\n c',
    );
  });

  test('at the start and the end of the file, zero context', () {
    expect(
      render(diffLines(text(['a', 'b']), text(['x', 'a', 'b']), context: 0)),
      '@@ -0,0 +1,1 @@\n+x',
    );
    expect(
      render(diffLines(text(['a', 'b']), text(['a', 'b', 'y']), context: 0)),
      '@@ -2,0 +3,1 @@\n+y',
    );
    expect(
      render(diffLines(text(['a', 'b']), text(['a']), context: 0)),
      '@@ -2,1 +1,0 @@\n-b',
    );
  });

  test('from and to empty files', () {
    expect(render(diffLines('', 'a\nb\n')), '@@ -0,0 +1,2 @@\n+a\n+b');
    expect(render(diffLines('a\nb\n', '')), '@@ -1,2 +0,0 @@\n-a\n-b');
  });

  test('hunks merge when their context touches', () {
    final base = [for (var i = 1; i <= 20; i++) '$i'];
    List<String> change(Set<int> lines) => [
      for (final l in base) lines.contains(int.parse(l)) ? '$l!' : l,
    ];
    // Changes at 3 and 10: contexts 4..6 and 7..9 touch → one hunk.
    expect(diffLines(text(base), text(change({3, 10}))), hasLength(1));
    // Changes at 3 and 11: line 7 or 8 would separate them → two hunks.
    final two = diffLines(text(base), text(change({3, 11})));
    expect(two, hasLength(2));
    expect((two[0].baseStart, two[0].baseCount), (1, 6));
    expect((two[1].baseStart, two[1].baseCount), (8, 7));
  });

  test('randomised round trip, minimal edit count', () {
    final random = Random(20261211);
    for (var round = 0; round < 400; round++) {
      final alphabet = 1 + random.nextInt(6);
      List<String> gen() => [
        for (var i = random.nextInt(30); i > 0; i--)
          'l${random.nextInt(alphabet)}',
      ];
      final a = gen(), b = gen();
      final context = random.nextInt(4);
      final hunks = diffLines(text(a), text(b), context: context);
      expect(apply(a, hunks), b, reason: 'round $round');
      final edits = hunks
          .expand((h) => h.lines)
          .where((l) => l.kind != DiffLineKind.context)
          .length;
      expect(
        edits,
        a.length + b.length - 2 * lcs(a, b),
        reason: 'round $round',
      );
    }
  });

  test('large inputs', () {
    final base = [for (var i = 0; i < 20000; i++) 'line ${i % 97} $i'];
    final head = [
      for (var i = 0; i < 20000; i++)
        if (i % 50 != 0) i % 333 == 0 ? 'changed $i' : base[i],
    ];
    final hunks = diffLines(text(base), text(head));
    expect(apply(base, hunks), head);
  });
}
