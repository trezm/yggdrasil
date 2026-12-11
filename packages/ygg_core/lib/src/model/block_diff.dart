/// The rows shown in the diff pane for one block.
library;

import 'diff.dart';

enum DiffRowKind {
  context,
  added,
  removed,

  /// Lines between two rows that are not part of this block's view. Only
  /// produced for blocks whose lines are not contiguous (fileScope, container,
  /// file).
  gap,
}

final class DiffRow {
  const DiffRow({
    required this.kind,
    this.text = '',
    this.baseLine,
    this.headLine,
    this.inHunk = false,
    this.hiddenLines = 0,
  });

  final DiffRowKind kind;
  final String text;

  /// Set for context and removed rows.
  final int? baseLine;

  /// Set for context and added rows.
  final int? headLine;

  /// Whether this row is part of a hunk of the file's diff. Code hosts only
  /// accept line comments on such rows.
  final bool inHunk;

  /// For [DiffRowKind.gap]: how many lines are skipped (0 when unknown).
  final int hiddenLines;

  /// The side a comment on this row attaches to: removed rows are on base,
  /// everything else on head.
  DiffSide get side =>
      kind == DiffRowKind.removed ? DiffSide.base : DiffSide.head;

  /// The line number a comment on this row attaches to on [side].
  int? get line => kind == DiffRowKind.removed ? baseLine : headLine;
}

/// The diff of one block.
///
/// - callable blocks: the WHOLE definition (all its head lines, with its
///   removed lines interleaved in place), so it can be read in full context;
/// - container / fileScope blocks: the changed lines the block owns plus a few
///   lines of context, separated by gap rows;
/// - file blocks: the file's hunks, separated by gap rows.
final class BlockDiff {
  const BlockDiff({
    required this.blockId,
    required this.rows,
    required this.fingerprint,
  });

  final String blockId;
  final List<DiffRow> rows;

  /// Hash of the block's changed rows. Changes iff the block's change changes,
  /// so "viewed" marks can be invalidated when a pull request is updated.
  final String fingerprint;
}
