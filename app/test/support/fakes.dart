import 'dart:async';

import 'package:ygg_core/ygg_core.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/highlighting.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_services.dart';
import 'package:yggdrasil/src/session/session_store.dart';

/// An in-memory change set: path → (base text, head text); null = absent.
class FakeSource implements ChangeSource {
  FakeSource(
    this.texts, {
    String? headSha,
    this.pullRequest,
    this.title = 'Fake change',
  }) : headSha = headSha ?? 'h' * 40;

  final Map<String, (String?, String?)> texts;
  final String headSha;
  final PullRequestRef? pullRequest;
  final String title;

  @override
  Future<ChangeSetInfo> info() async => ChangeSetInfo(
    title: title,
    baseSha: 'b' * 40,
    headSha: headSha,
    baseLabel: 'main',
    headLabel: 'feature',
    pullRequest: pullRequest,
  );

  @override
  Future<List<FileChange>> files() async => [
    for (final MapEntry(key: path, value: (base, head)) in texts.entries)
      if (base != head)
        FileChange(
          path: path,
          status: base == null
              ? FileStatus.added
              : head == null
              ? FileStatus.removed
              : FileStatus.modified,
          hunks: diffLines(base ?? '', head ?? ''),
        ),
  ];

  @override
  Future<String?> read(String path, DiffSide side) async {
    final t = texts[path];
    return side == DiffSide.base ? t?.$1 : t?.$2;
  }
}

/// A toy language for `.toy` files: `fn name` … `end` defines a function,
/// `name(` anywhere else is a call.
class ToyAnalyzer implements SyntaxAnalyzer {
  static final _open = RegExp(r'^fn (\w+)');
  static final _call = RegExp(r'(\w+)\(');

  @override
  String? languageOf(String path) => path.endsWith('.toy') ? 'toy' : null;

  @override
  Future<FileSymbols?> symbols(String path, String source) async {
    if (languageOf(path) == null) return null;
    final lines = splitLines(source);
    final defs = <SymbolDef>[];
    final calls = <CallRef>[];
    String? name;
    var start = 0;
    for (var i = 0; i < lines.length; i++) {
      final open = _open.firstMatch(lines[i]);
      if (open != null) {
        name = open.group(1);
        start = i + 1;
        continue;
      }
      if (lines[i] == 'end' && name != null) {
        defs.add(
          SymbolDef(
            name: name,
            kind: SymbolKind.function,
            span: LineSpan(start, i + 1),
            nameLine: start,
          ),
        );
        name = null;
        continue;
      }
      for (final m in _call.allMatches(lines[i])) {
        calls.add(
          CallRef(
            name: m.group(1)!,
            line: i + 1,
            column: m.start,
            endColumn: m.start + m.group(1)!.length,
          ),
        );
      }
    }
    return FileSymbols(language: 'toy', defs: defs, calls: calls);
  }

  @override
  Future<FileHighlights?> highlights(String path, String source) async =>
      languageOf(path) == null
      ? null
      : [
          for (final line in splitLines(source))
            [if (line.startsWith('fn ')) const HighlightToken(0, 2, 'keyword')],
        ];
}

/// Highlights `.toy` files with [ToyAnalyzer]; counts calls.
class ToyHighlighter implements Highlighter {
  int calls = 0;
  bool disposed = false;

  @override
  Future<FileHighlights?> highlight(String path, DiffSide side, String text) {
    calls++;
    return ToyAnalyzer().highlights(path, text);
  }

  @override
  void dispose() => disposed = true;
}

/// A loader whose jobs are driven by the test.
class ScriptedLoader implements AnalysisLoader {
  final List<ScriptedJob> jobs = [];

  @override
  AnalysisJob start(
    ReviewTarget target,
    void Function(AnalysisProgress progress) onProgress,
  ) {
    final job = ScriptedJob(onProgress);
    jobs.add(job);
    return job;
  }
}

class ScriptedJob implements AnalysisJob {
  ScriptedJob(this.onProgress);

  final void Function(AnalysisProgress progress) onProgress;
  final _completer = Completer<ReviewAnalysis>();
  bool cancelled = false;

  @override
  Future<ReviewAnalysis> get result => _completer.future;

  @override
  void cancel() => cancelled = true;

  void complete(ReviewAnalysis analysis) => _completer.complete(analysis);
  void fail(Object error) => _completer.completeError(error);
}

/// Analyses [source] with [ToyAnalyzer].
Future<ReviewAnalysis> toyAnalysis(ChangeSource source) =>
    analyzeChangeSet(source: source, analyzer: ToyAnalyzer());

/// A [ReviewBackend] that records what it is asked to do.
class FakeBackend implements ReviewBackend {
  FakeBackend({List<ReviewComment>? comments}) : comments = comments ?? [];

  final List<ReviewComment> comments;
  final List<ReviewSubmission> submissions = [];
  Object? submitError;
  Object? listError;
  Object? replyError;
  int listCalls = 0;

  @override
  Future<List<ReviewComment>> listComments() async {
    listCalls++;
    if (listError case final e?) throw e;
    return [...comments];
  }

  @override
  Future<ReviewComment> reply({
    required int inReplyTo,
    required String body,
  }) async {
    if (replyError case final e?) throw e;
    final root = comments.firstWhere((c) => c.id == inReplyTo);
    final c = ReviewComment(
      id: 900 + comments.length,
      inReplyToId: inReplyTo,
      path: root.path,
      anchor: root.anchor,
      author: const ReviewUser(login: 'me'),
      body: body,
      createdAt: DateTime.utc(2026, 12, 11),
    );
    comments.add(c);
    return c;
  }

  @override
  Future<SubmittedReview> submit(ReviewSubmission submission) async {
    submissions.add(submission);
    if (submitError case final e?) throw e;
    return const SubmittedReview(
      id: 7,
      url: 'https://github.com/o/r/pull/1#pullrequestreview-7',
    );
  }
}

/// Services around [loader] with an in-memory store and no delay.
SessionServices fakeServices({
  required AnalysisLoader loader,
  ReviewBackend? backend,
  SessionStore? store,
  Highlighter? highlighter,
  void Function()? onClose,
}) => SessionServices(
  loader: loader,
  store: store ?? MemorySessionStore(),
  highlighter: highlighter ?? ToyHighlighter(),
  backend: backend,
  clock: () => DateTime.utc(2026, 12, 11, 12),
  saveDelay: Duration.zero,
  onClose: onClose,
);
