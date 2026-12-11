/// The demo mode: the built-in sample review with a backend that keeps
/// everything in memory.
library;

import 'dart:async';

import 'package:ygg_core/model.dart';

import '../sample/sample_analysis.dart';
import 'analysis_loader.dart';
import 'highlighting.dart';
import 'review_spec.dart';
import 'session_services.dart';
import 'session_store.dart';

/// Services for the sample review: nothing leaves the process and nothing is
/// persisted.
SessionServices sampleServices({DateTime Function() clock = DateTime.now}) {
  final sample = buildSampleReview();
  return SessionServices(
    loader: _SampleLoader(sample.analysis),
    store: MemorySessionStore(),
    highlighter: _SampleHighlighter(sample),
    backend: DemoReviewBackend(sample.comments, clock: clock),
    initialSnapshot: SessionSnapshot(drafts: sample.drafts),
    clock: clock,
  );
}

final class _SampleLoader implements AnalysisLoader {
  const _SampleLoader(this._analysis);

  final ReviewAnalysis _analysis;

  @override
  AnalysisJob start(
    ReviewTarget target,
    void Function(AnalysisProgress progress) onProgress,
  ) => _ReadyJob(_analysis);
}

final class _ReadyJob implements AnalysisJob {
  _ReadyJob(ReviewAnalysis analysis) : result = Future.value(analysis);

  @override
  final Future<ReviewAnalysis> result;

  @override
  void cancel() {}
}

final class _SampleHighlighter implements Highlighter {
  const _SampleHighlighter(this._sample);

  final SampleReview _sample;

  @override
  Future<FileHighlights?> highlight(
    String path,
    DiffSide side,
    String text,
  ) async => switch (side) {
    DiffSide.base => _sample.baseHighlights[path],
    DiffSide.head => _sample.headHighlights[path],
  };

  @override
  void dispose() {}
}

/// A [ReviewBackend] that accepts everything and sends nothing.
final class DemoReviewBackend implements ReviewBackend {
  DemoReviewBackend(
    List<ReviewComment> comments, {
    DateTime Function() clock = DateTime.now,
  }) : _comments = [...comments],
       _clock = clock;

  final List<ReviewComment> _comments;
  final DateTime Function() _clock;
  int _nextId = 1000000;

  static const _you = ReviewUser(login: 'you');

  @override
  Future<List<ReviewComment>> listComments() async => [..._comments];

  @override
  Future<ReviewComment> reply({
    required int inReplyTo,
    required String body,
  }) async {
    final root = _comments.firstWhere((c) => c.id == inReplyTo);
    final comment = ReviewComment(
      id: _nextId++,
      inReplyToId: inReplyTo,
      path: root.path,
      anchor: root.anchor,
      author: _you,
      body: body,
      createdAt: _clock(),
    );
    _comments.add(comment);
    return comment;
  }

  @override
  Future<SubmittedReview> submit(ReviewSubmission submission) async {
    for (final draft in submission.comments) {
      _comments.add(
        ReviewComment(
          id: _nextId++,
          path: draft.anchor.path,
          anchor: draft.anchor,
          author: _you,
          body: draft.body,
          createdAt: _clock(),
        ),
      );
    }
    return const SubmittedReview();
  }
}
