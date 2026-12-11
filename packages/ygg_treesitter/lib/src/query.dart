import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native.dart';
import 'predicates.dart';
import 'source_text.dart';

/// A query that tree-sitter rejected, or that uses an unsupported predicate.
final class QueryException implements Exception {
  QueryException(this.language, this.message);

  /// Language the query was compiled for.
  final String language;

  /// What went wrong, with a position in the query source when known.
  final String message;

  @override
  String toString() => 'QueryException($language): $message';
}

/// One captured node.
final class Capture {
  Capture._(this._record, this._offset);

  final Uint32List _record;
  final int _offset;

  /// Capture id; see [CompiledQuery.captureNames].
  int get id => _record[_offset + 2];

  /// UTF-8 offset of the node start.
  int get startByte => _record[_offset + 3];

  /// UTF-8 offset of the node end (exclusive).
  int get endByte => _record[_offset + 4];

  /// 0-based row of the node start.
  int get startRow => _record[_offset + 5];

  /// Byte column of the node start.
  int get startColumn => _record[_offset + 6];

  /// 0-based row of the node end.
  int get endRow => _record[_offset + 7];

  /// Byte column of the node end.
  int get endColumn => _record[_offset + 8];
}

/// One query match that passed all text predicates.
final class QueryMatch {
  QueryMatch._(this.pattern, this.captures);

  /// Index of the pattern in the query source (later patterns have higher
  /// indices).
  final int pattern;

  /// Captures in the order tree-sitter reports them.
  final List<Capture> captures;
}

/// Matches of one query run plus what tree-sitter reported about the tree.
final class QueryResult {
  QueryResult._(this.matches, this.flags);

  /// Matches in tree-sitter's order.
  final List<QueryMatch> matches;

  /// `YGG_FLAG_*` bits of `src/ygg_ts.h`.
  final int flags;

  /// The tree has ERROR or MISSING nodes, or could not be fully analysed.
  bool get incomplete => flags != 0;
}

/// A tree-sitter query compiled for one language, with its predicates
/// parsed into Dart.
final class CompiledQuery {
  CompiledQuery._(
    this.language,
    this._query,
    this.captureNames,
    this._predicates,
  );

  /// Compiles [source] for [language]. Throws [QueryException] when the
  /// language is not compiled in or the query is invalid.
  factory CompiledQuery(String language, String source) {
    return using((arena) {
      final bytes = utf8.encode(source);
      final buffer = arena<Uint8>(bytes.length + 1);
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final errorOffset = arena<Uint32>();
      final errorType = arena<Uint32>();
      final query = yggQueryNew(
        language.toNativeUtf8(allocator: arena),
        buffer,
        bytes.length,
        errorOffset,
        errorType,
      );
      if (query == nullptr) {
        throw QueryException(
          language,
          _describeError(source, bytes, errorType.value, errorOffset.value),
        );
      }
      try {
        final length = arena<Uint32>();
        String name(Pointer<Uint8> p) =>
            utf8.decode(p.asTypedList(length.value));
        final captures = [
          for (var i = 0; i < yggQueryCaptureCount(query); i++)
            name(yggQueryCaptureName(query, i, length)),
        ];
        final strings = [
          for (var i = 0; i < yggQueryStringCount(query); i++)
            name(yggQueryStringValue(query, i, length)),
        ];
        final predicates = [
          for (var p = 0; p < yggQueryPatternCount(query); p++)
            _parsePredicates(query, p, strings, arena),
        ];
        return CompiledQuery._(language, query, captures, predicates);
      } on FormatException catch (e) {
        yggQueryDelete(query);
        throw QueryException(language, e.message);
      }
    });
  }

  /// Language id.
  final String language;

  /// Capture names by capture id, without the leading `@`.
  final List<String> captureNames;

  final List<List<Predicate>> _predicates;
  Pointer<YggQuery> _query;

  /// Parses [source] and returns the matches that pass every predicate.
  ///
  /// [budgetMs] bounds the CPU time of parsing and of running the query
  /// (0 = unbounded); when exceeded the result has no or partial matches and
  /// a flag set.
  QueryResult run(SourceText source, {int budgetMs = 0}) {
    if (_query == nullptr) throw StateError('query was disposed');
    return using((arena) {
      final bytes = source.utf8;
      final buffer = arena<Uint8>(bytes.length + 1);
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final count = arena<Uint32>();
      final flags = arena<Uint32>();
      final records = yggRun(
        _query,
        buffer,
        bytes.length,
        budgetMs,
        count,
        flags,
      );
      final Uint32List values;
      try {
        values = records == nullptr
            ? Uint32List(0)
            : Uint32List.fromList(
                records.asTypedList(count.value * yggRecordSize),
              );
      } finally {
        yggFree(records.cast());
      }
      return QueryResult._(_matches(values, source), flags.value);
    });
  }

  /// Releases the native query. [run] must not be called afterwards.
  void dispose() {
    yggQueryDelete(_query);
    _query = nullptr;
  }

  List<QueryMatch> _matches(Uint32List values, SourceText source) {
    final result = <QueryMatch>[];
    var offset = 0;
    while (offset < values.length) {
      final matchId = values[offset];
      final pattern = values[offset + 1];
      final captures = <Capture>[];
      while (offset < values.length && values[offset] == matchId) {
        captures.add(Capture._(values, offset));
        offset += yggRecordSize;
      }
      final predicates = _predicates[pattern];
      if (predicates.isNotEmpty) {
        List<String> texts(int id) => [
          for (final c in captures)
            if (c.id == id) source.slice(c.startByte, c.endByte),
        ];
        if (!predicates.every((p) => p.test(texts))) continue;
      }
      result.add(QueryMatch._(pattern, captures));
    }
    return result;
  }

  static List<Predicate> _parsePredicates(
    Pointer<YggQuery> query,
    int pattern,
    List<String> strings,
    Arena arena,
  ) {
    final count = arena<Uint32>();
    final steps = yggQueryPredicates(query, pattern, count);
    if (steps == nullptr) return const [];
    final values = Uint32List.fromList(steps.asTypedList(count.value * 2));
    yggFree(steps.cast());

    final result = <Predicate>[];
    String? operator;
    var args = <PredicateArg>[];
    for (var i = 0; i < values.length; i += 2) {
      final type = values[i];
      final id = values[i + 1];
      if (type == PredicateStepType.done) {
        if (operator == null) throw const FormatException('empty predicate');
        final predicate = Predicate.parse(operator, args);
        if (predicate != null) result.add(predicate);
        operator = null;
        args = [];
      } else if (operator == null) {
        if (type != PredicateStepType.string) {
          throw const FormatException('predicate must start with a name');
        }
        operator = strings[id];
      } else {
        args.add(
          type == PredicateStepType.capture
              ? PredicateArg.capture(id)
              : PredicateArg.string(strings[id]),
        );
      }
    }
    return result;
  }

  static String _describeError(
    String source,
    List<int> bytes,
    int type,
    int offset,
  ) {
    if (type == 0xFFFFFFFF) return 'language is not compiled in';
    const kinds = [
      'none',
      'syntax error',
      'unknown node type',
      'unknown field',
      'unknown capture',
      'invalid structure',
      'language ABI mismatch',
    ];
    final prefix = utf8.decode(bytes.sublist(0, offset.clamp(0, bytes.length)));
    final line = '\n'.allMatches(prefix).length + 1;
    final rest = utf8.decode(
      bytes.sublist(offset.clamp(0, bytes.length)),
      allowMalformed: true,
    );
    final snippet = rest.split('\n').first;
    return '${type < kinds.length ? kinds[type] : 'error $type'} at line '
        '$line: $snippet';
  }
}
