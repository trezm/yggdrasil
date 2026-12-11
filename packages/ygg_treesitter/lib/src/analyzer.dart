import 'package:ygg_core/model.dart';

import 'generated/queries.g.dart';
import 'highlights.dart';
import 'languages.dart';
import 'query.dart';
import 'source_text.dart';
import 'symbols.dart';

/// [SyntaxAnalyzer] backed by tree-sitter grammars compiled into this
/// package's native code asset.
///
/// Queries are compiled lazily, once per language, and kept until
/// [dispose]. The futures complete synchronously; parsing runs on the calling
/// isolate.
final class TreeSitterAnalyzer implements SyntaxAnalyzer {
  /// Creates an analyzer.
  ///
  /// [budget] bounds the CPU time spent parsing one file and, separately,
  /// running one query over it; a file that exceeds it yields no or partial
  /// results with `hasErrors` set. Sources longer than [maxSourceLength]
  /// UTF-16 code units are not parsed at all and are treated the same way.
  TreeSitterAnalyzer({
    this.budget = const Duration(seconds: 5),
    this.maxSourceLength = 16 * 1024 * 1024,
  });

  /// CPU-time budget per parse and per query run.
  final Duration budget;

  /// Longest source that is parsed.
  final int maxSourceLength;

  final _queries = <String, CompiledQuery>{};
  bool _disposed = false;

  /// Ids of all supported languages.
  static List<String> get supportedLanguages => [
    for (final language in languages) language.id,
  ];

  @override
  String? languageOf(String path) => languageForPath(path)?.id;

  @override
  Future<FileSymbols?> symbols(String path, String source) async {
    final language = languageForPath(path);
    if (language == null) return null;
    if (source.length > maxSourceLength) {
      return FileSymbols(
        language: language.id,
        defs: const [],
        calls: const [],
        hasErrors: true,
      );
    }
    final query = _query(language.id, language.symbolsQuery);
    final text = SourceText(source);
    return extractSymbols(
      language: language,
      source: text,
      result: query.run(text, budgetMs: budget.inMilliseconds),
      captureNames: query.captureNames,
    );
  }

  @override
  Future<FileHighlights?> highlights(String path, String source) async {
    final language = languageForPath(path);
    if (language == null) return null;
    if (source.length > maxSourceLength) {
      return [for (final _ in '\n'.allMatches(source)) [], []];
    }
    final query = _query(language.id, language.highlightsQuery);
    final text = SourceText(source);
    return extractHighlights(
      source: text,
      result: query.run(text, budgetMs: budget.inMilliseconds),
      captureNames: query.captureNames,
    );
  }

  /// Releases all compiled queries. The analyzer must not be used afterwards.
  void dispose() {
    for (final query in _queries.values) {
      query.dispose();
    }
    _queries.clear();
    _disposed = true;
  }

  CompiledQuery _query(String language, String key) {
    if (_disposed) throw StateError('TreeSitterAnalyzer was disposed');
    return _queries.putIfAbsent('$language:$key', () {
      final source = queries[key];
      if (source == null) throw ArgumentError.value(key, 'key', 'no such query');
      final query = CompiledQuery(language, source);
      if (key.endsWith('/symbols.scm')) {
        for (final name in query.captureNames) {
          if (!symbolCaptureNames.contains(name)) {
            query.dispose();
            throw QueryException(language, '$key: unknown capture @$name');
          }
        }
      }
      return query;
    });
  }
}
