import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'analysis_loader.dart';
import 'comment_index.dart';
import 'error_text.dart';
import 'highlighting.dart';
import 'review_export.dart';
import 'review_spec.dart';
import 'session_services.dart';
import 'session_state.dart';
import 'session_store.dart';

export 'session_state.dart';

/// The single source of truth for one open review: loading, the analysis,
/// selection, viewed marks, drafts, existing comments, highlights and
/// submission.
class ReviewSession extends ChangeNotifier {
  ReviewSession({required ReviewTarget target, required this.services})
    : _target = target;

  ReviewTarget _target;
  ReviewTarget get target => _target;
  final SessionServices services;

  ReviewSpec get spec => target.spec;

  late final HighlightCache _highlights = HighlightCache(
    services.highlighter,
    onReady: _notify,
  );
  AnalysisJob? _job;
  bool _started = false;
  bool _disposed = false;
  bool _restored = false;
  Timer? _saveTimer;
  int _draftSeq = 0;

  LoadPhase _phase = LoadPhase.loading;
  AnalysisProgress? _progress;
  ErrorText? _loadError;
  ReviewAnalysis? _analysis;
  CommentIndex? _index;
  Map<String, FileChange> _files = const {};

  String? _selected;
  final Map<String, String> _viewed = {};
  final List<DraftComment> _drafts = [];
  String _body = '';

  List<ReviewComment> _comments = const [];
  int _commentsGeneration = 0;
  bool _commentsLoading = false;
  ErrorText? _commentsError;
  String? _saveError;

  SubmitState _submit = const SubmitIdle();

  Set<String>? _viewedIds;
  Map<String, int>? _draftCounts;
  Map<String, int>? _threadCounts;
  List<DraftComment>? _orphaned;

  // ---------------------------------------------------------------- loading

  /// Whether the analysis is being (re)loaded.
  LoadPhase get phase => _phase;

  /// Progress of the running load, if any.
  AnalysisProgress? get progress => _progress;

  /// Why the last load failed. When a reload fails, [analysis] still holds
  /// the previous result.
  ErrorText? get loadError => _loadError;

  /// The latest successful analysis.
  ReviewAnalysis? get analysis => _analysis;

  /// Whether a load runs while a previous analysis is shown.
  bool get isReloading => _phase == LoadPhase.loading && _analysis != null;

  bool get isEntire => spec is EntireSpec;
  String? get entireAccount => switch (services.backend) {
    EntireReviewBackend(:final account) => account,
    _ => null,
  };
  String? blockFor(ReviewComment comment) =>
      comment.anchor == null ? null : _index?.blockOf(comment.anchor!);

  /// Remote reviews can be submitted. Local Git ranges are exported.
  bool get hasBackend => services.backend != null;

  /// Whether lines outside hunks accept comments (local reviews).
  bool get allowCommentsOutsideHunks => !hasBackend;

  /// Restores persisted state and starts loading. Idempotent.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    unawaited(_restore());
    _load();
  }

  /// Re-fetches and re-analyses. Selection, drafts and viewed marks are kept.
  void reload() {
    if (_disposed) return;
    _load();
  }

  /// Keep the open diff, selection and drafts when a credential rotates.
  /// A running analysis isolate has a copy of the old token, so restart it.
  void updateToken(String token) {
    if (_disposed || spec is! PullRequestSpec || token == target.token) return;
    _target = ReviewTarget(spec, token: token);
    services.onTokenChanged?.call(token);
    if (_job != null || _loadError?.remedy == ErrorRemedy.signIn) {
      reload();
    } else if (_commentsError?.remedy == ErrorRemedy.signIn) {
      unawaited(loadComments());
    }
  }

  Future<void> _restore() async {
    final key = spec.storageKey;
    final snapshot = key == null
        ? services.initialSnapshot
        : await services.store.load(key);
    if (_disposed) return;
    final added = [..._drafts];
    _drafts
      ..clear()
      ..addAll(snapshot.drafts)
      ..addAll(added.where((d) => !snapshot.drafts.any((s) => s.id == d.id)));
    _viewed.addAll({...snapshot.viewed, ..._viewed});
    if (_body.isEmpty) _body = snapshot.body;
    _restored = true;
    _invalidate();
    if (added.isNotEmpty) _scheduleSave();
    _notify();
  }

  void _load() {
    _job?.cancel();
    _phase = LoadPhase.loading;
    _progress = null;
    _loadError = null;
    _notify();
    late final AnalysisJob job;
    job = services.loader.start(target, (p) {
      if (_job != job || _disposed) return;
      _progress = p;
      _notify();
    });
    _job = job;
    job.result.then(
      (analysis) {
        if (_job != job || _disposed) return;
        _job = null;
        _setAnalysis(analysis);
      },
      onError: (Object e) {
        if (_job != job || _disposed) return;
        _job = null;
        _phase = LoadPhase.failed;
        _loadError = describeError(e, secret: target.token);
        _notify();
      },
    );
  }

  void _setAnalysis(ReviewAnalysis analysis) {
    if (isEntire && _analysis?.info.headSha != analysis.info.headSha) {
      _comments = const [];
    }
    _analysis = analysis;
    _index = CommentIndex(
      analysis,
      allowOutsideHunks: allowCommentsOutsideHunks,
      headOnly: isEntire,
    );
    _files = {for (final f in analysis.files) f.path: f};
    _highlights.clear();
    if (_selected == null || !analysis.graph.blocks.containsKey(_selected)) {
      _selected = analysis.forest.roots.firstOrNull?.blockId;
    }
    _phase = LoadPhase.ready;
    _progress = null;
    _invalidate();
    _notify();
    if (hasBackend) unawaited(loadComments());
    if (spec.storageKey != null) {
      unawaited(
        services.store.addRecentReview(
          RecentReview(
            spec: spec,
            title: analysis.info.title,
            openedAt: services.clock(),
          ),
        ),
      );
    }
  }

  /// Non-fatal problems: analysis warnings, failure to load comments or to
  /// save drafts.
  List<String> get warnings => [
    ...?_analysis?.warnings,
    if (_commentsError case final e?)
      'Existing comments could not be loaded: ${e.message}',
    ?_saveError,
  ];

  // -------------------------------------------------------------- selection

  /// The block shown in the diff pane.
  String? get selectedBlockId => _selected;

  /// Shows block [id].
  void select(String id) {
    if (_selected == id ||
        !(_analysis?.graph.blocks.containsKey(id) ?? false)) {
      return;
    }
    _selected = id;
    _notify();
  }

  /// The changed file a block belongs to.
  FileChange? fileOf(ChangeBlock block) => _files[block.path];

  /// Highlights of [block]'s file on [side]; null until computed (listeners
  /// are notified then) or when unsupported.
  FileHighlights? highlightsFor(ChangeBlock block, DiffSide side) {
    final analysis = _analysis;
    final file = _files[block.path];
    if (analysis == null || file == null) return null;
    return _highlights.get(analysis, file, side);
  }

  // ----------------------------------------------------------------- viewed

  /// Blocks whose viewed mark matches their current fingerprint.
  Set<String> get viewedIds => _viewedIds ??= {
    for (final MapEntry(:key, :value) in _viewed.entries)
      if (_analysis?.diffs[key]?.fingerprint == value) key,
  };

  bool isViewed(String blockId) => viewedIds.contains(blockId);

  /// Marks block [blockId] as viewed at its current fingerprint, or clears
  /// the mark.
  void setViewed(String blockId, bool viewed) {
    final fingerprint = _analysis?.diffs[blockId]?.fingerprint;
    if (fingerprint == null) return;
    if (viewed) {
      _viewed[blockId] = fingerprint;
    } else {
      _viewed.remove(blockId);
    }
    _changed();
  }

  // ----------------------------------------------------------------- drafts

  /// All pending comments, oldest first, including orphaned ones.
  List<DraftComment> get drafts => List.unmodifiable(_drafts);

  /// Drafts whose anchor is not on a commentable row of the current
  /// analysis. Kept, but never submitted or exported.
  List<DraftComment> get orphanedDrafts => _orphaned ??= [
    if (_index case final index?)
      for (final d in _drafts)
        if (!index.isPostable(d.anchor)) d,
  ];

  /// Drafts that will be submitted or exported.
  List<DraftComment> get postableDrafts {
    final orphaned = orphanedDrafts.toSet();
    return [
      for (final d in _drafts)
        if (!orphaned.contains(d)) d,
    ];
  }

  /// Pending comments per block id (orphaned drafts are not counted).
  Map<String, int> get draftCounts =>
      _draftCounts ??= _countBlocks(postableDrafts.map((d) => d.anchor));

  /// Existing threads per block id.
  Map<String, int> get threadCounts => _threadCounts ??= _countBlocks([
    for (final c in _comments)
      if (c.inReplyToId == null && c.anchor != null) c.anchor!,
  ]);

  Map<String, int> _countBlocks(Iterable<CommentAnchor> anchors) {
    final counts = <String, int>{};
    final index = _index;
    if (index == null) return counts;
    for (final a in anchors) {
      final block = index.blockOf(a);
      if (block != null) counts[block] = (counts[block] ?? 0) + 1;
    }
    return counts;
  }

  /// Adds a pending comment and returns it.
  DraftComment addDraft(CommentAnchor anchor, String body, {String? blockId}) {
    final now = services.clock();
    final draft = DraftComment(
      id: 'd${now.microsecondsSinceEpoch}-${_draftSeq++}',
      anchor: anchor,
      body: body,
      blockId: blockId ?? _index?.blockOf(anchor),
      createdAt: now,
    );
    _drafts.add(draft);
    _changed();
    return draft;
  }

  void updateDraft(String id, String body) {
    final i = _drafts.indexWhere((d) => d.id == id);
    if (i < 0) return;
    _drafts[i] = _drafts[i].copyWith(body: body);
    _changed();
  }

  void deleteDraft(String id) {
    final before = _drafts.length;
    _drafts.removeWhere((d) => d.id == id);
    if (_drafts.length != before) _changed();
  }

  /// The review's overall comment.
  String get reviewBody => _body;
  set reviewBody(String value) {
    if (value == _body) return;
    _body = value;
    _changed(invalidate: false);
  }

  // --------------------------------------------------------------- comments

  /// Existing review comments, oldest first.
  List<ReviewComment> get comments => _comments;
  bool get commentsLoading => _commentsLoading;
  ErrorText? get commentsError => _commentsError;

  /// (Re)loads existing comments. A failure is recorded as a warning.
  Future<void> loadComments() async {
    final backend = services.backend;
    if (backend == null || _disposed) return;
    final generation = ++_commentsGeneration;
    _commentsLoading = true;
    _notify();
    try {
      final comments = await backend.listComments();
      if (_disposed || generation != _commentsGeneration) return;
      _comments = comments;
      _commentsError = null;
    } on Object catch (e) {
      if (_disposed || generation != _commentsGeneration) return;
      _commentsError = describeError(e, secret: target.token);
    }
    _commentsLoading = false;
    _threadCounts = null;
    _notify();
  }

  /// Posts a reply to the thread of [rootId] immediately. Throws
  /// [ReplyFailedException] with a readable message on failure.
  Future<void> reply(int rootId, String body) async {
    final backend = services.backend;
    if (backend == null) return;
    final ReviewComment comment;
    try {
      comment = await backend.reply(inReplyTo: rootId, body: body);
    } on Object catch (e) {
      throw ReplyFailedException(describeError(e, secret: target.token));
    }
    if (_disposed) return;
    _comments = [..._comments, comment];
    _threadCounts = null;
    _notify();
  }

  // ------------------------------------------------------------- submission

  SubmitState get submitState => _submit;

  /// Submits the review with all postable drafts against the analysed head
  /// commit. On success the sent drafts and the body are cleared and the
  /// comments are reloaded; on failure everything is kept.
  Future<void> submit(ReviewEvent event, String body) async {
    final backend = services.backend;
    final analysis = _analysis;
    if (backend == null || analysis == null || _submit is SubmitInProgress) {
      return;
    }
    reviewBody = body;
    final sent = postableDrafts;
    _submit = const SubmitInProgress();
    _notify();
    try {
      final result = await backend.submit(
        ReviewSubmission(
          commitId: analysis.info.headSha,
          event: event,
          body: body,
          comments: sent,
          selectedText: {
            if (isEntire)
              for (final draft in sent)
                draft.id: ?_index?.selectedHeadText(analysis, draft.anchor),
          },
        ),
      );
      if (_disposed) return;
      final ids = {for (final d in sent) d.id};
      _drafts.removeWhere((d) => ids.contains(d.id));
      _body = '';
      _submit = SubmitSucceeded(review: result, commentCount: sent.length);
      _changed();
      _flush();
      unawaited(loadComments());
    } on Object catch (e) {
      if (_disposed) return;
      if (e is EntireDecisionFailed) {
        _drafts.removeWhere(sent.contains);
        _changed();
        _flush();
        unawaited(loadComments());
      }
      _submit = SubmitFailed(
        describeError(e, secret: target.token),
        partial: e is EntireDecisionFailed,
      );
      _notify();
    }
  }

  /// Returns the submit state to idle (after its result was shown).
  void acknowledgeSubmit() {
    if (_submit is SubmitInProgress || _submit is SubmitIdle) return;
    _submit = const SubmitIdle();
    _notify();
  }

  /// The review as Markdown (local reviews). Orphaned drafts are left out.
  String exportMarkdown() {
    final analysis = _analysis;
    final index = _index;
    if (analysis == null || index == null) return '';
    return exportReviewMarkdown(
      analysis: analysis,
      index: index,
      label: spec.label,
      body: _body,
      comments: postableDrafts,
    );
  }

  // ------------------------------------------------------------ persistence

  void _invalidate() {
    _viewedIds = null;
    _draftCounts = null;
    _threadCounts = null;
    _orphaned = null;
  }

  void _changed({bool invalidate = true}) {
    if (invalidate) _invalidate();
    _scheduleSave();
    _notify();
  }

  SessionSnapshot get _snapshot =>
      SessionSnapshot(drafts: [..._drafts], viewed: {..._viewed}, body: _body);

  void _scheduleSave() {
    if (spec.storageKey == null || !_restored || _disposed) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(services.saveDelay, _flush);
  }

  void _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final key = spec.storageKey;
    if (key == null || !_restored) return;
    services.store
        .save(key, _snapshot)
        .then(
          (_) {
            if (_saveError == null || _disposed) return;
            _saveError = null;
            _notify();
          },
          onError: (Object e) {
            if (_disposed) return;
            _saveError =
                'Drafts could not be saved: ${describeError(e).message}';
            _notify();
          },
        );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) _flush();
    _disposed = true;
    _job?.cancel();
    _job = null;
    _highlights.dispose();
    services.close();
    super.dispose();
  }
}

/// A reply could not be posted.
class ReplyFailedException implements Exception {
  const ReplyFailedException(this.error);

  final ErrorText error;

  @override
  String toString() => error.message;
}
