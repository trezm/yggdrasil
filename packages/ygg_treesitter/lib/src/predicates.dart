/// Text predicates of tree-sitter queries, evaluated in Dart because the C
/// library only parses them.
library;

/// One argument of a predicate: a capture id or a string literal.
final class PredicateArg {
  /// A capture argument (`@name`).
  const PredicateArg.capture(int this.capture) : string = null;

  /// A string argument (`"text"`).
  const PredicateArg.string(String this.string) : capture = null;

  /// Capture id, or null for a string.
  final int? capture;

  /// String value, or null for a capture.
  final String? string;
}

/// Gives the texts of all nodes captured under one capture id in a match.
typedef CaptureTexts = List<String> Function(int capture);

/// A text predicate attached to a query pattern.
sealed class Predicate {
  const Predicate();

  /// Parses `#operator? args...`. Returns null for directives and properties
  /// that do not filter matches (`#set!`, `#is?`, `#is-not?`, any `...!`).
  /// Throws [FormatException] for malformed or unknown predicates, so a
  /// shipped query cannot silently rely on unsupported semantics.
  static Predicate? parse(String operator, List<PredicateArg> args) {
    if (operator.endsWith('!') || operator == 'is?' || operator == 'is-not?') {
      return null;
    }
    final any = operator.startsWith('any-') && operator != 'any-of?';
    final base = any ? operator.substring(4) : operator;
    final positive = !base.startsWith('not-');
    final name = positive ? base : base.substring(4);
    final subject = args.isEmpty ? null : args.first.capture;
    if (subject == null) {
      throw FormatException('#$operator needs a capture as first argument');
    }
    switch (name) {
      case 'eq?':
        if (args.length != 2) throw FormatException('#$operator needs 2 args');
        final other = args[1];
        return other.capture != null
            ? _EqCapture(subject, other.capture!, positive, all: !any)
            : _EqString(subject, other.string!, positive, all: !any);
      case 'match?':
        if (args.length != 2 || args[1].string == null) {
          throw FormatException('#$operator needs a capture and a pattern');
        }
        return _Match(
          subject,
          rustRegExp(args[1].string!),
          positive,
          all: !any,
        );
      case 'any-of?' when !any:
        if (args.skip(1).any((a) => a.string == null)) {
          throw FormatException('#$operator takes strings only');
        }
        return _AnyOf(subject, {
          for (final a in args.skip(1)) a.string!,
        }, positive);
    }
    throw FormatException('unsupported predicate #$operator');
  }

  /// Whether the match whose captures [texts] returns passes.
  bool test(CaptureTexts texts);
}

final class _EqString extends Predicate {
  const _EqString(this.capture, this.value, this.positive, {required this.all});

  final int capture;
  final String value;
  final bool positive;
  final bool all;

  @override
  bool test(CaptureTexts texts) {
    final nodes = texts(capture);
    bool ok(String t) => (t == value) == positive;
    return all ? nodes.every(ok) : nodes.any(ok);
  }
}

final class _EqCapture extends Predicate {
  const _EqCapture(this.left, this.right, this.positive, {required this.all});

  final int left;
  final int right;
  final bool positive;
  final bool all;

  /// Compares the nodes pairwise, like tree-sitter's Rust binding.
  @override
  bool test(CaptureTexts texts) {
    final a = texts(left);
    final b = texts(right);
    for (var i = 0; i < a.length && i < b.length; i++) {
      final result = (a[i] == b[i]) == positive;
      if (!result && all) return false;
      if (result && !all) return true;
    }
    return a.length == b.length;
  }
}

final class _Match extends Predicate {
  const _Match(this.capture, this.regExp, this.positive, {required this.all});

  final int capture;
  final RegExp regExp;
  final bool positive;
  final bool all;

  @override
  bool test(CaptureTexts texts) {
    final nodes = texts(capture);
    bool ok(String t) => regExp.hasMatch(t) == positive;
    return all ? nodes.every(ok) : nodes.any(ok);
  }
}

final class _AnyOf extends Predicate {
  const _AnyOf(this.capture, this.values, this.positive);

  final int capture;
  final Set<String> values;
  final bool positive;

  @override
  bool test(CaptureTexts texts) =>
      texts(capture).every((t) => values.contains(t) == positive);
}

/// Translates a tree-sitter (Rust `regex` crate) pattern to a Dart [RegExp].
///
/// Handles the constructs that differ: leading inline flags `(?i)`, `(?m)`,
/// `(?s)`; `\A`, `\z`; Unicode-aware `\d`, `\w` and their negations; `\pL`;
/// `\x{…}`; `(?P<name>…)`; POSIX classes such as `[[:alpha:]]`; and escaped
/// punctuation that JavaScript's Unicode mode rejects. Throws
/// [FormatException] for constructs with no faithful translation (scoped
/// flags, class set operations, `\Z`-style anchors).
RegExp rustRegExp(String pattern) {
  var caseSensitive = true;
  var multiLine = false;
  var dotAll = false;
  var i = 0;
  final flags = RegExp(r'^\(\?([imsU]+)\)').firstMatch(pattern);
  if (flags != null) {
    for (final flag in flags.group(1)!.split('')) {
      switch (flag) {
        case 'i':
          caseSensitive = false;
        case 'm':
          multiLine = true;
        case 's':
          dotAll = true;
        default:
          throw FormatException('unsupported regex flag $flag in $pattern');
      }
    }
    i = flags.end;
  }

  const word = r'\p{L}\p{M}\p{Nd}\p{Pc}';
  const syntax = r'^$\.*+?()[]{}|/';
  final out = StringBuffer();
  var inClass = false;
  while (i < pattern.length) {
    final c = pattern[i];
    if (c == '\\') {
      if (i + 1 >= pattern.length) {
        throw FormatException('trailing backslash in $pattern');
      }
      final e = pattern[i + 1];
      i += 2;
      switch (e) {
        case 'd':
          out.write(r'\p{Nd}');
        case 'D':
          out.write(r'\P{Nd}');
        case 'w':
          out.write(inClass ? word : '[$word]');
        case 'W':
          if (inClass) {
            throw const FormatException(r'\W inside a class is unsupported');
          }
          out.write('[^$word]');
        case 'A':
          out.write('^');
        case 'z':
          out.write(r'$');
        case 'p' || 'P':
          if (i < pattern.length && pattern[i] == '{') {
            final close = pattern.indexOf('}', i);
            if (close < 0) throw FormatException('bad \\$e in $pattern');
            out.write('\\$e${pattern.substring(i, close + 1)}');
            i = close + 1;
          } else if (i < pattern.length) {
            out.write('\\$e{${pattern[i]}}');
            i++;
          } else {
            throw FormatException('bad \\$e in $pattern');
          }
        case 'x':
          if (i < pattern.length && pattern[i] == '{') {
            final close = pattern.indexOf('}', i);
            if (close < 0) throw FormatException('bad \\x in $pattern');
            out.write('\\u${pattern.substring(i, close + 1)}');
            i = close + 1;
          } else {
            out.write(r'\x');
          }
        case 's' || 'S' || 'b' || 'B' || 'n' || 't' || 'r' || 'f' || 'v':
          out.write('\\$e');
        default:
          final unit = e.codeUnitAt(0);
          final isAlnum =
              (unit >= 0x30 && unit <= 0x39) ||
              (unit >= 0x41 && unit <= 0x5A) ||
              (unit >= 0x61 && unit <= 0x7A);
          if (isAlnum) {
            throw FormatException('unsupported escape \\$e in $pattern');
          }
          out.write(
            syntax.contains(e) || (inClass && e == '-')
                ? '\\$e'
                : '\\u{${unit.toRadixString(16)}}',
          );
      }
      continue;
    }
    if (inClass) {
      if (c == '[' && pattern.startsWith('[:', i)) {
        final close = pattern.indexOf(':]', i);
        if (close < 0) throw FormatException('bad POSIX class in $pattern');
        final name = pattern.substring(i + 2, close);
        final translated = _posixClasses[name];
        if (translated == null) {
          throw FormatException('unknown POSIX class $name in $pattern');
        }
        out.write(translated);
        i = close + 2;
        continue;
      }
      if (c == '[' ||
          pattern.startsWith('&&', i) ||
          pattern.startsWith('--', i)) {
        throw FormatException('class set operations unsupported in $pattern');
      }
      if (c == ']') inClass = false;
      out.write(c);
      i++;
      continue;
    }
    if (c == '[') {
      inClass = true;
      out.write(c);
      i++;
      // A leading `]` (after an optional `^`) is a literal in Rust.
      if (i < pattern.length && pattern[i] == '^') {
        out.write('^');
        i++;
      }
      if (i < pattern.length && pattern[i] == ']') {
        out.write(r'\]');
        i++;
      }
      continue;
    }
    if (c == '(' && pattern.startsWith('(?', i)) {
      if (pattern.startsWith('(?P<', i)) {
        out.write('(?<');
        i += 4;
        continue;
      }
      if (!pattern.startsWith('(?:', i) && !pattern.startsWith('(?<', i)) {
        throw FormatException('unsupported group syntax in $pattern');
      }
    }
    out.write(c);
    i++;
  }
  return RegExp(
    out.toString(),
    unicode: true,
    caseSensitive: caseSensitive,
    multiLine: multiLine,
    dotAll: dotAll,
  );
}

const _posixClasses = {
  'alnum': '0-9A-Za-z',
  'alpha': 'A-Za-z',
  'ascii': r'\x00-\x7F',
  'blank': r'\t ',
  'cntrl': r'\x00-\x1F\x7F',
  'digit': '0-9',
  'graph': r'!-~',
  'lower': 'a-z',
  'print': r' -~',
  'punct': r'!-\/:-@\[-`{-~',
  'space': r'\t\n\v\f\r ',
  'upper': 'A-Z',
  'word': '0-9A-Za-z_',
  'xdigit': '0-9A-Fa-f',
};
