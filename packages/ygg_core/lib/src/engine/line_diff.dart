/// Minimal line diff (Myers, linear-space variant).
library;

import '../model/diff.dart';
import 'text_lines.dart';

/// Myers line diff of [base] and [head] (split with [splitLines]) as hunks
/// with [context] lines of context; hunks whose context would touch or
/// overlap are merged. Identical texts yield no hunks.
///
/// The hunks follow `git diff` conventions: a side with no lines in a hunk
/// has a count of 0 and a start of the line before the hunk (0 at the start
/// of the file). A difference only in the final newline is not a difference.
List<Hunk> diffLines(String base, String head, {int context = 3}) {
  RangeError.checkNotNegative(context, 'context');
  final a = splitLines(base);
  final b = splitLines(head);
  final ids = <String, int>{};
  final myers = _Myers(
    [for (final l in a) ids.putIfAbsent(l, () => ids.length)],
    [for (final l in b) ids.putIfAbsent(l, () => ids.length)],
  )..diff(0, a.length, 0, b.length);

  // The whole file as diff lines.
  final all = <DiffLine>[];
  var i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && !myers.keptA[i]) {
      all.add(DiffLine(kind: DiffLineKind.removed, text: a[i], baseLine: ++i));
    } else if (j < b.length && !myers.keptB[j]) {
      all.add(DiffLine(kind: DiffLineKind.added, text: b[j], headLine: ++j));
    } else {
      all.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: b[j],
          baseLine: ++i,
          headLine: ++j,
        ),
      );
    }
  }

  final hunks = <Hunk>[];
  var k = 0;
  while (k < all.length) {
    if (all[k].kind == DiffLineKind.context) {
      k++;
      continue;
    }
    final start = k - context < 0 ? 0 : k - context;
    var lastChange = k;
    var scan = k + 1;
    while (scan < all.length && scan <= lastChange + 2 * context + 1) {
      if (all[scan].kind != DiffLineKind.context) lastChange = scan;
      scan++;
    }
    final end = lastChange + context + 1 > all.length
        ? all.length
        : lastChange + context + 1;
    hunks.add(_hunkOf(all.sublist(start, end), all, start));
    k = end;
  }
  return hunks;
}

Hunk _hunkOf(List<DiffLine> lines, List<DiffLine> all, int start) {
  var baseCount = 0, headCount = 0;
  int? firstBase, firstHead;
  for (final l in lines) {
    if (l.baseLine != null) {
      baseCount++;
      firstBase ??= l.baseLine;
    }
    if (l.headLine != null) {
      headCount++;
      firstHead ??= l.headLine;
    }
  }
  // For an empty side, git reports the number of the line before the hunk.
  var baseBefore = 0, headBefore = 0;
  for (var p = start - 1; p >= 0 && (baseBefore == 0 || headBefore == 0); p--) {
    if (baseBefore == 0) baseBefore = all[p].baseLine ?? 0;
    if (headBefore == 0) headBefore = all[p].headLine ?? 0;
  }
  return Hunk(
    baseStart: firstBase ?? baseBefore,
    baseCount: baseCount,
    headStart: firstHead ?? headBefore,
    headCount: headCount,
    lines: lines,
  );
}

/// Myers' O((N+M)D) algorithm with the linear-space "middle snake"
/// refinement, marking which lines of each side are part of the common
/// subsequence.
final class _Myers {
  _Myers(this.a, this.b)
    : keptA = List.filled(a.length, false),
      keptB = List.filled(b.length, false);

  final List<int> a;
  final List<int> b;
  final List<bool> keptA;
  final List<bool> keptB;

  void diff(int aLo, int aHi, int bLo, int bHi) {
    while (aLo < aHi && bLo < bHi && a[aLo] == b[bLo]) {
      keptA[aLo++] = true;
      keptB[bLo++] = true;
    }
    while (aLo < aHi && bLo < bHi && a[aHi - 1] == b[bHi - 1]) {
      keptA[--aHi] = true;
      keptB[--bHi] = true;
    }
    // With common ends stripped, a difference of one edit always leaves one
    // side empty, so every split below makes progress.
    if (aLo == aHi || bLo == bHi) return;
    final (x0, y0, x1, y1) = _middleSnake(aLo, aHi, bLo, bHi);
    for (var i = 0; i < x1 - x0; i++) {
      keptA[x0 + i] = true;
      keptB[y0 + i] = true;
    }
    diff(aLo, x0, bLo, y0);
    diff(x1, aHi, y1, bHi);
  }

  /// The middle snake of the optimal path, as absolute start and end points.
  (int, int, int, int) _middleSnake(int aLo, int aHi, int bLo, int bHi) {
    final n = aHi - aLo, m = bHi - bLo;
    final max = (n + m + 1) ~/ 2;
    final off = max + 1;
    final vf = List<int>.filled(2 * max + 3, 0);
    final vb = List<int>.filled(2 * max + 3, 0);
    final delta = n - m;
    final odd = delta.isOdd;
    for (var d = 0; d <= max; d++) {
      for (var k = -d; k <= d; k += 2) {
        var x = (k == -d || (k != d && vf[off + k - 1] < vf[off + k + 1]))
            ? vf[off + k + 1]
            : vf[off + k - 1] + 1;
        var y = x - k;
        final xs = x, ys = y;
        while (x < n && y < m && a[aLo + x] == b[bLo + y]) {
          x++;
          y++;
        }
        vf[off + k] = x;
        final kb = delta - k;
        if (odd && kb >= -(d - 1) && kb <= d - 1 && x + vb[off + kb] >= n) {
          return (aLo + xs, bLo + ys, aLo + x, bLo + y);
        }
      }
      for (var k = -d; k <= d; k += 2) {
        var x = (k == -d || (k != d && vb[off + k - 1] < vb[off + k + 1]))
            ? vb[off + k + 1]
            : vb[off + k - 1] + 1;
        var y = x - k;
        final xs = x, ys = y;
        while (x < n && y < m && a[aHi - 1 - x] == b[bHi - 1 - y]) {
          x++;
          y++;
        }
        vb[off + k] = x;
        final kf = delta - k;
        if (!odd && kf >= -d && kf <= d && x + vf[off + kf] >= n) {
          return (aHi - x, bHi - y, aHi - xs, bHi - ys);
        }
      }
    }
    throw StateError('no middle snake'); // Unreachable for finite inputs.
  }
}
