import 'package:ygg_core/model.dart';

import 'code_span.dart';
import 'diff_layout.dart';

/// Everything the diff pane derives from its inputs, computed once per input
/// change rather than per frame.
final class DiffModel {
  DiffModel({
    required this.block,
    required this.rows,
    required List<CallEdge> outgoing,
    required ChangeGraph? graph,
    required List<DraftComment> drafts,
    required List<ReviewComment> comments,
    required bool allowCommentsOutsideHunks,
    bool headOnly = false,
  }) : locator = RowLocator(rows) {
    commentable = [
      for (final r in rows)
        (!headOnly || r.side == DiffSide.head) &&
            r.kind != DiffRowKind.gap &&
            r.line != null &&
            (r.inHunk || allowCommentsOutsideHunks),
    ];
    for (final d in drafts) {
      final row = locator.rowOfAnchor(d.anchor, block.path);
      if (row == null) continue;
      (draftsByRow[row] ??= []).add(d);
      _cover(d.anchor, row, draftCoveredRows);
    }
    for (final t in groupThreads(comments)) {
      final anchor = t.root.anchor;
      final row = anchor == null
          ? null
          : locator.rowOfAnchor(anchor, block.path);
      if (row == null) continue;
      (threadsByRow[row] ??= []).add(t);
      _cover(anchor!, row, threadCoveredRows);
    }
    for (final edge in outgoing) {
      final target = graph?.blocks[edge.to];
      final name = target?.qualifiedName ?? edge.to;
      final tooltip = edge.confidence == EdgeConfidence.ambiguous
          ? '$name (name-only match, may be another definition)'
          : name;
      for (final site in edge.sites) {
        final row = locator.rowOf(site.side, site.line);
        if (row == null) continue;
        (linksByRow[row] ??= []).add(
          CodeLink(
            start: site.column,
            end: site.endColumn,
            edge: edge,
            tooltip: tooltip,
          ),
        );
      }
    }
    rows.forEach(measure);
  }

  void measure(DiffRow r) {
    final width = r.text.contains('\t')
        ? expandTabs(r.text).$1.length
        : r.text.length;
    if (width > maxColumns) maxColumns = width;
    final line = r.baseLine ?? 0;
    final head = r.headLine ?? 0;
    final biggest = line > head ? line : head;
    if (biggest > maxLineNumber) maxLineNumber = biggest;
  }

  final ChangeBlock block;
  final List<DiffRow> rows;
  final RowLocator locator;
  late final List<bool> commentable;
  final Map<int, List<DraftComment>> draftsByRow = {};
  final Map<int, List<ReviewThread>> threadsByRow = {};
  final Map<int, List<CodeLink>> linksByRow = {};

  /// Rows spanned by a multi-line draft, ending at its anchor row.
  final Set<int> draftCoveredRows = {};

  /// Rows spanned by a multi-line comment thread, ending at its anchor row.
  final Set<int> threadCoveredRows = {};

  void _cover(CommentAnchor anchor, int endRow, Set<int> into) {
    final startLine = anchor.startLine;
    if (startLine == null) return;
    final start = locator.rowOf(anchor.startSide ?? anchor.side, startLine);
    if (start == null || start > endRow) return;
    for (var i = start; i <= endRow; i++) {
      into.add(i);
    }
  }

  /// Widest row, in columns after tab expansion.
  int maxColumns = 0;
  int maxLineNumber = 0;

  /// Highlight tokens for [row]: base highlights for removed rows, head
  /// highlights otherwise; empty when unavailable or out of range.
  List<HighlightToken> tokensFor(
    DiffRow row,
    FileHighlights? base,
    FileHighlights? head, {
    DiffSide? column,
  }) {
    final (source, line) = (column ?? row.side) == DiffSide.base
        ? (base, row.baseLine)
        : (head, row.headLine);
    if (source == null || line == null || line < 1 || line > source.length) {
      return const [];
    }
    return source[line - 1];
  }

  /// The comment anchor of the inclusive row range [start]..[end].
  CommentAnchor anchorFor(int start, int end) {
    final first = rows[start];
    final last = rows[end];
    return CommentAnchor(
      path: block.path,
      side: last.side,
      line: last.line!,
      startLine: start == end ? null : first.line,
      startSide: start == end ? null : first.side,
    );
  }

  /// The range from [origin] towards [target], stopping before the first
  /// row that cannot be commented on. Returned as (low, high).
  (int, int) clampRange(int origin, int target) {
    final step = target >= origin ? 1 : -1;
    var last = origin;
    for (
      var i = origin + step;
      step > 0 ? i <= target : i >= target;
      i += step
    ) {
      if (!commentable[i]) break;
      last = i;
    }
    return origin <= last ? (origin, last) : (last, origin);
  }
}
