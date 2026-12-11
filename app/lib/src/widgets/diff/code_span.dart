import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/review_colors.dart';

/// Tab stops are expanded to this many columns.
const int kTabWidth = 4;

/// A link on a range of a code line: a call site of a changed block.
@immutable
final class CodeLink {
  const CodeLink({
    required this.start,
    required this.end,
    required this.edge,
    required this.tooltip,
  });

  /// UTF-16 column range in the ORIGINAL line text.
  final int start;
  final int end;
  final CallEdge edge;
  final String tooltip;
}

/// Expands tabs to [kTabWidth] stops. Returns the text and a map from each
/// original column (0..length) to its expanded column.
(String, List<int>) expandTabs(String text) {
  if (!text.contains('\t')) {
    return (text, List<int>.generate(text.length + 1, (i) => i));
  }
  final out = StringBuffer();
  final map = <int>[];
  var col = 0;
  for (var i = 0; i < text.length; i++) {
    map.add(col);
    if (text.codeUnitAt(i) == 0x09) {
      final width = kTabWidth - col % kTabWidth;
      out.write(' ' * width);
      col += width;
    } else {
      out.writeCharCode(text.codeUnitAt(i));
      col++;
    }
  }
  map.add(col);
  return (out.toString(), map);
}

/// Builds the spans of one code line: syntax colours from [tokens] and call
/// links from [links]. Out-of-range, empty and overlapping tokens are
/// tolerated (clamped or skipped).
InlineSpan buildCodeSpan({
  required String text,
  required List<HighlightToken> tokens,
  required List<CodeLink> links,
  required ReviewColors colors,
  required Widget Function(String text, TextStyle style, CodeLink link)
  linkBuilder,
}) {
  final (shown, map) = expandTabs(text);
  final length = text.length;
  int clamp(int c) => c < 0 ? 0 : (c > length ? length : c);

  final sortedTokens = [
    for (final t in tokens)
      if (clamp(t.start) < clamp(t.end)) t,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final sortedLinks = [
    for (final l in links)
      if (clamp(l.start) < clamp(l.end)) l,
  ]..sort((a, b) => a.start.compareTo(b.start));

  TextStyle? styleAt(int col) {
    for (final t in sortedTokens) {
      if (t.start > col) break;
      if (col < t.end) return colors.styleFor(t.scope);
    }
    return null;
  }

  String slice(int from, int to) => shown.substring(map[from], map[to]);

  final children = <InlineSpan>[];
  void plain(int from, int to) {
    if (from >= to) return;
    final cuts = <int>{from, to};
    for (final t in sortedTokens) {
      for (final c in [clamp(t.start), clamp(t.end)]) {
        if (c > from && c < to) cuts.add(c);
      }
    }
    final points = cuts.toList()..sort();
    for (var k = 0; k + 1 < points.length; k++) {
      children.add(
        TextSpan(
          text: slice(points[k], points[k + 1]),
          style: styleAt(points[k]),
        ),
      );
    }
  }

  var at = 0;
  for (final link in sortedLinks) {
    final start = clamp(link.start);
    final end = clamp(link.end);
    if (start < at) continue;
    plain(at, start);
    final style = (styleAt(start) ?? const TextStyle()).merge(
      link.edge.confidence == EdgeConfidence.ambiguous
          ? colors.ambiguousLink
          : colors.callLink,
    );
    children.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: linkBuilder(slice(start, end), style, link),
      ),
    );
    at = end;
  }
  plain(at, length);
  return TextSpan(children: children);
}
