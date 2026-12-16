/// Pure layout logic of the diff pane: which rows are shown, which runs of
/// unchanged lines are collapsed, and where comments attach.
library;

import 'dart:math' as math;

import 'package:ygg_core/ygg_core.dart';

/// One entry of the diff pane's list.
sealed class DiffItem {
  const DiffItem();
}

/// Original block indices stay stable even when surrounding code is shown.
/// Extra rows use the file index offset by the block's row count.
final class RowItem extends DiffItem {
  const RowItem(this.row);
  final int row;
}

/// Old and new cells share one vertical list item. Context uses the same
/// source row in both columns. A missing cell pads an unpaired edit.
final class SplitItem extends DiffItem {
  const SplitItem(this.before, this.after);
  final int? before;
  final int? after;
}

/// Number of rows to reveal per directional click.
const int kExpandLines = 10;

/// Still-hidden rows in `[start, end)`. Edges of the file only offer one
/// direction, towards the beginning or the end of the file.
final class CollapsedItem extends DiffItem {
  const CollapsedItem(
    this.start,
    this.end, {
    this.canExpandUp = true,
    this.canExpandDown = true,
    this.surrounding = false,
  });
  final int start;
  final int end;
  final bool canExpandUp;
  final bool canExpandDown;
  final bool surrounding;
  int get count => end - start;

  CollapsedItem slice(int from, int to) => CollapsedItem(
    from,
    to,
    canExpandUp: canExpandUp,
    canExpandDown: canExpandDown,
    surrounding: surrounding,
  );
}

/// Threads, drafts and/or the composer shown below row [row].
final class AttachmentItem extends DiffItem {
  const AttachmentItem(this.row);
  final int row;
}

/// Reuse the engine's alignment, including deleted lines and line-number
/// shifts. Build this once for the current file, never once per function.
final class DiffContext {
  DiffContext(FileChange file, String? headText)
    : _file = FileRows.build(file, headText, (_, _) => null).rows;

  final List<FileRow> _file;
  late final _positions = {
    for (final (i, entry) in _file.indexed)
      (entry.row.baseLine, entry.row.headLine): i,
  };

  DiffRow rowAt(int fileIndex) => _file[fileIndex].row;

  /// The key is the gap's block index, or 0 / rows.length at the edges.
  /// A missing or mismatched file can leave disjoint hunk segments. Never
  /// bridge those or invent context from an unreviewed local file.
  Map<int, CollapsedItem> gaps(List<DiffRow> rows) {
    final result = <int, CollapsedItem>{};
    if (rows.isEmpty || _file.isEmpty) return result;
    int? position(DiffRow row) {
      final i = _positions[(row.baseLine, row.headLine)];
      if (i == null ||
          _file[i].row.kind != row.kind ||
          _file[i].row.text != row.text) {
        return null;
      }
      return i;
    }

    void gap(int index, int start, int end) {
      if (start >= end) return;
      result[index] = CollapsedItem(
        rows.length + start,
        rows.length + end,
        canExpandDown: index != 0,
        canExpandUp: index != rows.length,
        surrounding: true,
      );
    }

    final first = position(rows.first);
    if (first != null && _file.first.segment == _file[first].segment) {
      gap(0, 0, first);
    }
    for (var i = 1; i + 1 < rows.length; i++) {
      if (rows[i].kind != DiffRowKind.gap) continue;
      final left = position(rows[i - 1]);
      final right = position(rows[i + 1]);
      if (left != null &&
          right != null &&
          _file[left].segment == _file[right].segment) {
        gap(i, left + 1, right);
      }
    }
    final last = position(rows.last);
    if (last != null && _file.last.segment == _file[last].segment) {
      gap(rows.length, last + 1, _file.length);
    }
    return result;
  }
}

/// Runs of more than this many consecutive context rows are collapsed.
const int kCollapseThreshold = 12;

/// Context rows always kept next to a changed or commented row.
const int kKeptContext = 3;

/// The hidden part `[start, end)` of every collapsible run of context rows.
///
/// A run is a maximal sequence of context rows that are not in [pinned]
/// (rows with threads, drafts or an open composer). Runs longer than
/// [kCollapseThreshold] hide everything except [kKeptContext] rows next to
/// the neighbouring rows, and except the first [kKeptContext] rows of the
/// block so a definition's signature stays visible.
List<(int, int)> collapsibleRuns(List<DiffRow> rows, Set<int> pinned) {
  final runs = <(int, int)>[];
  var i = 0;
  while (i < rows.length) {
    if (rows[i].kind != DiffRowKind.context || pinned.contains(i)) {
      i++;
      continue;
    }
    final start = i;
    while (i < rows.length &&
        rows[i].kind == DiffRowKind.context &&
        !pinned.contains(i)) {
      i++;
    }
    final end = i;
    if (end - start <= kCollapseThreshold) continue;
    final hideFrom = start + kKeptContext;
    final hideTo = end < rows.length ? end - kKeptContext : end;
    if (hideTo - hideFrom >= 2) runs.add((hideFrom, hideTo));
  }
  return runs;
}

/// Build the list using the original row indices. [expandedRuns] holds
/// sorted half-open ranges, so a comment splitting a run cannot hide code
/// the reviewer already revealed.
List<DiffItem> layoutDiff(
  List<DiffRow> rows, {
  required Set<int> pinned,
  required Set<int> attached,
  required List<(int, int)> expandedRuns,
  Map<int, CollapsedItem> gaps = const {},
}) {
  final hidden = {
    for (final r in collapsibleRuns(rows, pinned))
      r.$1: CollapsedItem(r.$1, r.$2),
  };
  final items = <DiffItem>[];
  void append(CollapsedItem run) {
    var next = run.start;
    for (final (start, end) in expandedRuns) {
      if (end <= next) continue;
      if (start >= run.end) break;
      if (start > next) items.add(run.slice(next, start));
      next = math.max(start, next);
      while (next < end && next < run.end) {
        items.add(RowItem(next++));
      }
    }
    if (next < run.end) items.add(run.slice(next, run.end));
  }

  if (gaps[0] case final top?) append(top);
  var i = 0;
  while (i < rows.length) {
    if (hidden[i] case final run?) {
      append(run);
      i = run.end;
      continue;
    }
    if (gaps[i] case final gap? when i > 0) {
      append(gap);
      i++;
      continue;
    }
    items.add(RowItem(i));
    if (attached.contains(i)) items.add(AttachmentItem(i));
    i++;
  }
  if (gaps[rows.length] case final bottom? when rows.isNotEmpty) append(bottom);
  return items;
}

/// Pair each run of edits in source order, keeping annotations under the
/// correct pair. A fold or gap always spans the full width of the pane.
List<DiffItem> splitDiff(List<DiffItem> items, DiffRow Function(int) rowAt) {
  final result = <DiffItem>[];
  final before = <int>[], after = <int>[];
  final attached = <int>{};
  void flush() {
    if (before.isEmpty && after.isEmpty) return;
    for (var i = 0; i < math.max(before.length, after.length); i++) {
      final left = i < before.length ? before[i] : null;
      final right = i < after.length ? after[i] : null;
      result.add(SplitItem(left, right));
      if (left != null && attached.contains(left)) {
        result.add(AttachmentItem(left));
      }
      if (right != null && attached.contains(right)) {
        result.add(AttachmentItem(right));
      }
    }
    before.clear();
    after.clear();
    attached.clear();
  }

  for (final item in items) {
    if (item is RowItem) {
      final kind = rowAt(item.row).kind;
      if (kind == DiffRowKind.added || kind == DiffRowKind.removed) {
        (kind == DiffRowKind.removed ? before : after).add(item.row);
        continue;
      }
      flush();
      result.add(
        kind == DiffRowKind.gap ? item : SplitItem(item.row, item.row),
      );
    } else if (item is AttachmentItem &&
        (before.isNotEmpty || after.isNotEmpty)) {
      attached.add(item.row);
    } else {
      flush();
      result.add(item);
    }
  }
  flush();
  return result;
}

/// Finds the row a comment anchor refers to.
final class RowLocator {
  /// Indexes [rows]: removed rows by base line, added rows by head line,
  /// context rows by both.
  RowLocator(List<DiffRow> rows) {
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (r.kind == DiffRowKind.gap) continue;
      if (r.baseLine case final b? when r.kind != DiffRowKind.added) {
        _base[b] ??= i;
      }
      if (r.headLine case final h? when r.kind != DiffRowKind.removed) {
        _head[h] ??= i;
      }
    }
  }

  final Map<int, int> _base = {};
  final Map<int, int> _head = {};

  /// The row index of [line] on [side], or null.
  int? rowOf(DiffSide side, int line) =>
      side == DiffSide.base ? _base[line] : _head[line];

  /// The row of the LAST line of [anchor] if it belongs to [path].
  int? rowOfAnchor(CommentAnchor anchor, String path) =>
      anchor.path == path ? rowOf(anchor.side, anchor.line) : null;
}

/// A review thread: a root comment and its replies, oldest first.
final class ReviewThread {
  const ReviewThread(this.root, this.replies);

  final ReviewComment root;
  final List<ReviewComment> replies;

  /// Root followed by replies.
  List<ReviewComment> get comments => [root, ...replies];
}

int _byTime(ReviewComment a, ReviewComment b) {
  final t = a.createdAt.compareTo(b.createdAt);
  return t != 0 ? t : a.id.compareTo(b.id);
}

/// Groups [comments] into threads via [ReviewComment.inReplyToId]. Threads
/// and replies are ordered oldest first; replies whose root is missing are
/// dropped.
List<ReviewThread> groupThreads(List<ReviewComment> comments) {
  final replies = <int, List<ReviewComment>>{};
  final roots = <ReviewComment>[];
  for (final c in comments) {
    if (c.inReplyToId case final parent?) {
      (replies[parent] ??= []).add(c);
    } else {
      roots.add(c);
    }
  }
  roots.sort(_byTime);
  return [
    for (final r in roots)
      ReviewThread(
        r,
        (replies[r.id] ?? const <ReviewComment>[]).toList()..sort(_byTime),
      ),
  ];
}

/// "Lines 12–15" for a multi-line anchor, with the side when it is base;
/// null for single-line anchors.
String? rangeLabel(CommentAnchor anchor) {
  final start = anchor.startLine;
  if (start == null) return null;
  String at(int line, DiffSide side) =>
      side == DiffSide.base ? '$line (old)' : '$line';
  final startSide = anchor.startSide ?? anchor.side;
  if (startSide == anchor.side) {
    final suffix = anchor.side == DiffSide.base ? ' (old)' : '';
    return 'Lines $start–${anchor.line}$suffix';
  }
  return 'Lines ${at(start, startSide)} – ${at(anchor.line, anchor.side)}';
}
