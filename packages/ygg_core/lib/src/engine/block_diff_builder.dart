/// The rows of each block's diff (design §1.4).
library;

import 'dart:convert';

import '../model/block_diff.dart';
import '../model/change_graph.dart';
import '../model/diff.dart';
import 'attribution.dart';
import 'hunks.dart';
import 'text_lines.dart';

/// Lines of context shown around the changes of container and file-scope
/// blocks.
const blockContextLines = 3;

/// One row of a file's aligned row sequence.
final class FileRow {
  const FileRow({
    required this.row,
    required this.headBefore,
    required this.segment,
    this.owner,
  });

  final DiffRow row;

  /// Block id owning the row, for added and removed rows.
  final String? owner;

  /// Number of head lines that come before this row.
  final int headBefore;

  /// Rows are adjacent in the file only when they are consecutive and in the
  /// same segment. A complete sequence is one segment; without usable head
  /// text each hunk is its own segment.
  final int segment;
}

/// The aligned rows of one file: every head line (with removed lines
/// interleaved) when the head text agrees with the hunks, otherwise just the
/// hunk rows.
final class FileRows {
  FileRows._(this.rows);

  /// Builds the rows of [change] from its hunks and [headText], with owners
  /// from [ownerOf].
  factory FileRows.build(
    FileChange change,
    String? headText,
    BlockOwner ownerOf,
  ) {
    if (headText != null) {
      final rows = _build(change, splitLines(headText), ownerOf);
      if (rows != null) return FileRows._(rows);
    }
    return FileRows._(_build(change, null, ownerOf)!);
  }

  final List<FileRow> rows;

  /// Indices of the rows with a head line, in order (so by head line).
  late final List<int> _headRows = [
    for (var i = 0; i < rows.length; i++)
      if (rows[i].row.headLine != null) i,
  ];

  /// Indices of the rows with a base line, in order (so by base line).
  late final List<int> _baseRows = [
    for (var i = 0; i < rows.length; i++)
      if (rows[i].row.baseLine != null) i,
  ];

  /// Indices of the owned rows, in order, per owning block id.
  late final Map<String, List<int>> _owned = () {
    final owned = <String, List<int>>{};
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].owner case final owner?) (owned[owner] ??= []).add(i);
    }
    return owned;
  }();

  /// Indices of the rows whose line on [side] is inside [span], in order.
  Iterable<int> _inSpan(DiffSide side, LineSpan span) sync* {
    final index = side == DiffSide.head ? _headRows : _baseRows;
    int lineAt(int k) => side == DiffSide.head
        ? rows[index[k]].row.headLine!
        : rows[index[k]].row.baseLine!;
    var lo = 0, hi = index.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (lineAt(mid) < span.start) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var k = lo; k < index.length && lineAt(k) <= span.end; k++) {
      yield index[k];
    }
  }

  /// The rows, or null when [head] is given and disagrees with the hunks.
  static List<FileRow>? _build(
    FileChange change,
    List<String>? head,
    BlockOwner ownerOf,
  ) {
    final rows = <FileRow>[];
    var nextHead = 1, nextBase = 1;
    void context(int headLine, int baseLine, int segment) => rows.add(
      FileRow(
        row: DiffRow(
          kind: DiffRowKind.context,
          text: head![headLine - 1],
          baseLine: baseLine,
          headLine: headLine,
        ),
        headBefore: headLine - 1,
        segment: segment,
      ),
    );
    for (var h = 0; h < change.hunks.length; h++) {
      final hunk = change.hunks[h];
      final segment = head == null ? h : 0;
      final firstHead = firstLineOn(hunk, DiffSide.head);
      final firstBase = firstLineOn(hunk, DiffSide.base);
      if (head != null) {
        if (firstHead - nextHead != firstBase - nextBase ||
            firstHead < nextHead ||
            firstHead - 1 > head.length) {
          return null;
        }
        for (var l = nextHead; l < firstHead; l++) {
          context(l, nextBase + (l - nextHead), segment);
        }
      }
      var cursor = firstHead;
      nextBase = firstBase;
      for (final line in hunk.lines) {
        final hl = line.headLine;
        if (head != null &&
            hl != null &&
            (hl < 1 || hl > head.length || head[hl - 1] != line.text)) {
          return null;
        }
        final kind = switch (line.kind) {
          DiffLineKind.context => DiffRowKind.context,
          DiffLineKind.added => DiffRowKind.added,
          DiffLineKind.removed => DiffRowKind.removed,
        };
        rows.add(
          FileRow(
            row: DiffRow(
              kind: kind,
              text: line.text,
              baseLine: line.baseLine,
              headLine: hl,
              inHunk: true,
            ),
            owner: switch ((line.kind, hl, line.baseLine)) {
              (DiffLineKind.added, final int n, _) => ownerOf(DiffSide.head, n),
              (DiffLineKind.removed, _, final int n) => ownerOf(
                DiffSide.base,
                n,
              ),
              _ => null,
            },
            headBefore: hl == null ? cursor - 1 : hl - 1,
            segment: segment,
          ),
        );
        if (hl != null) cursor = hl + 1;
        if (line.baseLine != null) nextBase = line.baseLine! + 1;
      }
      nextHead = cursor;
    }
    if (head != null) {
      for (var l = nextHead; l <= head.length; l++) {
        context(l, nextBase + (l - nextHead), 0);
      }
    }
    return rows;
  }
}

/// The diff of [block] from the rows of its file.
BlockDiff buildBlockDiff(ChangeBlock block, FileRows file) {
  final rows = file.rows;
  final selected = <int>[];
  switch (block.kind) {
    case BlockKind.callable:
      final head = block.headSpan;
      if (head != null) {
        selected
          ..addAll(file._inSpan(DiffSide.head, head))
          ..addAll([
            for (final i in file._owned[block.id] ?? const <int>[])
              if (rows[i].row.kind == DiffRowKind.removed) i,
          ])
          ..sort();
      } else {
        // Added rows have no base line, so this is removed and context
        // rows inside the base span.
        selected.addAll(file._inSpan(DiffSide.base, block.baseSpan!));
      }
    case BlockKind.container || BlockKind.fileScope:
      final take = <int>{};
      for (final i in file._owned[block.id] ?? const <int>[]) {
        take.add(i);
        for (var d = 1; d <= blockContextLines; d++) {
          for (final j in [i - d, i + d]) {
            if (j >= 0 &&
                j < rows.length &&
                rows[j].segment == rows[i].segment &&
                rows[j].row.kind == DiffRowKind.context) {
              take.add(j);
            }
          }
        }
      }
      selected.addAll(take.toList()..sort());
    case BlockKind.file:
      for (var i = 0; i < rows.length; i++) {
        if (rows[i].row.inHunk) selected.add(i);
      }
  }

  final out = <DiffRow>[];
  for (var k = 0; k < selected.length; k++) {
    final i = selected[k];
    if (k > 0) {
      final p = selected[k - 1];
      if (i != p + 1 || rows[i].segment != rows[p].segment) {
        final prev = rows[p];
        final hidden =
            rows[i].headBefore -
            prev.headBefore -
            (prev.row.headLine != null ? 1 : 0);
        out.add(
          DiffRow(kind: DiffRowKind.gap, hiddenLines: hidden < 0 ? 0 : hidden),
        );
      }
    }
    out.add(rows[i].row);
  }
  return BlockDiff(
    blockId: block.id,
    rows: out,
    fingerprint: fingerprintRows(out),
  );
}

/// A 64-bit FNV-1a hash (16 hex digits) of the added and removed rows of
/// [rows]: their kind and text, in order. Line numbers do not take part, so
/// the hash survives edits elsewhere in the file.
String fingerprintRows(Iterable<DiffRow> rows) {
  final hash = _Fnv1a64();
  for (final r in rows) {
    if (r.kind != DiffRowKind.added && r.kind != DiffRowKind.removed) continue;
    hash
      ..add(r.kind == DiffRowKind.added ? 0x2b : 0x2d)
      ..addAll(utf8.encode(r.text))
      ..add(0x0a);
  }
  return hash.hex;
}

/// 64-bit FNV-1a in two 32-bit halves, so it gives the same result on every
/// platform (JavaScript numbers cannot hold 64-bit products).
final class _Fnv1a64 {
  static const _two32 = 0x100000000;

  int _hi = 0xcbf29ce4;
  int _lo = 0x84222325;

  void add(int byte) {
    _lo ^= byte;
    // Multiply by the prime 2^40 + 0x1b3, modulo 2^64.
    final lo = _lo * 0x1b3;
    final hi = _hi * 0x1b3 + lo ~/ _two32 + (_lo * 0x100) % _two32;
    _lo = lo % _two32;
    _hi = hi % _two32;
  }

  void addAll(List<int> bytes) => bytes.forEach(add);

  String get hex =>
      _hi.toRadixString(16).padLeft(8, '0') +
      _lo.toRadixString(16).padLeft(8, '0');
}
