import 'package:ygg_core/model.dart';

import 'comment_index.dart';

/// Renders a local review as a Markdown document: title, range, the overall
/// comment, then every comment with its `path:line` and the commented lines
/// as a quoted diff snippet. Comments are ordered by file, then line.
String exportReviewMarkdown({
  required ReviewAnalysis analysis,
  required CommentIndex index,
  required String label,
  required String body,
  required List<DraftComment> comments,
}) {
  final info = analysis.info;
  final out = StringBuffer()
    ..writeln('# Review: ${info.title}')
    ..writeln();
  final range = [
    label,
    if (info.baseLabel.isNotEmpty || info.headLabel.isNotEmpty)
      '`${info.baseLabel}` ← `${info.headLabel}`',
    '${_short(info.baseSha)}..${_short(info.headSha)}',
  ].join(' · ');
  out
    ..writeln(range)
    ..writeln();
  if (body.trim().isNotEmpty) {
    out
      ..writeln(body.trim())
      ..writeln();
  }
  final sorted = [...comments]..sort(_byLocation);
  if (sorted.isEmpty) return out.toString().trimRight();
  out
    ..writeln('## Comments (${sorted.length})')
    ..writeln();
  for (final draft in sorted) {
    out
      ..writeln('### ${location(draft.anchor)}')
      ..writeln();
    final snippet = _snippet(analysis, index, draft.anchor);
    if (snippet.isNotEmpty) {
      for (final line in ['```diff', ...snippet, '```']) {
        out.writeln('> $line');
      }
      out.writeln();
    }
    out
      ..writeln(draft.body.trim())
      ..writeln();
  }
  return out.toString().trimRight();
}

/// `path:line` or `path:start-end`, with `(old)` for base-side lines.
String location(CommentAnchor anchor) {
  final old = anchor.side == DiffSide.base ? ' (old)' : '';
  final start = anchor.startLine;
  if (start == null || start == anchor.line) {
    return '${anchor.path}:${anchor.line}$old';
  }
  return '${anchor.path}:$start-${anchor.line}$old';
}

int _byLocation(DraftComment a, DraftComment b) {
  final byPath = a.anchor.path.compareTo(b.anchor.path);
  if (byPath != 0) return byPath;
  final byLine = (a.anchor.startLine ?? a.anchor.line).compareTo(
    b.anchor.startLine ?? b.anchor.line,
  );
  return byLine != 0 ? byLine : a.createdAt.compareTo(b.createdAt);
}

/// The commented rows with `+`/`-`/space markers.
List<String> _snippet(
  ReviewAnalysis analysis,
  CommentIndex index,
  CommentAnchor anchor,
) {
  final end = index.endRow(anchor);
  final start = index.startRow(anchor);
  if (end == null || start == null || start.blockId != end.blockId) {
    return const [];
  }
  final rows = analysis.diffs[end.blockId]?.rows ?? const <DiffRow>[];
  return [
    for (var i = start.rowIndex; i <= end.rowIndex && i < rows.length; i++)
      if (rows[i].kind != DiffRowKind.gap)
        '${switch (rows[i].kind) {
          DiffRowKind.added => '+',
          DiffRowKind.removed => '-',
          _ => ' ',
        }}${rows[i].text}',
  ];
}

String _short(String sha) => sha.length > 10 ? sha.substring(0, 10) : sha;
