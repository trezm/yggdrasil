/// Model plus the analysis engine (diff parsing, change attribution, call
/// graph, forest).
library;

export 'diff.dart';
export 'model.dart';
export 'src/engine/analyze.dart';
export 'src/engine/attribution.dart';
export 'src/engine/block_diff_builder.dart';
export 'src/engine/call_graph.dart';
export 'src/engine/call_resolver.dart';
export 'src/engine/forest.dart';
export 'src/engine/import_match.dart';
export 'src/engine/receiver.dart';
export 'src/engine/test_code.dart';
export 'src/engine/type_index.dart';
