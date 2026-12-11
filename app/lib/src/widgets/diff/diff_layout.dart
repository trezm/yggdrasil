/// Pure layout logic of the diff pane: which rows are shown, which runs of
/// unchanged lines are collapsed, and where comments attach.
library;

import 'package:ygg_core/model.dart';

/// One entry of the diff pane's list.
sealed class DiffItem {
  const DiffItem();
}

/// A diff row (including gap rows), by index into [BlockDiff.rows].
final class RowItem extends DiffItem {
  const RowItem(this.row);
  final int row;
}

/// A collapsed run of unchanged rows `[start, end)`.
final class CollapsedItem extends DiffItem {
  const CollapsedItem(this.start, this.end);
  final int start;
  final int end;
  int get count => end - start;
}

/// Threads, drafts and/or the composer shown below row [row].
final class AttachmentItem extends DiffItem {
  const AttachmentItem(this.row);
  final int row;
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

/// Builds the list items for [rows]: rows, collapsed runs (unless their start
/// is in [expandedRuns]) and attachment items after each row in [attached].
List<DiffItem> layoutDiff(
  List<DiffRow> rows, {
  required Set<int> pinned,
  required Set<int> attached,
  required Set<int> expandedRuns,
}) {
  final hidden = {
    for (final r in collapsibleRuns(rows, pinned))
      if (!expandedRuns.contains(r.$1)) r.$1: r.$2,
  };
  final items = <DiffItem>[];
  var i = 0;
  while (i < rows.length) {
    final end = hidden[i];
    if (end != null) {
      items.add(CollapsedItem(i, end));
      i = end;
      continue;
    }
    items.add(RowItem(i));
    if (attached.contains(i)) items.add(AttachmentItem(i));
    i++;
  }
  return items;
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
