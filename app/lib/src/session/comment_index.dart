import 'package:ygg_core/model.dart';

/// A diff row that a comment anchor can refer to.
final class AnchoredRow {
  const AnchoredRow(this.blockId, this.rowIndex, {required this.commentable});

  final String blockId;

  /// Index into the block's [BlockDiff.rows].
  final int rowIndex;

  /// Whether the code host accepts a comment on this row.
  final bool commentable;
}

/// Maps comment anchors to the blocks and rows of one analysis. Built once
/// per analysis.
final class CommentIndex {
  /// With [allowOutsideHunks] every numbered row is commentable (local
  /// reviews); otherwise only rows inside a hunk are (GitHub's rule).
  CommentIndex(
    ReviewAnalysis analysis, {
    required bool allowOutsideHunks,
    bool headOnly = false,
  }) {
    for (final MapEntry(key: blockId, value: diff) in analysis.diffs.entries) {
      final block = analysis.graph.blocks[blockId];
      if (block == null) continue;
      for (var i = 0; i < diff.rows.length; i++) {
        final row = diff.rows[i];
        final line = row.line;
        if (row.kind == DiffRowKind.gap || line == null) continue;
        final slot = AnchoredRow(
          blockId,
          i,
          commentable:
              (!headOnly || row.side == DiffSide.head) &&
              (row.inHunk || allowOutsideHunks),
        );
        final key = _key(block.path, row.side, line);
        final existing = _rows[key];
        // A line shown by several blocks (as context of one, changed in
        // another) belongs to the block that owns the change.
        if (existing == null ||
            (row.kind != DiffRowKind.context && !_changed.contains(key))) {
          _rows[key] = slot;
          if (row.kind != DiffRowKind.context) _changed.add(key);
        }
      }
    }
  }

  final Map<String, AnchoredRow> _rows = {};
  final Set<String> _changed = {};

  static String _key(String path, DiffSide side, int line) =>
      '$path\u0000${side.name}\u0000$line';

  /// The row of the last line of [anchor], or null when it is not shown.
  AnchoredRow? endRow(CommentAnchor anchor) =>
      _rows[_key(anchor.path, anchor.side, anchor.line)];

  /// The row of the first line of [anchor] (the last line for single-line
  /// anchors), or null when it is not shown.
  AnchoredRow? startRow(CommentAnchor anchor) {
    final start = anchor.startLine;
    if (start == null) return endRow(anchor);
    return _rows[_key(anchor.path, anchor.startSide ?? anchor.side, start)];
  }

  /// The block [anchor] belongs to (by its last line), or null.
  String? blockOf(CommentAnchor anchor) => endRow(anchor)?.blockId;

  /// The new-side lines as reviewed, without diff markers. Hunk rows are
  /// available even for files that were too large to load in full.
  String? selectedHeadText(ReviewAnalysis analysis, CommentAnchor anchor) {
    final start = startRow(anchor);
    final end = endRow(anchor);
    if (start == null || end == null || start.blockId != end.blockId) {
      return null;
    }
    final rows = analysis.diffs[end.blockId]!.rows;
    var next = anchor.startLine ?? anchor.line;
    final lines = <String>[];
    for (var i = start.rowIndex; i <= end.rowIndex; i++) {
      final row = rows[i];
      if (row.kind == DiffRowKind.removed) continue;
      if (row.headLine != next) return null;
      lines.add(row.text);
      next++;
    }
    return next == anchor.line + 1 ? lines.join('\n') : null;
  }

  /// Whether a comment on [anchor] can be submitted: both ends are on
  /// commentable rows of the same block, in order.
  bool isPostable(CommentAnchor anchor) {
    final end = endRow(anchor);
    final start = startRow(anchor);
    return end != null &&
        start != null &&
        end.commentable &&
        start.commentable &&
        start.blockId == end.blockId &&
        start.rowIndex <= end.rowIndex;
  }
}
