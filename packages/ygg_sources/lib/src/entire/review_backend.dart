import 'package:http/http.dart' as http;
import 'package:ygg_core/model.dart';

import 'cli.dart';

/// Inline publication and approval are separate Entire transactions.
/// Only confirmed inline drafts can be retired on partial success.
final class EntireDecisionFailed extends EntireException {
  const EntireDecisionFailed([String? reason])
    : super(
        reason ??
            'Your inline comments were published. Entire did not confirm the decision. Check the Change before retrying the decision.',
      );
}

String _id(Object? value) {
  if (value is! String || !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(value)) {
    throw const EntireException(
      'Entire returned an invalid review identifier.',
    );
  }
  return value;
}

final class EntireReviewBackend implements ReviewBackend {
  EntireReviewBackend(this.client, this.ref, {this.cli = const EntireCli()});
  final http.Client client;
  final EntireChangeRef ref;
  final EntireCli cli;

  // The shared UI uses integer thread IDs. Allocate a stable local handle per
  // opaque Entire ID, with no hash collisions or truncated ULIDs.
  final _handles = <String, int>{};
  final _discussions = <int, String>{};
  String? _account;
  String? get account => _account;

  int _handle(String id) => _handles.putIfAbsent(id, () => _handles.length + 1);

  Future<EntireApi> _connect() async {
    final user = await cli.account();
    _account ??= user;
    if (user != _account) {
      throw const EntireException(
        'Your Entire account changed. Reopen the Change to continue.',
      );
    }
    return EntireApi.connect(client, ref, cli);
  }

  ReviewComment _comment(Map<String, dynamic> c) {
    final id = _handle('comment/${_id(c['id'])}');
    final location = object(c['location']);
    final path = location['file_path'] as String? ?? '';
    final start = location['start_line'] as int?;
    final end = location['end_line'] as int? ?? start;
    final current = const [null, 'current'].contains(c['stale_outcome']);
    final anchored =
        current &&
        path.isNotEmpty &&
        start != null &&
        start > 0 &&
        end != null &&
        end >= start &&
        const ['line', 'range'].contains(location['granularity']);
    final agent = c['source']?['agent']?['name'] as String?;
    final actor =
        c['actor_display_name'] as String? ??
        c['actor_id'] as String? ??
        'Entire';
    return ReviewComment(
      id: id,
      path: path,
      anchor: anchored
          ? CommentAnchor(
              path: path,
              side: DiffSide.head,
              line: end,
              startLine: start == end ? null : start,
            )
          : null,
      author: ReviewUser(login: agent ?? actor),
      body: c['body'] as String? ?? '',
      createdAt: DateTime.parse(string(c['created_at'])),
      agentName: agent,
      severity: c['severity'] as String?,
      status: current ? c['status'] as String? : 'outdated',
      canReply: c['discussion_id'] != null,
    );
  }

  ReviewComment _message(Map<String, dynamic> data, int root) => ReviewComment(
    id: _handle('message/${_id(data['id'])}'),
    inReplyToId: root,
    path: '',
    author: ReviewUser(login: string(data['author'])),
    body: string(data['body']),
    createdAt: DateTime.parse(string(data['created_at'])),
  );

  @override
  Future<List<ReviewComment>> listComments() async {
    final api = await _connect();
    final comments = <ReviewComment>[];
    final discussions = <int, String>{};
    final seen = <String>{};
    String? cursor;
    do {
      final page = await api.requestJson(
        '${api.change}/reviews/comments',
        query: {'cursor': ?cursor},
      );
      for (final c in objects(page['comments'])) {
        final root = _comment(c);
        comments.add(root);
        if (!root.canReply) continue;
        final discussion = _id(c['discussion_id']);
        discussions[root.id] = discussion;
        if (c['discussion_message_count'] == 0) continue;
        final data = await api.requestJson(
          '${api.change}/discussions/$discussion',
        );
        for (final message in objects(data['messages'])) {
          comments.add(_message(message, root.id));
          for (final reply in objects(message['replies'] ?? const [])) {
            comments.add(_message(reply, root.id));
          }
        }
      }
      cursor = page['next_cursor'] as String?;
      if (cursor == null || cursor.isEmpty) break;
      if (!seen.add(cursor)) {
        throw const EntireException(
          'Entire returned a duplicate comments page.',
        );
      }
    } while (true);
    _discussions
      ..clear()
      ..addAll(discussions);
    return comments..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  @override
  Future<ReviewComment> reply({
    required int inReplyTo,
    required String body,
  }) async {
    final discussion = _discussions[inReplyTo];
    if (discussion == null) {
      throw const EntireException('Reload the Change to find this discussion.');
    }
    final api = await _connect();
    final result = await api.requestJson(
      '${api.change}/discussions/$discussion/messages',
      post: {'body': body},
    );
    return _message(object(result['message']), inReplyTo);
  }

  Map<String, Object?> _draft(DraftComment draft, String? selectedText) {
    final a = draft.anchor;
    if (a.side != DiffSide.head ||
        a.startSide == DiffSide.base ||
        a.line < 1 ||
        (a.startLine != null && (a.startLine! < 1 || a.startLine! > a.line))) {
      throw const EntireException(
        'Entire comments must refer to lines on the new side of the diff.',
      );
    }
    final start = a.startLine ?? a.line;
    final range = start != a.line;
    if (selectedText == null ||
        selectedText.trim().isEmpty ||
        '\n'.allMatches(selectedText).length != a.line - start) {
      final location = '${a.path}:$start${range ? '-${a.line}' : ''}';
      throw EntireException(
        'Entire needs the selected code for $location. Move the comment to a nonblank line or a continuous range in the new diff.',
      );
    }
    return {
      'client_id': draft.id,
      'body': draft.body,
      'location': {
        'file_path': a.path,
        'granularity': range ? 'range' : 'line',
        'start_line': start,
        if (range) 'end_line': a.line,
        'selected_text': selectedText,
      },
    };
  }

  @override
  Future<SubmittedReview> submit(ReviewSubmission submission) async {
    final head = sha(submission.commitId);
    final decision = submission.event != ReviewEvent.comment;
    final comments = [
      for (final draft in submission.comments)
        _draft(draft, submission.selectedText[draft.id]),
    ];
    final api = await _connect();
    final detail = await api.detail();
    if (detail['head_sha'] != head) {
      throw const EntireException(
        'The Change advanced or has no current revision. Reload before submitting.',
      );
    }
    if (decision) {
      final restriction = EntireApi.decisionRestriction(
        detail,
        requestChanges: submission.event == ReviewEvent.requestChanges,
      );
      if (restriction != null) {
        throw EntireException(
          'Entire cannot record this decision because $restriction. Reload or choose Comment to leave feedback.',
        );
      }
    }
    if (comments.isNotEmpty || !decision) {
      final started = await api.requestJson(
        '${api.change}/reviews',
        post: {'head_sha': head},
      );
      if (started['head_sha'] != head) {
        throw const EntireException(
          'Entire opened another revision. Reload before submitting.',
        );
      }
      final limit = started['limits']?['max_comments_per_batch'] as int?;
      if (limit != null && comments.length > limit) {
        throw EntireException(
          'Entire accepts at most $limit comments per review.',
        );
      }
      final id = _id(started['review_id']);
      final published = await api.requestJson(
        '${api.change}/reviews/$id/comments',
        post: {
          'comments': comments,
          if (!decision && submission.body.isNotEmpty)
            'summary': submission.body,
        },
      );
      final results = objects(published['results'] ?? const []).toList();
      final expected = {for (final c in submission.comments) c.id};
      if (published['review']?['id'] != id ||
          results.length != comments.length ||
          results.any(
            (r) =>
                r['error'] != null ||
                r['comment'] == null ||
                !expected.remove(r['client_id']),
          ) ||
          expected.isNotEmpty) {
        throw const EntireException(
          'Entire did not confirm the full review. Check it before retrying.',
        );
      }
    }
    if (decision) {
      try {
        final response = await api.requestJson(
          '${api.change}/approvals',
          post: {
            'event': submission.event == ReviewEvent.approve
                ? 'approve'
                : 'request_changes',
            'expected_head_sha': head,
            if (submission.body.isNotEmpty) 'body': submission.body,
          },
        );
        if (response['ok'] != true) {
          throw const EntireException(
            'Entire did not confirm the review decision.',
          );
        }
      } on Object catch (error) {
        if (comments.isNotEmpty) {
          throw EntireDecisionFailed(
            error is EntireException ? error.message : null,
          );
        }
        rethrow;
      }
    }
    return SubmittedReview(url: ref.url);
  }
}
