/// A tiny lexical highlighter for the sample's Rust, TypeScript and TOML
/// files. It stands in for tree-sitter so that the demo and tests have
/// realistic [HighlightToken]s whose columns always match the text.
library;

import 'package:ygg_core/model.dart';

const _rustKeywords = {
  'as', 'break', 'const', 'continue', 'crate', 'else', 'enum', 'fn', 'for', //
  'if', 'impl', 'in', 'let', 'loop', 'match', 'mod', 'move', 'mut', 'pub',
  'ref', 'return', 'static', 'struct', 'super', 'trait', 'type', 'use',
  'where', 'while',
};

const _tsKeywords = {
  'as', 'async', 'await', 'break', 'catch', 'class', 'const', 'constructor',
  'continue', 'else', 'export', 'extends', 'finally', 'for', 'from', //
  'function', 'if', 'import', 'interface', 'let', 'new', 'private', 'readonly',
  'return', 'throw', 'try', 'type', 'typeof',
};

const _builtinTypes = {
  'bool', 'char', 'str', 'u8', 'u16', 'u32', 'u64', 'usize', 'i32', 'i64', //
  'string', 'number', 'boolean', 'void', 'unknown',
};

final _token = RegExp(
  r'(?<comment>//.*)'
  r'|(?<string>"(?:[^"\\]|\\.)*"?|`(?:[^`\\]|\\.)*`?)'
  r"|(?<char>'(?:[^'\\]|\\.)')"
  r"|(?<lifetime>'[A-Za-z_]\w*)"
  r"|(?<tsstring>'(?:[^'\\]|\\.)*')"
  r'|(?<attribute>#!?\[[^\]]*\]|@[A-Za-z_]\w*)'
  r'|(?<number>\b\d[\d_]*(?:\.\d+)?(?:[a-z]\w*)?\b)'
  r'|(?<ident>[A-Za-z_]\w*)'
  r'|(?<operator>=>|->|::|==|!=|<=|>=|&&|\|\||\?\?|[+\-*/%=<>!?&|])'
  r'|(?<punct>[()\[\]{};,.:])',
);

final _escape = RegExp(r'\\.|\$\{[^}]*\}');

/// Highlights [source] for [language] (`rust`, `typescript`, `toml`).
/// Returns null for other languages, like a real analyzer.
FileHighlights? highlightSample(String? source, String? language) {
  if (source == null) return null;
  final keywords = switch (language) {
    'rust' => _rustKeywords,
    'typescript' => _tsKeywords,
    'toml' => const <String>{},
    _ => null,
  };
  if (keywords == null) return null;
  final lines = source.split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  return [
    for (final line in lines)
      language == 'toml' ? _toml(line) : _code(line, keywords, language!),
  ];
}

List<HighlightToken> _code(String line, Set<String> keywords, String lang) {
  final out = <HighlightToken>[];
  String? previousWord;
  for (final m in _token.allMatches(line)) {
    final text = m[0]!;
    String? scope;
    if (m.namedGroup('comment') != null) {
      scope = 'comment';
    } else if (m.namedGroup('string') != null ||
        m.namedGroup('tsstring') != null ||
        m.namedGroup('char') != null) {
      _string(m.start, text, out);
    } else if (m.namedGroup('lifetime') != null) {
      scope = 'label';
    } else if (m.namedGroup('attribute') != null) {
      scope = 'attribute';
    } else if (m.namedGroup('number') != null) {
      scope = 'number';
    } else if (m.namedGroup('ident') != null) {
      scope = _identifier(line, m, keywords, previousWord, lang);
      previousWord = text;
    } else if (m.namedGroup('operator') != null) {
      scope = 'operator';
    } else {
      scope = 'punctuation';
    }
    if (scope != null) out.add(HighlightToken(m.start, m.end, scope));
  }
  return out;
}

String? _identifier(
  String line,
  RegExpMatch m,
  Set<String> keywords,
  String? previousWord,
  String lang,
) {
  final word = m[0]!;
  final after = line.substring(m.end);
  final before = line.substring(0, m.start);
  if (keywords.contains(word)) return 'keyword';
  if (word == 'true' || word == 'false') return 'boolean';
  if (word == 'self' || word == 'this' || word == 'Self') {
    return 'variable.builtin';
  }
  if (_builtinTypes.contains(word)) return 'type.builtin';
  if (lang == 'rust' && after.startsWith('!')) return 'function.macro';
  if (previousWord == 'fn' || previousWord == 'function') return 'function';
  final isCall = RegExp(r'^\s*(\(|::<|<[\w\[\]<>, ]*>\()').hasMatch(after);
  if (isCall) {
    return before.endsWith('.') ? 'function.method' : 'function';
  }
  if (RegExp(r'^[A-Z][A-Z0-9_]+$').hasMatch(word)) return 'constant';
  if (RegExp(r'^[A-Z]').hasMatch(word)) return 'type';
  if (before.endsWith('.')) return 'property';
  return null;
}

/// Emits a string token, split around escape sequences / interpolations.
void _string(int start, String text, List<HighlightToken> out) {
  var at = 0;
  for (final e in _escape.allMatches(text)) {
    if (e.start > at) {
      out.add(HighlightToken(start + at, start + e.start, 'string'));
    }
    out.add(HighlightToken(start + e.start, start + e.end, 'string.escape'));
    at = e.end;
  }
  if (at < text.length) {
    out.add(HighlightToken(start + at, start + text.length, 'string'));
  }
}

List<HighlightToken> _toml(String line) {
  final section = RegExp(r'^\s*\[[^\]]*\]').firstMatch(line);
  if (section != null) {
    return [HighlightToken(section.start, section.end, 'tag')];
  }
  final kv = RegExp(r'^(\s*)([\w.-]+)(\s*=\s*)(.*)$').firstMatch(line);
  if (kv == null) return const [];
  final keyStart = kv[1]!.length;
  final valueStart = keyStart + kv[2]!.length + kv[3]!.length;
  final value = kv[4]!;
  return [
    HighlightToken(keyStart, keyStart + kv[2]!.length, 'property'),
    HighlightToken(
      valueStart,
      valueStart + value.length,
      value.startsWith('"') ? 'string' : 'number',
    ),
  ];
}
