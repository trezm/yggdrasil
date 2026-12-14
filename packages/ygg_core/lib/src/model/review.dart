/// Review comments: local drafts, existing remote comments, and submission.
library;

import 'diff.dart';

/// A line (or line range) of a file's diff, in GitHub's terms.
final class CommentAnchor {
  const CommentAnchor({
    required this.path,
    required this.side,
    required this.line,
    this.startLine,
    this.startSide,
  });

  /// The file's path in the change set ([FileChange.path]) — also for
  /// comments on the base side of a renamed file.
  final String path;

  /// Side and line of the (last) commented line.
  final DiffSide side;
  final int line;

  /// First line of a multi-line comment. Null for single-line comments.
  final int? startLine;
  final DiffSide? startSide;

  bool get isMultiLine => startLine != null;

  Map<String, Object?> toJson() => {
    'path': path,
    'side': side.name,
    'line': line,
    if (startLine != null) 'startLine': startLine,
    if (startSide != null) 'startSide': startSide!.name,
  };

  static CommentAnchor fromJson(Map<String, Object?> json) => CommentAnchor(
    path: json['path']! as String,
    side: DiffSide.values.byName(json['side']! as String),
    line: json['line']! as int,
    startLine: json['startLine'] as int?,
    startSide: json['startSide'] == null
        ? null
        : DiffSide.values.byName(json['startSide']! as String),
  );

  @override
  bool operator ==(Object other) =>
      other is CommentAnchor &&
      other.path == path &&
      other.side == side &&
      other.line == line &&
      other.startLine == startLine &&
      other.startSide == startSide;

  @override
  int get hashCode => Object.hash(path, side, line, startLine, startSide);

  @override
  String toString() =>
      '$path:${startLine == null ? '' : '$startLine-'}$line (${side.name})';
}

/// A comment the reviewer has written but not yet submitted. Lives on disk
/// until the review is submitted.
final class DraftComment {
  const DraftComment({
    required this.id,
    required this.anchor,
    required this.body,
    required this.createdAt,
    this.blockId,
  });

  /// Local unique id.
  final String id;
  final CommentAnchor anchor;
  final String body;

  /// The block the comment was written in (for navigation only).
  final String? blockId;
  final DateTime createdAt;

  DraftComment copyWith({String? body}) => DraftComment(
    id: id,
    anchor: anchor,
    body: body ?? this.body,
    blockId: blockId,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'anchor': anchor.toJson(),
    'body': body,
    if (blockId != null) 'blockId': blockId,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static DraftComment fromJson(Map<String, Object?> json) => DraftComment(
    id: json['id']! as String,
    anchor: CommentAnchor.fromJson(
      (json['anchor']! as Map).cast<String, Object?>(),
    ),
    body: json['body']! as String,
    blockId: json['blockId'] as String?,
    createdAt: DateTime.parse(json['createdAt']! as String),
  );
}

final class ReviewUser {
  const ReviewUser({required this.login, this.avatarUrl});

  final String login;
  final String? avatarUrl;
}

/// A review comment that already exists on the code host.
final class ReviewComment {
  const ReviewComment({
    required this.id,
    required this.path,
    required this.author,
    required this.body,
    required this.createdAt,
    this.anchor,
    this.inReplyToId,
    this.agentName,
    this.severity,
    this.status,
    this.canReply = true,
    this.url,
  });

  final int id;

  /// The top-level comment of the thread this one replies to. Null for the
  /// first comment of a thread.
  final int? inReplyToId;

  /// Optional finding metadata reported by code review agents.
  final String? agentName;
  final String? severity;
  final String? status;
  final bool canReply;

  final String path;

  /// Position in the CURRENT diff. Null when the comment is outdated (the line
  /// it was made on is no longer part of the diff).
  final CommentAnchor? anchor;

  final ReviewUser author;
  final String body;
  final DateTime createdAt;
  final String? url;

  bool get isOutdated => anchor == null;
}

enum ReviewEvent { comment, approve, requestChanges }

/// Everything sent when the reviewer finishes a review.
final class ReviewSubmission {
  const ReviewSubmission({
    required this.commitId,
    required this.event,
    this.body = '',
    this.comments = const [],
    this.selectedText = const {},
  });

  /// Head commit the review applies to ([ChangeSetInfo.headSha]).
  final String commitId;
  final ReviewEvent event;
  final String body;
  final List<DraftComment> comments;

  /// Exact reviewed lines by draft ID for hosts that require code anchors.
  /// Derived at submission time and never persisted with the drafts.
  final Map<String, String> selectedText;
}

final class SubmittedReview {
  const SubmittedReview({this.id, this.url});

  final int? id;
  final String? url;
}

/// Reads and writes review comments on the code host.
abstract interface class ReviewBackend {
  /// All review comments on the pull request, oldest first.
  Future<List<ReviewComment>> listComments();

  /// Creates a review with all [ReviewSubmission.comments] in one request.
  Future<SubmittedReview> submit(ReviewSubmission submission);

  /// Posts a reply to an existing thread immediately (not part of a pending
  /// review).
  Future<ReviewComment> reply({required int inReplyTo, required String body});
}
