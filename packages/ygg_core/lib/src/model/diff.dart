/// Line-level diff model. Mirrors a unified diff, with explicit line numbers.
library;

/// Which version of a file a line number refers to.
///
/// `base` is the merge base of the change set (GitHub: `LEFT`), `head` is the
/// tip being reviewed (GitHub: `RIGHT`).
enum DiffSide { base, head }

enum FileStatus { added, modified, removed, renamed, copied }

enum DiffLineKind { context, added, removed }

/// An inclusive, 1-based range of lines.
final class LineSpan {
  const LineSpan(this.start, this.end)
    : assert(start >= 1),
      assert(end >= start);

  final int start;
  final int end;

  int get length => end - start + 1;

  bool contains(int line) => line >= start && line <= end;

  bool containsSpan(LineSpan other) => other.start >= start && other.end <= end;

  bool overlaps(LineSpan other) => other.start <= end && other.end >= start;

  @override
  bool operator ==(Object other) =>
      other is LineSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => start == end ? 'L$start' : 'L$start-$end';
}

/// One line of a hunk.
final class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.baseLine,
    this.headLine,
  });

  final DiffLineKind kind;

  /// 1-based line number at base. Null for [DiffLineKind.added].
  final int? baseLine;

  /// 1-based line number at head. Null for [DiffLineKind.removed].
  final int? headLine;

  /// Line content without the leading `+`/`-`/space marker and without the
  /// trailing newline.
  final String text;

  @override
  String toString() {
    final marker = switch (kind) {
      DiffLineKind.context => ' ',
      DiffLineKind.added => '+',
      DiffLineKind.removed => '-',
    };
    return '$marker$text';
  }
}

/// One `@@ -a,b +c,d @@` hunk.
final class Hunk {
  const Hunk({
    required this.baseStart,
    required this.baseCount,
    required this.headStart,
    required this.headCount,
    required this.lines,
    this.section = '',
  });

  final int baseStart;
  final int baseCount;
  final int headStart;
  final int headCount;

  /// The text after the closing `@@` (usually the enclosing function), trimmed.
  final String section;

  final List<DiffLine> lines;
}

/// One changed file of a change set.
final class FileChange {
  const FileChange({
    required this.path,
    required this.status,
    this.previousPath,
    this.hunks = const [],
    this.isBinary = false,
    this.additions = 0,
    this.deletions = 0,
  });

  /// Path at head. For [FileStatus.removed] files, the path at base.
  final String path;

  /// Path at base when it differs from [path] (renames and copies).
  final String? previousPath;

  final FileStatus status;

  /// Empty for binary files, pure renames, and files whose patch could not be
  /// obtained or computed.
  final List<Hunk> hunks;

  final bool isBinary;
  final int additions;
  final int deletions;

  /// The path this file has (or had) at base.
  String get basePath => previousPath ?? path;

  /// The path to read on [side]. Null when the file does not exist there.
  String? pathOn(DiffSide side) => switch (side) {
    DiffSide.base => status == FileStatus.added ? null : basePath,
    DiffSide.head => status == FileStatus.removed ? null : path,
  };
}
