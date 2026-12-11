/// Splitting file text into lines the way the engine numbers them.
library;

/// Splits [text] into lines: on `\n`, with one trailing `\r` stripped from
/// every line, and without the empty element that a final `\n` would produce.
///
/// Line `n` (1-based) of the file is element `n - 1` of the result. The empty
/// string has no lines.
List<String> splitLines(String text) {
  if (text.isEmpty) return const [];
  final parts = text.split('\n');
  if (text.endsWith('\n')) parts.removeLast();
  for (var i = 0; i < parts.length; i++) {
    parts[i] = stripCr(parts[i]);
  }
  return parts;
}

/// [line] without one trailing `\r`.
String stripCr(String line) =>
    line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
