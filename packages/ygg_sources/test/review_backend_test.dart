import 'dart:convert';

import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/mock_github.dart';

const _api = 'https://api.github.com/repos/acme/rocket/pulls/7';
const _ref = PullRequestRef(owner: 'acme', repo: 'rocket', number: 7);

Map<String, Object?> _comment({
  required int id,
  required String createdAt,
  int? line,
  String? side,
  int? startLine,
  String? startSide,
  int? inReplyTo,
  Map<String, Object?>? user = const {
    'login': 'bob',
    'avatar_url': 'https://avatars/bob',
  },
}) => {
  'id': id,
  'pull_request_review_id': 100,
  'diff_hunk': '@@ -1,3 +1,3 @@',
  'path': 'src/a.dart',
  'commit_id': 'h' * 40,
  'original_commit_id': 'o' * 40,
  'user': user,
  'body': 'comment $id',
  'created_at': createdAt,
  'updated_at': createdAt,
  'html_url': 'https://github.com/acme/rocket/pull/7#discussion_r$id',
  'line': line,
  'original_line': 12,
  'side': side,
  'start_line': startLine,
  'original_start_line': startLine,
  'start_side': startSide,
  'in_reply_to_id': ?inReplyTo,
  'subject_type': 'line',
};

DraftComment _draft(CommentAnchor anchor, String body) => DraftComment(
  id: body,
  anchor: anchor,
  body: body,
  createdAt: DateTime.utc(2026),
);

void main() {
  group('listComments', () {
    test('paginates, sorts oldest first and maps anchors', () async {
      final gh = FakeGitHub({
        _listUrl: (_) => json(
          [
            _comment(
              id: 3,
              createdAt: '2026-12-03T00:00:00Z',
              line: 20,
              side: 'RIGHT',
              startLine: 18,
              startSide: 'LEFT',
            ),
            _comment(
              id: 1,
              createdAt: '2026-12-01T00:00:00Z',
              line: 5,
              side: 'LEFT',
            ),
          ],
          headers: {'link': '<$_listUrlPage2>; rel="next"'},
        ),
        'GET $_listUrlPage2': (_) => json([
          _comment(
            id: 2,
            createdAt: '2026-12-02T00:00:00Z',
            inReplyTo: 1,
            user: null,
          ),
        ]),
      });
      final comments = await GitHubReviewBackend(gh.api(), _ref).listComments();
      expect(comments.map((c) => c.id), [1, 2, 3]);
      final [first, reply, multi] = comments;

      expect(
        first.anchor,
        const CommentAnchor(path: 'src/a.dart', side: DiffSide.base, line: 5),
      );
      expect(first.author.login, 'bob');
      expect(first.author.avatarUrl, 'https://avatars/bob');
      expect(first.body, 'comment 1');
      expect(first.url, 'https://github.com/acme/rocket/pull/7#discussion_r1');
      expect(first.createdAt, DateTime.utc(2026, 12, 1));
      expect(first.inReplyToId, isNull);

      expect(reply.inReplyToId, 1);
      expect(reply.isOutdated, isTrue, reason: 'line is null');
      expect(reply.path, 'src/a.dart');
      expect(reply.author.login, 'ghost');

      expect(
        multi.anchor,
        const CommentAnchor(
          path: 'src/a.dart',
          side: DiffSide.head,
          line: 20,
          startLine: 18,
          startSide: DiffSide.base,
        ),
      );
    });
  });

  group('submit', () {
    test('sends commit, event, body and single/multi-line comments', () async {
      final gh = FakeGitHub({
        'POST $_api/reviews': (_) => json({
          'id': 80,
          'state': 'COMMENTED',
          'html_url':
              'https://github.com/acme/rocket/pull/7#pullrequestreview-80',
          'commit_id': 'h' * 40,
        }),
      });
      final result = await GitHubReviewBackend(gh.api(), _ref).submit(
        ReviewSubmission(
          commitId: 'h' * 40,
          event: ReviewEvent.comment,
          body: 'Overall fine',
          comments: [
            _draft(
              const CommentAnchor(
                path: 'src/a.dart',
                side: DiffSide.head,
                line: 4,
              ),
              'single',
            ),
            _draft(
              const CommentAnchor(
                path: 'src/a.dart',
                side: DiffSide.head,
                line: 9,
                startLine: 6,
                startSide: DiffSide.base,
              ),
              'multi',
            ),
            _draft(
              const CommentAnchor(
                path: 'b.dart',
                side: DiffSide.base,
                line: 3,
                startLine: 1,
              ),
              'multi, implied start side',
            ),
            _draft(
              const CommentAnchor(
                path: 'b.dart',
                side: DiffSide.head,
                line: 3,
                startLine: 3,
                startSide: DiffSide.head,
              ),
              'degenerate range',
            ),
          ],
        ),
      );
      expect(result.id, 80);
      expect(
        result.url,
        'https://github.com/acme/rocket/pull/7#pullrequestreview-80',
      );

      final request = gh.requests.single;
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(jsonDecode(request.body), {
        'commit_id': 'h' * 40,
        'event': 'COMMENT',
        'body': 'Overall fine',
        'comments': [
          {'path': 'src/a.dart', 'body': 'single', 'line': 4, 'side': 'RIGHT'},
          {
            'path': 'src/a.dart',
            'body': 'multi',
            'line': 9,
            'side': 'RIGHT',
            'start_line': 6,
            'start_side': 'LEFT',
          },
          {
            'path': 'b.dart',
            'body': 'multi, implied start side',
            'line': 3,
            'side': 'LEFT',
            'start_line': 1,
            'start_side': 'LEFT',
          },
          {
            'path': 'b.dart',
            'body': 'degenerate range',
            'line': 3,
            'side': 'RIGHT',
          },
        ],
      });
    });

    Future<Map<String, Object?>> payloadFor(ReviewSubmission submission) async {
      final gh = FakeGitHub({
        'POST $_api/reviews': (_) => json({'id': 1, 'html_url': 'u'}),
      });
      await GitHubReviewBackend(gh.api(), _ref).submit(submission);
      return jsonDecode(gh.requests.single.body) as Map<String, Object?>;
    }

    final aComment = _draft(
      const CommentAnchor(path: 'a', side: DiffSide.head, line: 1),
      'x',
    );

    test('APPROVE without body omits body', () async {
      final body = await payloadFor(
        const ReviewSubmission(commitId: 'c', event: ReviewEvent.approve),
      );
      expect(body, {
        'commit_id': 'c',
        'event': 'APPROVE',
        'comments': <Object?>[],
      });
    });

    test('COMMENT with comments and no body omits body', () async {
      final body = await payloadFor(
        ReviewSubmission(
          commitId: 'c',
          event: ReviewEvent.comment,
          comments: [aComment],
        ),
      );
      expect(body.containsKey('body'), isFalse);
    });

    test('REQUEST_CHANGES always sends body', () async {
      final body = await payloadFor(
        const ReviewSubmission(
          commitId: 'c',
          event: ReviewEvent.requestChanges,
        ),
      );
      expect(body['event'], 'REQUEST_CHANGES');
      expect(body['body'], '');
    });

    test('COMMENT without comments always sends body', () async {
      final body = await payloadFor(
        const ReviewSubmission(commitId: 'c', event: ReviewEvent.comment),
      );
      expect(body['body'], '');
    });

    test('422 surfaces GitHub messages', () async {
      final gh = FakeGitHub({
        'POST $_api/reviews': (_) => json({
          'message': 'Unprocessable Entity',
          'errors': ['Line could not be resolved'],
          'documentation_url':
              'https://docs.github.com/rest/pulls/reviews#create-a-review-for-a-pull-request',
          'status': '422',
        }, status: 422),
      });
      await expectLater(
        GitHubReviewBackend(gh.api(), _ref).submit(
          ReviewSubmission(
            commitId: 'c',
            event: ReviewEvent.comment,
            comments: [aComment],
          ),
        ),
        throwsA(
          isA<GitHubValidationException>()
              .having((e) => e.message, 'message', 'Unprocessable Entity')
              .having((e) => e.errors, 'errors', ['Line could not be resolved'])
              .having(
                (e) => '$e',
                'toString',
                contains('Line could not be resolved'),
              ),
        ),
      );
    });
  });

  test('reply posts to the replies endpoint', () async {
    final gh = FakeGitHub({
      'POST $_api/comments/11/replies': (_) => json(
        _comment(
          id: 12,
          createdAt: '2026-12-05T00:00:00Z',
          line: 5,
          side: 'RIGHT',
          inReplyTo: 11,
        ),
        status: 201,
      ),
    });
    final reply = await GitHubReviewBackend(
      gh.api(),
      _ref,
    ).reply(inReplyTo: 11, body: 'Thanks');
    expect(jsonDecode(gh.requests.single.body), {'body': 'Thanks'});
    expect(reply.id, 12);
    expect(reply.inReplyToId, 11);
    expect(reply.anchor?.side, DiffSide.head);
  });
}

const _listUrl = 'GET $_api/comments?sort=created&direction=asc&per_page=100';
const _listUrlPage2 =
    '$_api/comments?sort=created&direction=asc&per_page=100&page=2';
