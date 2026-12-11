/// The supported languages. Everything language-specific on the Dart side is
/// in this table; the rest lives in the query files.
library;

/// How one language is recognised and analysed.
final class LanguageSpec {
  const LanguageSpec({
    required this.id,
    required this.extensions,
    this.scopeSeparator = '.',
    String? symbolsQuery,
    String? highlightsQuery,
  }) : symbolsQuery = symbolsQuery ?? '$id/symbols.scm',
       highlightsQuery = highlightsQuery ?? '$id/highlights.scm';

  /// Language id as used in `FileSymbols.language` and by `ygg_language()`.
  final String id;

  /// Lower-case file name extensions, including the dot.
  final List<String> extensions;

  /// Joins scope and name in `SymbolDef.qualifiedName`.
  final String scopeSeparator;

  /// Key of the symbols query in `queries.g.dart`.
  final String symbolsQuery;

  /// Key of the highlights query in `queries.g.dart`.
  final String highlightsQuery;
}

/// All supported languages.
const languages = [
  LanguageSpec(id: 'rust', extensions: ['.rs'], scopeSeparator: '::'),
  LanguageSpec(id: 'python', extensions: ['.py', '.pyi']),
  LanguageSpec(id: 'javascript', extensions: ['.js', '.mjs', '.cjs', '.jsx']),
  LanguageSpec(id: 'typescript', extensions: ['.ts', '.mts', '.cts']),
  // TSX has the TypeScript node types plus JSX, so it shares the symbols
  // query; its highlights add the JSX patterns.
  LanguageSpec(
    id: 'tsx',
    extensions: ['.tsx'],
    symbolsQuery: 'typescript/symbols.scm',
  ),
  LanguageSpec(id: 'go', extensions: ['.go']),
  LanguageSpec(id: 'dart', extensions: ['.dart']),
];

/// The language of [path] by its extension, or null.
LanguageSpec? languageForPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return null;
  final extension = name.substring(dot);
  for (final language in languages) {
    if (language.extensions.contains(extension)) return language;
  }
  return null;
}
