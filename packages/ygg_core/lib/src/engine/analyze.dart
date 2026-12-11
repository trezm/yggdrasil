/// Putting it together: from a change source to a [ReviewAnalysis].
library;

import 'dart:async';

import '../model/analysis.dart';
import '../model/block_diff.dart';
import '../model/change_graph.dart';
import '../model/change_set.dart';
import '../model/diff.dart';
import '../model/symbols.dart';
import 'attribution.dart';
import 'block_diff_builder.dart';
import 'call_graph.dart';
import 'call_resolver.dart';
import 'forest.dart';
import 'hunks.dart';
import 'line_diff.dart';

/// Texts above this many UTF-16 code units are not parsed (1.5 MiB).
const maxParsedTextLength = 1536 * 1024;

/// One changed file with everything known about it.
final class AnalyzedFile {
  const AnalyzedFile({
    required this.change,
    this.baseText,
    this.headText,
    this.baseSymbols,
    this.headSymbols,
  });

  final FileChange change;
  final String? baseText, headText;
  final FileSymbols? baseSymbols, headSymbols;
}

/// Whether [file] is shown as a single [BlockKind.file] block: binary, no
/// hunks, no symbols on either side, or no text on either side.
bool analyzedAsWholeFile(AnalyzedFile file) =>
    file.change.isBinary ||
    file.change.hunks.isEmpty ||
    (file.baseSymbols == null && file.headSymbols == null) ||
    (file.baseText == null && file.headText == null);

/// Builds the analysis of [files] (design §1.1–1.4). Pure and synchronous.
///
/// A file whose analysis throws is degraded to a whole-file block and a
/// warning is added; [warnings] are passed through first.
ReviewAnalysis buildAnalysis({
  required ChangeSetInfo info,
  required List<AnalyzedFile> files,
  List<String> warnings = const [],
  CallResolverFactory resolverFactory = NameCallResolver.new,
}) {
  final allWarnings = [...warnings];
  final usedIds = <String>{};
  final attributions = <FileAttribution>[];
  for (final file in files) {
    final language = file.headSymbols?.language ?? file.baseSymbols?.language;
    FileAttribution? attribution;
    if (!analyzedAsWholeFile(file)) {
      try {
        attribution = attributeFile(
          file.change,
          baseSymbols: file.baseSymbols,
          headSymbols: file.headSymbols,
          usedIds: usedIds,
        );
      } on Object catch (e) {
        allWarnings.add('${file.change.path}: analysis failed ($e)');
      }
    }
    attributions.add(
      attribution ??
          attributeWholeFile(file.change, language: language, usedIds: usedIds),
    );
  }

  final withErrors = [
    for (var i = 0; i < files.length; i++)
      if (!attributions[i].isWholeFile &&
          ((files[i].baseSymbols?.hasErrors ?? false) ||
              (files[i].headSymbols?.hasErrors ?? false)))
        files[i].change.path,
  ];
  if (withErrors.isNotEmpty) allWarnings.add(syntaxErrorWarning(withErrors));

  final blockList = [for (final a in attributions) ...a.blocks];
  final edges = resolveCalls(
    blocks: blockList,
    files: [
      for (var i = 0; i < files.length; i++)
        if (!attributions[i].isWholeFile)
          FileCalls.of(
            attributions[i],
            base: files[i].baseSymbols,
            head: files[i].headSymbols,
          ),
    ],
    types: TypeIndex.of([
      for (final f in files) ...[?f.baseSymbols, ?f.headSymbols],
    ]),
    resolverFactory: resolverFactory,
  );
  final graph = ChangeGraph(
    blocks: {for (final b in blockList) b.id: b},
    edges: edges,
  );

  final diffs = <String, BlockDiff>{};
  for (var i = 0; i < files.length; i++) {
    final a = attributions[i];
    try {
      final rows = FileRows.build(a.change, files[i].headText, a.ownerOf);
      for (final block in a.blocks) {
        diffs[block.id] = buildBlockDiff(block, rows);
      }
    } on Object catch (e) {
      allWarnings.add('${a.change.path}: diff could not be built ($e)');
      for (final block in a.blocks) {
        diffs[block.id] = BlockDiff(
          blockId: block.id,
          rows: const [],
          fingerprint: fingerprintRows(const []),
        );
      }
    }
  }

  return ReviewAnalysis(
    info: info,
    files: [for (final f in files) f.change],
    graph: graph,
    forest: buildForest(graph),
    diffs: diffs,
    texts: {
      for (final f in files)
        if (f.baseText != null || f.headText != null)
          f.change.path: FileTexts(base: f.baseText, head: f.headText),
    },
    warnings: allWarnings,
  );
}

/// The most file names [syntaxErrorWarning] lists.
const maxNamedFiles = 5;

/// One warning naming the [paths] whose syntax trees have errors, listing at
/// most [maxNamedFiles] of them.
String syntaxErrorWarning(List<String> paths) {
  final named = paths.take(maxNamedFiles).join(', ');
  final more = paths.length - maxNamedFiles;
  final files = paths.length == 1 ? 'file' : 'files';
  return 'Syntax errors in ${paths.length} $files, results may be '
      'incomplete: $named${more > 0 ? ' and $more more' : ''}';
}

/// Fetches the change set from [source], reads both versions of every
/// non-binary file (at most [concurrency] files at a time), extracts symbols
/// with [analyzer] and calls [buildAnalysis].
///
/// A non-binary file without hunks gets hunks computed with [diffLines] when
/// both of its sides are known and differ; a side the file does not have
/// counts as empty, a side that exists but could not be read is unknown.
///
/// A file that fails to read or parse is degraded to a whole-file block with
/// a warning; failures of [ChangeSource.info] and [ChangeSource.files]
/// propagate.
Future<ReviewAnalysis> analyzeChangeSet({
  required ChangeSource source,
  required SyntaxAnalyzer analyzer,
  void Function(AnalysisProgress progress)? onProgress,
  int concurrency = 6,
}) async {
  if (concurrency < 1) {
    throw ArgumentError.value(concurrency, 'concurrency', 'must be positive');
  }
  void report(AnalysisStage stage, [int completed = 0, int total = 0]) =>
      onProgress?.call(
        AnalysisProgress(stage, completed: completed, total: total),
      );

  report(AnalysisStage.fetchingChanges);
  final info = await source.info();
  final changes = await source.files();
  final n = changes.length;
  // Per file, so the warnings come out in file order whatever the timing.
  final warnings = List.generate(n, (_) => <String>[]);

  // Reading.
  final changeOf = [...changes];
  final baseText = List<String?>.filled(n, null);
  final headText = List<String?>.filled(n, null);
  final failed = List<bool>.filled(n, false);
  var done = 0;
  report(AnalysisStage.readingFiles, 0, n);
  await _forEachBounded(n, concurrency, (i) async {
    final change = changes[i];
    try {
      if (!change.isBinary) {
        final basePath = change.pathOn(DiffSide.base);
        final headPath = change.pathOn(DiffSide.head);
        final texts = await Future.wait([
          basePath == null
              ? Future<String?>.value()
              : source.read(basePath, DiffSide.base),
          headPath == null
              ? Future<String?>.value()
              : source.read(headPath, DiffSide.head),
        ]);
        baseText[i] = texts[0];
        headText[i] = texts[1];
        // Hosts omit the patch of large files. A side that does not exist is
        // empty; a side that exists but could not be read prevents the
        // fallback.
        final b = basePath == null ? '' : texts[0];
        final h = headPath == null ? '' : texts[1];
        if (change.hunks.isEmpty && b != null && h != null && b != h) {
          final hunks = diffLines(b, h);
          final counts = countChanges(hunks);
          changeOf[i] = FileChange(
            path: change.path,
            previousPath: change.previousPath,
            status: change.status,
            hunks: hunks,
            isBinary: change.isBinary,
            additions: counts.additions,
            deletions: counts.deletions,
          );
        }
      }
    } on Object catch (e) {
      failed[i] = true;
      warnings[i].add('${change.path}: could not be read ($e)');
    }
    report(AnalysisStage.readingFiles, ++done, n);
  });

  // Parsing.
  final toParse = [
    for (var i = 0; i < n; i++)
      if (!failed[i] &&
          !changeOf[i].isBinary &&
          changeOf[i].hunks.isNotEmpty &&
          (baseText[i] != null || headText[i] != null))
        i,
  ];
  final baseSymbols = List<FileSymbols?>.filled(n, null);
  final headSymbols = List<FileSymbols?>.filled(n, null);
  done = 0;
  report(AnalysisStage.parsing, 0, toParse.length);
  await _forEachBounded(toParse.length, concurrency, (k) async {
    final i = toParse[k];
    final change = changeOf[i];
    Future<FileSymbols?> parse(DiffSide side, String? text) async {
      final path = change.pathOn(side);
      if (text == null || path == null) return null;
      if (text.length > maxParsedTextLength) {
        warnings[i].add(
          '${change.path}: ${side.name} version too large to parse '
          '(${text.length} characters)',
        );
        return null;
      }
      return analyzer.symbols(path, text);
    }

    try {
      final symbols = await Future.wait([
        parse(DiffSide.base, baseText[i]),
        parse(DiffSide.head, headText[i]),
      ]);
      baseSymbols[i] = symbols[0];
      headSymbols[i] = symbols[1];
    } on Object catch (e) {
      baseSymbols[i] = null;
      headSymbols[i] = null;
      warnings[i].add('${change.path}: could not be parsed ($e)');
    }
    report(AnalysisStage.parsing, ++done, toParse.length);
  });

  report(AnalysisStage.buildingGraph);
  final analysis = buildAnalysis(
    info: info,
    files: [
      for (var i = 0; i < n; i++)
        AnalyzedFile(
          change: changeOf[i],
          baseText: baseText[i],
          headText: headText[i],
          baseSymbols: baseSymbols[i],
          headSymbols: headSymbols[i],
        ),
    ],
    warnings: [for (final w in warnings) ...w],
  );
  report(AnalysisStage.done, n, n);
  return analysis;
}

/// Runs [task] for every index below [count], at most [concurrency] at a
/// time. [task] must not throw.
Future<void> _forEachBounded(
  int count,
  int concurrency,
  Future<void> Function(int index) task,
) async {
  var next = 0;
  Future<void> worker() async {
    while (next < count) {
      await task(next++);
    }
  }

  await Future.wait([
    for (var w = 0; w < concurrency && w < count; w++) worker(),
  ]);
}
