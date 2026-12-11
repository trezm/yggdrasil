/*
 * FFI surface of the yggdrasil tree-sitter shim.
 *
 * Dart never sees TSNode / TSTree: it compiles a query once per language and
 * then makes one call per (file, query) that parses the source, runs the query
 * over the whole tree and returns every capture as a flat uint32 array.
 *
 * Ownership: everything returned as a non-const pointer is malloc'd and must
 * be released with ygg_free (or ygg_query_delete for queries). Const pointers
 * stay valid until the query they belong to is deleted.
 */
#ifndef YGG_TS_H
#define YGG_TS_H

#include <stdint.h>

#include "tree_sitter/api.h"

#if defined(_WIN32)
#define YGG_EXPORT __declspec(dllexport)
#else
#define YGG_EXPORT __attribute__((visibility("default"))) __attribute__((used))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Number of uint32 values per capture record returned by ygg_run. */
#define YGG_RECORD_SIZE 9

/* Bits of ygg_run's out_flags. */
enum {
  /* The tree contains ERROR or MISSING nodes. */
  YGG_FLAG_HAS_ERROR = 1u << 0,
  /* More than YGG_MATCH_LIMIT matches were in progress at once; tree-sitter
   * dropped the earliest-starting ones, so captures may be missing. */
  YGG_FLAG_MATCH_LIMIT = 1u << 1,
  /* Parsing did not finish within the budget (or failed); no captures. */
  YGG_FLAG_PARSE_FAILED = 1u << 2,
  /* The query did not finish within the budget; captures are partial. */
  YGG_FLAG_QUERY_TIMEOUT = 1u << 3,
  /* malloc failed; captures are partial or absent. */
  YGG_FLAG_OUT_OF_MEMORY = 1u << 4,
};

/* Maximum number of simultaneously in-progress matches per query run. */
#define YGG_MATCH_LIMIT 1024

typedef struct YggQuery YggQuery;

/* The compiled-in language `name` (e.g. "rust", "tsx"), or NULL. */
YGG_EXPORT const TSLanguage *ygg_language(const char *name);

/*
 * Compiles query source `src` (`len` bytes) for language `lang`. Returns NULL
 * when the language is unknown (error_type = UINT32_MAX) or the query is
 * invalid (error_type = TSQueryError, error_offset = byte offset in `src`).
 */
YGG_EXPORT YggQuery *ygg_query_new(const char *lang, const char *src,
                                   uint32_t len, uint32_t *error_offset,
                                   uint32_t *error_type);
YGG_EXPORT void ygg_query_delete(YggQuery *query);

YGG_EXPORT uint32_t ygg_query_pattern_count(const YggQuery *query);
YGG_EXPORT uint32_t ygg_query_capture_count(const YggQuery *query);
YGG_EXPORT uint32_t ygg_query_string_count(const YggQuery *query);

/* Name of capture `id` (UTF-8, not NUL-terminated, `*len` bytes). */
YGG_EXPORT const char *ygg_query_capture_name(const YggQuery *query,
                                              uint32_t id, uint32_t *len);

/* String literal `id` used by predicates (not NUL-terminated). */
YGG_EXPORT const char *ygg_query_string_value(const YggQuery *query,
                                              uint32_t id, uint32_t *len);

/*
 * Predicate steps of `pattern` as malloc'd pairs (type, value_id), type being
 * a TSQueryPredicateStepType. NULL when the pattern has no predicates.
 */
YGG_EXPORT uint32_t *ygg_query_predicates(const YggQuery *query,
                                          uint32_t pattern,
                                          uint32_t *out_step_count);

/*
 * Parses `src` (UTF-8, `len` bytes) with the query's language and runs the
 * query over the whole tree. `budget_ms` bounds the CPU time of parsing and of
 * running the query separately (0 = unbounded).
 *
 * Returns a malloc'd array of `*out_record_count` records of YGG_RECORD_SIZE
 * values, grouped by match in the order tree-sitter yields matches:
 *   match_id, pattern_index, capture_index, start_byte, end_byte,
 *   start_row, start_column, end_row, end_column   (columns in bytes)
 * Returns NULL when there are no captures. `*out_flags` gets YGG_FLAG_* bits.
 */
YGG_EXPORT uint32_t *ygg_run(const YggQuery *query, const char *src,
                             uint32_t len, uint32_t budget_ms,
                             uint32_t *out_record_count, uint32_t *out_flags);

/* Debugging aid: the S-expression of the parse tree of `src`, or NULL. */
YGG_EXPORT char *ygg_sexp(const char *lang, const char *src, uint32_t len);

/* Frees memory returned by this API. */
YGG_EXPORT void ygg_free(void *pointer);

#ifdef __cplusplus
}
#endif

#endif
