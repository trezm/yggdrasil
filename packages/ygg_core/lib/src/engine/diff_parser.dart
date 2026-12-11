/// Parsing of unified diffs (`git diff` output and GitHub `patch` fields).
library;

import 'dart:convert';

import '../model/diff.dart';
import 'text_lines.dart';

final _hunkHeader = RegExp(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$');

/// Hunks of ONE file's patch, as in the `patch` field of GitHub's "list pull
/// request files" API: starts at the first `@@` line. Tolerates leading
/// `diff --git` / `index` / `---` / `+++` header lines (everything before the
/// first `@@` line is ignored).
///
/// [Hunk.baseCount] and [Hunk.headCount] are the counts of the header; a
/// truncated final hunk simply has fewer lines than they promise.
List<Hunk> parsePatch(String patch) => _parseHunks(splitLines(patch), 0);

/// A complete multi-file `git diff` output.
List<FileChange> parseGitDiff(String diff) {
  final lines = splitLines(diff);
  final result = <FileChange>[];
  var i = 0;
  while (i < lines.length && !lines[i].startsWith('diff --git ')) {
    i++;
  }
  while (i < lines.length) {
    var end = i + 1;
    while (end < lines.length && !lines[end].startsWith('diff --git ')) {
      end++;
    }
    result.add(_parseFileSection(lines.sublist(i, end)));
    i = end;
  }
  return result;
}

FileChange _parseFileSection(List<String> lines) {
  final gitPaths = _parseDiffGitLine(
    lines.first.substring('diff --git '.length),
  );
  String? renameFrom, renameTo, minusPath, plusPath;
  var minusSeen = false, plusSeen = false;
  var isNew = false, isDeleted = false, isRename = false, isCopy = false;
  var isBinary = false;
  var i = 1;
  for (; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('@@')) break;
    if (line.startsWith('new file mode')) {
      isNew = true;
    } else if (line.startsWith('deleted file mode')) {
      isDeleted = true;
    } else if (line.startsWith('rename from ')) {
      isRename = true;
      renameFrom = _parsePath(line.substring('rename from '.length));
    } else if (line.startsWith('rename to ')) {
      isRename = true;
      renameTo = _parsePath(line.substring('rename to '.length));
    } else if (line.startsWith('copy from ')) {
      isCopy = true;
      renameFrom = _parsePath(line.substring('copy from '.length));
    } else if (line.startsWith('copy to ')) {
      isCopy = true;
      renameTo = _parsePath(line.substring('copy to '.length));
    } else if (line.startsWith('Binary files ') ||
        line.startsWith('GIT binary patch')) {
      isBinary = true;
      break;
    } else if (line.startsWith('--- ')) {
      minusSeen = true;
      minusPath = _parseSidePath(line.substring(4), 'a/');
    } else if (line.startsWith('+++ ')) {
      plusSeen = true;
      plusPath = _parseSidePath(line.substring(4), 'b/');
    }
  }
  if (minusSeen && minusPath == null) isNew = true;
  if (plusSeen && plusPath == null) isDeleted = true;

  final hunks = isBinary ? const <Hunk>[] : _parseHunks(lines, i);

  final basePath = renameFrom ?? minusPath ?? gitPaths.$1;
  final headPath = renameTo ?? plusPath ?? gitPaths.$2;
  final FileStatus status;
  if (isNew) {
    status = FileStatus.added;
  } else if (isDeleted) {
    status = FileStatus.removed;
  } else if (isRename) {
    status = FileStatus.renamed;
  } else if (isCopy) {
    status = FileStatus.copied;
  } else {
    status = FileStatus.modified;
  }
  final path = status == FileStatus.removed ? basePath : headPath;
  final previousPath =
      status == FileStatus.removed || status == FileStatus.added
      ? null
      : (basePath != headPath ? basePath : null);

  var additions = 0, deletions = 0;
  for (final h in hunks) {
    for (final l in h.lines) {
      if (l.kind == DiffLineKind.added) additions++;
      if (l.kind == DiffLineKind.removed) deletions++;
    }
  }
  return FileChange(
    path: path,
    previousPath: previousPath,
    status: status,
    hunks: hunks,
    isBinary: isBinary,
    additions: additions,
    deletions: deletions,
  );
}

/// Parses hunks from [lines], starting at [start]. Lines before the first
/// `@@` line and lines between a complete hunk and the next `@@` are skipped.
List<Hunk> _parseHunks(List<String> lines, int start) {
  final hunks = <Hunk>[];
  var i = start;
  while (i < lines.length) {
    final m = _hunkHeader.firstMatch(lines[i]);
    i++;
    if (m == null) continue;
    final baseStart = int.parse(m.group(1)!);
    final baseCount = m.group(2) == null ? 1 : int.parse(m.group(2)!);
    final headStart = int.parse(m.group(3)!);
    final headCount = m.group(4) == null ? 1 : int.parse(m.group(4)!);
    var baseLeft = baseCount, headLeft = headCount;
    var baseLine = baseStart, headLine = headStart;
    final out = <DiffLine>[];
    while (i < lines.length && (baseLeft > 0 || headLeft > 0)) {
      final line = lines[i];
      if (line.startsWith(r'\')) {
        i++;
        continue;
      }
      if (line.startsWith('@@')) break;
      final marker = line.isEmpty ? ' ' : line[0];
      final text = line.isEmpty ? '' : line.substring(1);
      switch (marker) {
        case ' ':
          out.add(
            DiffLine(
              kind: DiffLineKind.context,
              text: text,
              baseLine: baseLine++,
              headLine: headLine++,
            ),
          );
          baseLeft--;
          headLeft--;
        case '+':
          out.add(
            DiffLine(
              kind: DiffLineKind.added,
              text: text,
              headLine: headLine++,
            ),
          );
          headLeft--;
        case '-':
          out.add(
            DiffLine(
              kind: DiffLineKind.removed,
              text: text,
              baseLine: baseLine++,
            ),
          );
          baseLeft--;
        default:
          // Not a diff line: the hunk is truncated.
          baseLeft = 0;
          headLeft = 0;
          continue;
      }
      i++;
    }
    hunks.add(
      Hunk(
        baseStart: baseStart,
        baseCount: baseCount,
        headStart: headStart,
        headCount: headCount,
        section: m.group(5)!.trim(),
        lines: out,
      ),
    );
  }
  return hunks;
}

/// Path of a `---` / `+++` line: null for `/dev/null`, otherwise without the
/// [prefix] and without anything after a tab (git appends a tab to names that
/// contain spaces; other tools append a timestamp after it).
String? _parseSidePath(String raw, String prefix) {
  String path;
  if (raw.startsWith('"')) {
    path = _unquote(raw).$1;
  } else {
    final tab = raw.indexOf('\t');
    path = tab >= 0 ? raw.substring(0, tab) : raw;
  }
  if (path == '/dev/null') return null;
  return path.startsWith(prefix) ? path.substring(prefix.length) : path;
}

/// A path in a `rename`/`copy` line (no prefix, possibly C-quoted).
String _parsePath(String raw) => raw.startsWith('"') ? _unquote(raw).$1 : raw;

/// The two paths of `diff --git <a> <b>`, prefixes removed. Only a fallback:
/// unquoted names containing ` b/` are ambiguous.
(String, String) _parseDiffGitLine(String rest) {
  String a, b;
  if (rest.startsWith('"')) {
    final (first, consumed) = _unquote(rest);
    a = first;
    final tail = rest.substring(consumed).trimLeft();
    b = tail.startsWith('"') ? _unquote(tail).$1 : tail;
  } else if (rest.endsWith('"')) {
    final q = rest.lastIndexOf(' "');
    a = rest.substring(0, q);
    b = _unquote(rest.substring(q + 1)).$1;
  } else {
    // Equal names (the common case) split exactly in the middle.
    final half = (rest.length - 1) ~/ 2;
    if (rest.length.isOdd &&
        rest[half] == ' ' &&
        rest.substring(2, half) == rest.substring(half + 3)) {
      a = rest.substring(0, half);
      b = rest.substring(half + 1);
    } else {
      final sep = rest.indexOf(' b/');
      a = sep < 0 ? rest : rest.substring(0, sep);
      b = sep < 0 ? rest : rest.substring(sep + 1);
    }
  }
  String strip(String p, String prefix) =>
      p.startsWith(prefix) ? p.substring(prefix.length) : p;
  return (strip(a, 'a/'), strip(b, 'b/'));
}

/// Decodes the C-quoted string at the start of [s] (which starts with `"`).
/// Returns the decoded text and the number of characters consumed.
(String, int) _unquote(String s) {
  final bytes = <int>[];
  var i = 1;
  while (i < s.length) {
    final c = s[i];
    if (c == '"') {
      i++;
      break;
    }
    if (c != r'\' || i + 1 >= s.length) {
      final unit = s.codeUnitAt(i);
      final width = unit >= 0xD800 && unit <= 0xDBFF && i + 1 < s.length
          ? 2
          : 1;
      bytes.addAll(utf8.encode(s.substring(i, i + width)));
      i += width;
      continue;
    }
    final e = s[i + 1];
    final octal = RegExp(r'^[0-7]{1,3}').stringMatch(s.substring(i + 1));
    if (octal != null) {
      bytes.add(int.parse(octal, radix: 8) & 0xff);
      i += 1 + octal.length;
      continue;
    }
    bytes.add(switch (e) {
      'a' => 7,
      'b' => 8,
      't' => 9,
      'n' => 10,
      'v' => 11,
      'f' => 12,
      'r' => 13,
      _ => e.codeUnitAt(0),
    });
    i += 2;
  }
  return (utf8.decode(bytes, allowMalformed: true), i);
}
