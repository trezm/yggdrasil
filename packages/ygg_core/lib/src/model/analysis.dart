/// The complete, plain-data result of analysing a change set. The UI renders
/// this and nothing else.
library;

import 'block_diff.dart';
import 'change_graph.dart';
import 'change_set.dart';
import 'diff.dart';

/// Both versions of a changed file's text.
final class FileTexts {
  const FileTexts({this.base, this.head});

  final String? base;
  final String? head;

  String? on(DiffSide side) => side == DiffSide.base ? base : head;
}

enum AnalysisStage {
  fetchingChanges,
  readingFiles,
  parsing,
  buildingGraph,
  done,
}

final class AnalysisProgress {
  const AnalysisProgress(this.stage, {this.completed = 0, this.total = 0});

  final AnalysisStage stage;

  /// Files processed / to process in the current stage (0 when not countable).
  final int completed;
  final int total;
}

final class ReviewAnalysis {
  const ReviewAnalysis({
    required this.info,
    required this.files,
    required this.graph,
    required this.forest,
    required this.diffs,
    this.texts = const {},
    this.warnings = const [],
  });

  final ChangeSetInfo info;

  /// All changed files, in the order the source returned them.
  final List<FileChange> files;

  final ChangeGraph graph;
  final ChangeForest forest;

  /// The diff rows of every block, by block id.
  final Map<String, BlockDiff> diffs;

  /// File contents by [FileChange.path]. Only files that were read.
  final Map<String, FileTexts> texts;

  /// Human-readable, non-fatal problems (unreadable file, parse failure, ...).
  final List<String> warnings;
}
