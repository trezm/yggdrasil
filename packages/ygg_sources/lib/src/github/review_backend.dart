/// Review comments of a GitHub pull request.
library;

import 'package:ygg_core/model.dart';

import 'api.dart';
import 'change_source.dart';
import 'json.dart';

/// A [ReviewBackend] for one GitHub pull request.
class GitHubReviewBackend implements ReviewBackend {
  /// Throws [ArgumentError] when [pullRequest] is not on [api]'s host.
  GitHubReviewBackend(this.api, this.pullRequest) {
    checkSameHost(api, pullRequest);
  }

  final GitHubApi api;
  final PullRequestRef pullRequest;

  String get _pull => '${repoApiPath(pullRequest)}/pulls/${pullRequest.number}';

  /// All review comments, oldest first. Comments whose line is no longer part
  /// of the diff (GitHub reports `line: null`) have no anchor.
  @override
  Future<List<ReviewComment>> listComments() async {
    final items = await api.getPaginated(
      '$_pull/comments',
      query: {'sort': 'created', 'direction': 'asc'},
    );
    final comments = [
      for (final item in Json.list(items, 'review comments'))
        reviewCommentFromJson(item),
    ];
    // Stable: equal timestamps keep GitHub's order.
    return _stableSortByCreation(comments);
  }

  static List<ReviewComment> _stableSortByCreation(List<ReviewComment> list) {
    final indexed = list.indexed.toList()
      ..sort((a, b) {
        final byTime = a.$2.createdAt.compareTo(b.$2.createdAt);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    return [for (final (_, c) in indexed) c];
  }

  /// Creates a submitted (not pending) review with all draft comments in one
  /// request. A rejected comment fails the whole request with a
  /// `GitHubValidationException` carrying GitHub's messages.
  @override
  Future<SubmittedReview> submit(ReviewSubmission submission) async {
    final event = switch (submission.event) {
      ReviewEvent.comment => 'COMMENT',
      ReviewEvent.approve => 'APPROVE',
      ReviewEvent.requestChanges => 'REQUEST_CHANGES',
    };
    // GitHub requires a body for REQUEST_CHANGES and for COMMENT reviews
    // without inline comments; elsewhere an empty body is left out so that
    // the review shows no empty text.
    final bodyOptional =
        submission.event == ReviewEvent.approve ||
        (submission.event == ReviewEvent.comment &&
            submission.comments.isNotEmpty);
    final payload = <String, Object?>{
      'commit_id': submission.commitId,
      'event': event,
      if (submission.body.isNotEmpty || !bodyOptional) 'body': submission.body,
      'comments': [for (final c in submission.comments) _draftJson(c)],
    };
    final json = Json.of(
      await api.postJson('$_pull/reviews', payload),
      'review',
    );
    return SubmittedReview(
      id: json.optInt('id'),
      url: json.optString('html_url'),
    );
  }

  static Map<String, Object?> _draftJson(DraftComment draft) {
    final anchor = draft.anchor;
    final startLine = anchor.startLine;
    final startSide = anchor.startSide ?? anchor.side;
    final multiLine =
        startLine != null &&
        (startLine != anchor.line || startSide != anchor.side);
    return {
      'path': anchor.path,
      'body': draft.body,
      'line': anchor.line,
      'side': githubSide(anchor.side),
      if (multiLine) 'start_line': startLine,
      if (multiLine) 'start_side': githubSide(startSide),
    };
  }

  /// Replies to the thread of the top-level comment [inReplyTo].
  @override
  Future<ReviewComment> reply({
    required int inReplyTo,
    required String body,
  }) async {
    final json = await api.postJson('$_pull/comments/$inReplyTo/replies', {
      'body': body,
    });
    return reviewCommentFromJson(Json.of(json, 'review comment'));
  }
}

/// `LEFT` / `RIGHT` for [side].
String githubSide(DiffSide side) => switch (side) {
  DiffSide.base => 'LEFT',
  DiffSide.head => 'RIGHT',
};

DiffSide? _diffSide(String? side) => switch (side) {
  'LEFT' => DiffSide.base,
  'RIGHT' => DiffSide.head,
  _ => null,
};

/// Maps a pull request review comment of the REST API.
ReviewComment reviewCommentFromJson(Json json) {
  final path = json.string('path');
  final line = json.optInt('line');
  final side = _diffSide(json.optString('side'));
  final startLine = json.optInt('start_line');
  final user = json.optObject('user');
  return ReviewComment(
    id: json.integer('id'),
    inReplyToId: json.optInt('in_reply_to_id'),
    path: path,
    anchor: line == null
        ? null
        : CommentAnchor(
            path: path,
            side: side ?? DiffSide.head,
            line: line,
            startLine: startLine,
            startSide: startLine == null
                ? null
                : _diffSide(json.optString('start_side')) ?? side,
          ),
    // GitHub returns `user: null` for deleted accounts and shows them as
    // "ghost".
    author: ReviewUser(
      login: user?.optString('login') ?? 'ghost',
      avatarUrl: user?.optString('avatar_url'),
    ),
    body: json.optString('body') ?? '',
    createdAt: json.dateTime('created_at'),
    url: json.optString('html_url'),
  );
}
