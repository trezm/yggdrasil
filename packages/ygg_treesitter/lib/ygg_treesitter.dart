/// Tree-sitter backed [SyntaxAnalyzer] for yggdrasil.
///
/// The tree-sitter runtime and the grammars are compiled from source by this
/// package's build hook; run `dart run tool/fetch_grammars.dart` once before
/// the first build.
library;

import 'package:ygg_core/model.dart';

export 'src/analyzer.dart' show TreeSitterAnalyzer;
