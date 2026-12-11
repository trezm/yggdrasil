#include "ygg_ts.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ygg_languages.h"

struct YggQuery {
  const TSLanguage *language;
  TSQuery *query;
};

typedef struct {
  const TSLanguage *(*function)(void);
  const char *name;
} LanguageEntry;

#define YGG_LANGUAGE_ENTRY(name, function) {function, name},
static const LanguageEntry kLanguages[] = {YGG_LANGUAGES(YGG_LANGUAGE_ENTRY)};
#undef YGG_LANGUAGE_ENTRY

YGG_EXPORT const TSLanguage *ygg_language(const char *name) {
  if (name == NULL) return NULL;
  for (size_t i = 0; i < sizeof(kLanguages) / sizeof(kLanguages[0]); i++) {
    if (strcmp(kLanguages[i].name, name) == 0) return kLanguages[i].function();
  }
  return NULL;
}

YGG_EXPORT YggQuery *ygg_query_new(const char *lang, const char *src,
                                   uint32_t len, uint32_t *error_offset,
                                   uint32_t *error_type) {
  *error_offset = 0;
  *error_type = TSQueryErrorNone;
  const TSLanguage *language = ygg_language(lang);
  if (language == NULL || src == NULL) {
    *error_type = UINT32_MAX;
    return NULL;
  }
  TSQueryError error = TSQueryErrorNone;
  TSQuery *query = ts_query_new(language, src, len, error_offset, &error);
  if (query == NULL) {
    *error_type = (uint32_t)error;
    return NULL;
  }
  YggQuery *result = malloc(sizeof(YggQuery));
  if (result == NULL) {
    ts_query_delete(query);
    *error_type = UINT32_MAX;
    return NULL;
  }
  result->language = language;
  result->query = query;
  return result;
}

YGG_EXPORT void ygg_query_delete(YggQuery *query) {
  if (query == NULL) return;
  ts_query_delete(query->query);
  free(query);
}

YGG_EXPORT uint32_t ygg_query_pattern_count(const YggQuery *query) {
  return ts_query_pattern_count(query->query);
}

YGG_EXPORT uint32_t ygg_query_capture_count(const YggQuery *query) {
  return ts_query_capture_count(query->query);
}

YGG_EXPORT uint32_t ygg_query_string_count(const YggQuery *query) {
  return ts_query_string_count(query->query);
}

YGG_EXPORT const char *ygg_query_capture_name(const YggQuery *query,
                                              uint32_t id, uint32_t *len) {
  return ts_query_capture_name_for_id(query->query, id, len);
}

YGG_EXPORT const char *ygg_query_string_value(const YggQuery *query,
                                              uint32_t id, uint32_t *len) {
  return ts_query_string_value_for_id(query->query, id, len);
}

YGG_EXPORT uint32_t *ygg_query_predicates(const YggQuery *query,
                                          uint32_t pattern,
                                          uint32_t *out_step_count) {
  uint32_t count = 0;
  const TSQueryPredicateStep *steps =
      ts_query_predicates_for_pattern(query->query, pattern, &count);
  *out_step_count = 0;
  if (count == 0) return NULL;
  uint32_t *result = malloc(sizeof(uint32_t) * 2 * (size_t)count);
  if (result == NULL) return NULL;
  for (uint32_t i = 0; i < count; i++) {
    result[2 * i] = (uint32_t)steps[i].type;
    result[2 * i + 1] = steps[i].value_id;
  }
  *out_step_count = count;
  return result;
}

/* CPU-time budget shared by the parse and query progress callbacks. clock()
 * is used because it is plain C11 and available on every target. */
typedef struct {
  clock_t deadline;
  int bounded;
} Budget;

static Budget budget_start(uint32_t budget_ms) {
  Budget budget = {0, 0};
  clock_t now = clock();
  if (budget_ms > 0 && now != (clock_t)-1) {
    budget.deadline =
        now + (clock_t)((double)budget_ms * CLOCKS_PER_SEC / 1000.0);
    budget.bounded = 1;
  }
  return budget;
}

static bool budget_exceeded(const Budget *budget) {
  return budget->bounded && clock() > budget->deadline;
}

static bool parse_progress(TSParseState *state) {
  return budget_exceeded((const Budget *)state->payload);
}

static bool query_progress(TSQueryCursorState *state) {
  return budget_exceeded((const Budget *)state->payload);
}

typedef struct {
  const char *bytes;
  uint32_t length;
} Buffer;

static const char *read_buffer(void *payload, uint32_t byte_index,
                               TSPoint position, uint32_t *bytes_read) {
  (void)position;
  const Buffer *buffer = (const Buffer *)payload;
  if (byte_index >= buffer->length) {
    *bytes_read = 0;
    return "";
  }
  *bytes_read = buffer->length - byte_index;
  return buffer->bytes + byte_index;
}

static TSTree *parse(const TSLanguage *language, const char *src, uint32_t len,
                     Budget *budget) {
  TSParser *parser = ts_parser_new();
  if (parser == NULL) return NULL;
  TSTree *tree = NULL;
  if (ts_parser_set_language(parser, language)) {
    Buffer buffer = {src == NULL ? "" : src, src == NULL ? 0 : len};
    TSInput input = {&buffer, read_buffer, TSInputEncodingUTF8, NULL};
    TSParseOptions options = {budget, parse_progress};
    tree = ts_parser_parse_with_options(parser, NULL, input, options);
  }
  ts_parser_delete(parser);
  return tree;
}

typedef struct {
  uint32_t *values;
  size_t length;
  size_t capacity;
} Records;

static bool records_push(Records *records, const uint32_t *record) {
  if (records->length + YGG_RECORD_SIZE > records->capacity) {
    size_t capacity = records->capacity == 0 ? 64 * YGG_RECORD_SIZE
                                             : records->capacity * 2;
    uint32_t *values = realloc(records->values, capacity * sizeof(uint32_t));
    if (values == NULL) return false;
    records->values = values;
    records->capacity = capacity;
  }
  memcpy(records->values + records->length, record,
         YGG_RECORD_SIZE * sizeof(uint32_t));
  records->length += YGG_RECORD_SIZE;
  return true;
}

YGG_EXPORT uint32_t *ygg_run(const YggQuery *query, const char *src,
                             uint32_t len, uint32_t budget_ms,
                             uint32_t *out_record_count, uint32_t *out_flags) {
  *out_record_count = 0;
  *out_flags = 0;
  if (query == NULL) {
    *out_flags = YGG_FLAG_PARSE_FAILED;
    return NULL;
  }

  Budget parse_budget = budget_start(budget_ms);
  TSTree *tree = parse(query->language, src, len, &parse_budget);
  if (tree == NULL) {
    *out_flags = YGG_FLAG_PARSE_FAILED;
    return NULL;
  }
  TSNode root = ts_tree_root_node(tree);
  uint32_t flags = ts_node_has_error(root) ? YGG_FLAG_HAS_ERROR : 0;

  TSQueryCursor *cursor = ts_query_cursor_new();
  if (cursor == NULL) {
    ts_tree_delete(tree);
    *out_flags = flags | YGG_FLAG_OUT_OF_MEMORY;
    return NULL;
  }
  ts_query_cursor_set_match_limit(cursor, YGG_MATCH_LIMIT);
  Budget query_budget = budget_start(budget_ms);
  TSQueryCursorOptions options = {&query_budget, query_progress};
  ts_query_cursor_exec_with_options(cursor, query->query, root, &options);

  Records records = {NULL, 0, 0};
  TSQueryMatch match;
  while (ts_query_cursor_next_match(cursor, &match)) {
    for (uint16_t i = 0; i < match.capture_count; i++) {
      TSNode node = match.captures[i].node;
      TSPoint start = ts_node_start_point(node);
      TSPoint end = ts_node_end_point(node);
      uint32_t record[YGG_RECORD_SIZE] = {
          match.id,         match.pattern_index,      match.captures[i].index,
          ts_node_start_byte(node), ts_node_end_byte(node), start.row,
          start.column,     end.row,                  end.column,
      };
      if (!records_push(&records, record)) {
        flags |= YGG_FLAG_OUT_OF_MEMORY;
        break;
      }
    }
    if (flags & YGG_FLAG_OUT_OF_MEMORY) break;
  }
  if (ts_query_cursor_did_exceed_match_limit(cursor)) {
    flags |= YGG_FLAG_MATCH_LIMIT;
  }
  if (budget_exceeded(&query_budget)) flags |= YGG_FLAG_QUERY_TIMEOUT;

  ts_query_cursor_delete(cursor);
  ts_tree_delete(tree);
  *out_flags = flags;
  *out_record_count = (uint32_t)(records.length / YGG_RECORD_SIZE);
  return records.values;
}

YGG_EXPORT char *ygg_sexp(const char *lang, const char *src, uint32_t len) {
  const TSLanguage *language = ygg_language(lang);
  if (language == NULL) return NULL;
  Budget budget = budget_start(0);
  TSTree *tree = parse(language, src, len, &budget);
  if (tree == NULL) return NULL;
  char *result = ts_node_string(ts_tree_root_node(tree));
  ts_tree_delete(tree);
  return result;
}

YGG_EXPORT void ygg_free(void *pointer) { free(pointer); }
