/// `@Native` bindings of `src/ygg_ts.h`. The library is the code asset built
/// by `hook/build.dart`.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Opaque `YggQuery`.
final class YggQuery extends Opaque {}

/// Values per capture record of [yggRun].
const yggRecordSize = 9;

/// `YGG_FLAG_*` bits reported by [yggRun].
abstract final class YggFlags {
  /// The tree contains ERROR or MISSING nodes.
  static const hasError = 1 << 0;

  /// Too many simultaneous in-progress matches; some were dropped.
  static const matchLimit = 1 << 1;

  /// Parsing failed or exceeded the budget; there are no captures.
  static const parseFailed = 1 << 2;

  /// The query exceeded the budget; captures are partial.
  static const queryTimeout = 1 << 3;

  /// Allocation failed; captures are partial or absent.
  static const outOfMemory = 1 << 4;
}

/// `TSQueryPredicateStepType`.
abstract final class PredicateStepType {
  /// End of one predicate.
  static const done = 0;

  /// A capture id.
  static const capture = 1;

  /// A string id.
  static const string = 2;
}

@Native<Pointer<Void> Function(Pointer<Utf8>)>(symbol: 'ygg_language')
external Pointer<Void> yggLanguage(Pointer<Utf8> name);

@Native<
  Pointer<YggQuery> Function(
    Pointer<Utf8>,
    Pointer<Uint8>,
    Uint32,
    Pointer<Uint32>,
    Pointer<Uint32>,
  )
>(symbol: 'ygg_query_new')
external Pointer<YggQuery> yggQueryNew(
  Pointer<Utf8> language,
  Pointer<Uint8> source,
  int length,
  Pointer<Uint32> errorOffset,
  Pointer<Uint32> errorType,
);

@Native<Void Function(Pointer<YggQuery>)>(symbol: 'ygg_query_delete')
external void yggQueryDelete(Pointer<YggQuery> query);

@Native<Uint32 Function(Pointer<YggQuery>)>(symbol: 'ygg_query_pattern_count')
external int yggQueryPatternCount(Pointer<YggQuery> query);

@Native<Uint32 Function(Pointer<YggQuery>)>(symbol: 'ygg_query_capture_count')
external int yggQueryCaptureCount(Pointer<YggQuery> query);

@Native<Uint32 Function(Pointer<YggQuery>)>(symbol: 'ygg_query_string_count')
external int yggQueryStringCount(Pointer<YggQuery> query);

@Native<Pointer<Uint8> Function(Pointer<YggQuery>, Uint32, Pointer<Uint32>)>(
  symbol: 'ygg_query_capture_name',
)
external Pointer<Uint8> yggQueryCaptureName(
  Pointer<YggQuery> query,
  int id,
  Pointer<Uint32> length,
);

@Native<Pointer<Uint8> Function(Pointer<YggQuery>, Uint32, Pointer<Uint32>)>(
  symbol: 'ygg_query_string_value',
)
external Pointer<Uint8> yggQueryStringValue(
  Pointer<YggQuery> query,
  int id,
  Pointer<Uint32> length,
);

@Native<Pointer<Uint32> Function(Pointer<YggQuery>, Uint32, Pointer<Uint32>)>(
  symbol: 'ygg_query_predicates',
)
external Pointer<Uint32> yggQueryPredicates(
  Pointer<YggQuery> query,
  int pattern,
  Pointer<Uint32> stepCount,
);

@Native<
  Pointer<Uint32> Function(
    Pointer<YggQuery>,
    Pointer<Uint8>,
    Uint32,
    Uint32,
    Pointer<Uint32>,
    Pointer<Uint32>,
  )
>(symbol: 'ygg_run')
external Pointer<Uint32> yggRun(
  Pointer<YggQuery> query,
  Pointer<Uint8> source,
  int length,
  int budgetMs,
  Pointer<Uint32> recordCount,
  Pointer<Uint32> flags,
);

@Native<Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Uint8>, Uint32)>(
  symbol: 'ygg_sexp',
)
external Pointer<Utf8> yggSexp(
  Pointer<Utf8> language,
  Pointer<Uint8> source,
  int length,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'ygg_free')
external void yggFree(Pointer<Void> pointer);
