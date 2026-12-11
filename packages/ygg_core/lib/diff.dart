/// Unified diff parsing and line diffing.
library;

export 'src/engine/diff_parser.dart' show parseGitDiff, parsePatch;
export 'src/engine/line_diff.dart' show diffLines;
export 'src/engine/text_lines.dart' show splitLines;
