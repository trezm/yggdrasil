/// Turns the captures of a `highlights.scm` query into per-line tokens.
library;

import 'package:ygg_core/model.dart';

import 'query.dart';
import 'source_text.dart';

/// Builds [FileHighlights] from the matches of a highlights query.
///
/// Precedence follows tree-sitter's own highlighter (`tree-sitter-highlight`):
/// - a capture on a node nested inside another captured node wins over the
///   outer one for the inner node's range;
/// - several patterns capturing the same range: the LAST pattern in the query
///   wins.
///
/// Captures whose name starts with `_` are helpers for predicates and are not
/// highlights. The result has one list per line (`\n`-separated), tokens
/// sorted, non-overlapping, split at line ends and measured in UTF-16
/// columns.
FileHighlights extractHighlights({
  required SourceText source,
  required QueryResult result,
  required List<String> captureNames,
}) {
  // Same range → last pattern wins.
  final byRange = <(int, int), _Span>{};
  for (final match in result.matches) {
    for (final capture in match.captures) {
      final name = captureNames[capture.id];
      if (name.startsWith('_') || capture.endByte <= capture.startByte) {
        continue;
      }
      final key = (capture.startByte, capture.endByte);
      final existing = byRange[key];
      if (existing == null || match.pattern >= existing.pattern) {
        byRange[key] = _Span(key.$1, key.$2, match.pattern, name);
      }
    }
  }

  final spans = byRange.values.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : b.end.compareTo(a.end);
    });

  final lines = List<List<HighlightToken>>.generate(
    source.lineCount,
    (_) => <HighlightToken>[],
  );
  void emit(int start, int end, String scope) {
    if (end <= start) return;
    var row = source.rowOfByte(start);
    var from = start;
    while (from < end) {
      final lineStart = source.lineStartByte(row);
      final nextLine = row + 1 < source.lineCount
          ? source.lineStartByte(row + 1)
          : source.utf8.length;
      final to = end < nextLine ? end : nextLine;
      final startColumn = source.column(row, from - lineStart);
      final length = source.lineLength(row);
      var endColumn = source.column(row, to - lineStart);
      if (endColumn > length) endColumn = length;
      if (endColumn > startColumn) {
        lines[row].add(HighlightToken(startColumn, endColumn, scope));
      }
      from = to;
      row++;
    }
  }

  // Sweep: the innermost open span colours each byte.
  final stack = <_Span>[];
  var position = 0;
  for (final span in spans) {
    while (stack.isNotEmpty && stack.last.end <= span.start) {
      final top = stack.removeLast();
      emit(position, top.end, top.name);
      if (top.end > position) position = top.end;
    }
    if (stack.isNotEmpty) emit(position, span.start, stack.last.name);
    if (span.start > position) position = span.start;
    // Nodes nest, so a span never outlives its enclosing one; clamp anyway in
    // case two zero-width or error-recovered nodes disagree.
    final end = stack.isEmpty || span.end <= stack.last.end
        ? span.end
        : stack.last.end;
    stack.add(_Span(span.start, end, span.pattern, span.name));
  }
  while (stack.isNotEmpty) {
    final top = stack.removeLast();
    emit(position, top.end, top.name);
    if (top.end > position) position = top.end;
  }
  return lines;
}

final class _Span {
  const _Span(this.start, this.end, this.pattern, this.name);

  final int start;
  final int end;
  final int pattern;
  final String name;
}
