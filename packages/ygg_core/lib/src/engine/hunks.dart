/// Small helpers over parsed hunks.
library;

import '../model/diff.dart';

/// The first line of [hunk] on [side]: the number of its first line there,
/// or, when the hunk has no line on that side, the number of the line that
/// follows the hunk's position.
int firstLineOn(Hunk hunk, DiffSide side) {
  for (final l in hunk.lines) {
    final n = side == DiffSide.base ? l.baseLine : l.headLine;
    if (n != null) return n;
  }
  final start = side == DiffSide.base ? hunk.baseStart : hunk.headStart;
  final count = side == DiffSide.base ? hunk.baseCount : hunk.headCount;
  return count == 0 ? start + 1 : start;
}

/// Added and removed lines of [hunks].
({int additions, int deletions}) countChanges(Iterable<Hunk> hunks) {
  var additions = 0, deletions = 0;
  for (final h in hunks) {
    for (final l in h.lines) {
      if (l.kind == DiffLineKind.added) additions++;
      if (l.kind == DiffLineKind.removed) deletions++;
    }
  }
  return (additions: additions, deletions: deletions);
}

/// The head position of base line [baseLine]: its head line when it survives,
/// otherwise the head line that follows the place where it was removed.
int headPositionOf(int baseLine, List<Hunk> hunks) {
  var delta = 0;
  for (final h in hunks) {
    var nextHead = firstLineOn(h, DiffSide.head);
    var nextBase = firstLineOn(h, DiffSide.base);
    if (baseLine < nextBase) return baseLine + delta;
    for (final l in h.lines) {
      if (l.baseLine == baseLine) return l.headLine ?? nextHead;
      if (l.headLine != null) nextHead = l.headLine! + 1;
      if (l.baseLine != null) nextBase = l.baseLine! + 1;
    }
    delta = nextHead - nextBase;
  }
  return baseLine + delta;
}

/// The alignment of a file's unchanged lines: which head line each base line
/// became.
final class LineAlignment {
  LineAlignment(List<Hunk> hunks) {
    for (final h in hunks) {
      var nextHead = firstLineOn(h, DiffSide.head);
      var nextBase = firstLineOn(h, DiffSide.base);
      _starts.add(nextBase);
      for (final l in h.lines) {
        if (l.baseLine != null) {
          _inHunks[l.baseLine!] = l.headLine;
          nextBase = l.baseLine! + 1;
        }
        if (l.headLine != null) nextHead = l.headLine! + 1;
      }
      _ends.add(nextBase - 1);
      _deltas.add(nextHead - nextBase);
    }
  }

  final List<int> _starts = [];
  final List<int> _ends = [];
  final List<int> _deltas = [];
  final Map<int, int?> _inHunks = {};

  /// The head line of base line [baseLine], or null when it was removed.
  int? headOf(int baseLine) {
    // Last hunk starting at or before the line.
    var lo = 0, hi = _starts.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_starts[mid] <= baseLine) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0) return baseLine;
    final h = lo - 1;
    if (baseLine <= _ends[h]) return _inHunks[baseLine];
    return baseLine + _deltas[h];
  }
}
