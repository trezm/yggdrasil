import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

const url = 'https://entire.com/et/acme/-/trails/42/changes/app/9';
final ref = EntireChangeRef.tryParse(url)!;
final head = 'a' * 40, base = 'b' * 40;
const credential = 'dummy-session-placeholder';
const path = '/api/v1/repos/repo1/changes/9';
const branch = {
  'number': 9,
  'repositoryId': 'repo1',
  'repository': 'app',
  'status': 'open',
  'title': 'smaller patch',
};
const trail = {
  'projectId': 'p1',
  'number': 42,
  'title': 'Delivery',
  'changes': [branch],
  'project': {
    'reference': {'forge': 'et', 'project': 'acme'},
  },
};
const released = '2026-12-12T10:00:00Z';
const message = {
  'id': 'msg1',
  'author': 'dev',
  'body': 'reply',
  'created_at': released,
};
const finding = {
  'id': 'comment1',
  'discussion_id': 'discussion1',
  'discussion_message_count': 1,
  'created_at': released,
  'body': 'Check input',
  'severity': 'medium',
  'status': 'open',
  'stale_outcome': 'current',
  'source': {
    'agent': {'name': 'Code review'},
  },
  'location': {
    'granularity': 'range',
    'start_line': 3,
    'end_line': 4,
    'file_path': 'foo.dart',
  },
};

class Stub {
  String user = 'reviewer', region = 'aws-us-east-2';
  Object response = trail;
  final calls = <String>[];
  final pages = <Object>[
    {
      'items': [trail],
    },
  ];
  late final cli = EntireCli(
    runner: run,
    executables: const ['entire'],
    clientFactory: () => client((r) => fail('Unexpected request')),
  );
  MockClient client(http.Response Function(http.Request) handler) => _client((
    request,
  ) {
    if (request.url.path == '/api/v1/et/acme/trails/42') return ok(response);
    if (request.url.path == '/api/v1/trails') {
      calls.add(request.url.toString());
      expect(request.url.queryParameters['status'], 'open');
      expect(request.url.queryParameters['projectId'], 'p1');
      return ok(pages.removeAt(0));
    }
    return handler(request);
  });

  Future<RunResult> run(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    calls.add(args.join(' '));
    final data = switch (args.take(2).join(' ')) {
      'auth status' => {'logged_in': true, 'user': user},
      'auth token' => credential,
      'project list' => [
        {
          'reference': {'forge_prefix': 'et', 'project': 'acme'},
          'primaryProcessingCell': region,
          'id': 'p1',
        },
      ],
      _ => fail('Unexpected arguments $args'),
    };
    return RunResult(
      exitCode: 0,
      stdout: utf8.encode(data is String ? data : jsonEncode(data)),
    );
  }
}

Map<String, Object?> detail() => {
  'number': 9,
  'parent': {'number': 42},
  'title': 'Patch',
  'status': 'open',
  'base': 'main',
  'branch': 'topic',
  'head_sha': head,
  'merge_base_sha': base,
};
http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
Map<String, dynamic> payload(http.Request r) =>
    jsonDecode(r.body) as Map<String, dynamic>;
MockClient _client(http.Response Function(http.Request) handler) =>
    MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer $credential');
      expect(request.url.origin, 'https://aws-us-east-2.api.entire.io');
      expect(request.followRedirects, isFalse);
      return handler(request);
    });
final draft = DraftComment(
  id: 'draft-1',
  createdAt: DateTime.utc(2026),
  body: 'Revisit',
  anchor: const CommentAnchor(
    path: 'foo.dart',
    side: DiffSide.head,
    line: 3,
    startLine: 2,
  ),
);
ReviewSubmission review(ReviewEvent event, {bool inline = true}) =>
    ReviewSubmission(
      commitId: head,
      event: event,
      body: 'Summary',
      comments: inline ? [draft] : [],
      selectedText: {if (inline) draft.id: '  first();\n\tsecond();'},
    );

void main() {
  late Stub stub;
  setUp(() => stub = Stub());

  test('accepts Trail and Change links, drops fragments and queries', () {
    expect(
      EntireLink.tryParse('https://entire.io/gh/acme/-/trails/5')?.trail,
      5,
    );
    expect(EntireChangeRef.tryParse(' $url/?view=files#abc ')?.url, url);
    expect(
      EntireChangeRef.tryParse(url.replaceFirst('/et/', '/gh/'))?.number,
      9,
    );
    for (final bad in [
      'http://entire.com',
      'https://entire.com:7000',
      'https://user@entire.com',
      'https://entire.com.example.org',
    ]) {
      expect(
        EntireLink.tryParse(url.replaceFirst('https://entire.com', bad)),
        isNull,
      );
    }
    for (final bad in [
      url.replaceFirst('app', 'x%2Fy'),
      url.replaceFirst('acme', '..'),
      url.replaceFirst('42', '-5'),
      url.replaceFirst('/9', '/0'),
      '$url/extra',
    ]) {
      expect(EntireLink.tryParse(bad), isNull);
    }
  });

  test(
    'inbox paginates and groups open repository changes under their Trail',
    () async {
      stub.pages
        ..clear()
        ..addAll([
          {
            'items': [
              {'number': 1},
            ],
            'nextPageToken': 'page2',
          },
          {
            'items': [
              {
                ...trail,
                'changes': [
                  branch,
                  {...branch, 'repository': 'web'},
                  {...branch, 'status': 'merged'},
                ],
              },
            ],
          },
        ]);
      final result = await stub.cli.inbox();
      expect(result.account, 'reviewer');
      expect(result.trails.single.changes.map((c) => c.ref.repo), [
        'app',
        'web',
      ]);
      expect(stub.calls.last, contains('pageToken=page2'));
      expect(
        (await stub.cli.trail(
          EntireLink.tryParse(url)!,
        )).changes.single.ref.url,
        url,
      );
    },
  );

  test(
    'missing executable and signed out CLI are distinct and never echo output',
    () async {
      for (final missing in [true, false]) {
        final cli = EntireCli(
          executables: const ['a', 'b'],
          runner: (ex, args, {workingDirectory, environment}) async {
            if (missing) throw ProcessException(ex, args);
            expect(ex, 'a');
            return RunResult(
              exitCode: 1,
              stdout: utf8.encode(credential),
              stderr: utf8.encode(credential),
            );
          },
        );
        await expectLater(
          cli.token(),
          throwsA(
            isA<EntireException>()
                .having(
                  (e) => e.message,
                  'diagnostic',
                  contains(missing ? 'Install' : 'login'),
                )
                .having((e) => e.message, 'safe', isNot(contains(credential))),
          ),
        );
      }
    },
  );

  test(
    'rejects invalid API regions before reading a token and mismatched Trail membership before reading code',
    () async {
      final c = stub.client((_) => fail('Unexpected network call'));
      stub.region = 'custom.example:888';
      await expectLater(
        EntireChangeSource(c, ref, cli: stub.cli).info(),
        throwsA(isA<EntireException>()),
      );
      expect(stub.calls, isNot(contains('auth token')));
      stub.region = 'aws-us-east-2';
      stub.response = {
        ...trail,
        'changes': [
          {...branch, 'repository': 'wrong'},
        ],
      };
      await expectLater(
        EntireChangeSource(c, ref, cli: stub.cli).info(),
        throwsA(isA<EntireException>()),
      );
    },
  );

  test('untrusted response and redirect cannot leak credentials', () async {
    for (final code in [302, 401, 403, 404, 409, 429, 500]) {
      final c = stub.client(
        (_) => http.Response(
          credential,
          code,
          headers: {'location': 'https://example.com'},
        ),
      );
      await expectLater(
        EntireChangeSource(c, ref, cli: stub.cli).info(),
        throwsA(
          isA<EntireException>().having(
            (e) => e.message,
            'safe',
            isNot(contains(credential)),
          ),
        ),
      );
    }
  });

  test(
    'native Change pins a merged diff and both file versions to its original SHAs',
    () async {
      final requests = <Uri>[];
      final c = stub.client((r) {
        requests.add(r.url);
        switch (r.url.path) {
          case path:
            return ok({
              ...detail(),
              'status': 'merged',
              'branch': null,
              'original_branch': 'deleted',
            });
          case '/api/v1/git/repos/repo1/diff':
            expect(r.url.queryParameters, {'base': base, 'head': head});
            return http.Response(
              'diff --git a/foo.dart b/foo.dart\n--- a/foo.dart\n+++ b/foo.dart\n@@ -1 +1 @@\n-before\n+after\n',
              200,
            );
          case '/api/v1/git/repos/repo1/raw':
            expect(r.url.queryParameters['path'], 'a #+&?.dart');
            return http.Response(
              r.url.queryParameters['ref'] == base ? 'before' : 'after',
              200,
            );
          default:
            fail('Unexpected path');
        }
      });
      final s = EntireChangeSource(c, ref, cli: stub.cli);
      expect((await s.info()).headLabel, 'deleted');
      expect((await s.files()).single.additions, 1);
      expect(await s.read('a #+&?.dart', DiffSide.base), 'before');
      expect(await s.read('a #+&?.dart', DiffSide.head), 'after');
      expect(requests, hasLength(4));
      expect(stub.calls.where((c) => c == 'auth token'), hasLength(1));
    },
  );

  test(
    'mirror resolves the merge base with the pinned head, never a guessed base',
    () async {
      final c = stub.client((r) {
        if (r.url.path == path) {
          return ok({...detail(), 'merge_base_sha': null});
        }
        expect(r.url.queryParameters, {'commitA': 'main', 'commitB': head});
        return ok({
          'mergeBaseSHA': base,
          'resolvedSHAs': ['c' * 40, head],
        });
      });
      final s = EntireChangeSource(c, ref, cli: stub.cli);
      expect((await s.info()).baseSha, base);
    },
  );

  test('fails closed on a truncated patch', () async {
    final c = stub.client(
      (r) => r.url.path == path
          ? ok(detail())
          : http.Response('diff --git a/f b/f\n@@ -1 +1 @@\n-old\n', 200),
    );
    await expectLater(
      EntireChangeSource(c, ref, cli: stub.cli).files(),
      throwsA(isA<EntireException>()),
    );
  });

  test(
    'paginates agent findings and nests discussion replies under stable local ids',
    () async {
      final c = stub.client((r) {
        switch (r.url.path) {
          case '$path/reviews/comments':
            if (r.url.queryParameters['cursor'] == 'more') {
              return ok({
                'comments': [
                  {
                    ...finding,
                    'id': 'stale',
                    'discussion_id': null,
                    'stale_outcome': 'stale',
                  },
                ],
              });
            }
            return ok({
              'comments': [finding],
              'next_cursor': 'more',
            });
          case '$path/discussions/discussion1':
            return ok({
              'messages': [
                {
                  ...message,
                  'replies': [
                    {...message, 'id': 'msg2'},
                  ],
                },
              ],
            });
          case '$path/discussions/discussion1/messages':
            expect(r.method, 'POST');
            expect(payload(r), {'body': 'answer'});
            return ok({
              'message': {...message, 'id': 'msg3', 'body': 'answer'},
            });
          default:
            fail('Unexpected request');
        }
      });
      final b = EntireReviewBackend(c, ref, cli: stub.cli);
      final list = await b.listComments();
      final root = list.singleWhere((e) => e.anchor != null);
      expect(root.agentName, 'Code review');
      expect(root.anchor?.startLine, 3);
      expect(root.anchor?.line, 4);
      expect(list.where((c) => c.inReplyToId == root.id), hasLength(2));
      expect(list.where((c) => !c.canReply).single.anchor, isNull);
      expect(
        (await b.listComments()).singleWhere((e) => e.anchor != null).id,
        root.id,
      );
      expect(
        (await b.reply(inReplyTo: root.id, body: 'answer')).inReplyToId,
        root.id,
      );
      stub.user = 'another user';
      await expectLater(
        b.reply(inReplyTo: root.id, body: 'forbidden'),
        throwsA(isA<EntireException>()),
      );
    },
  );

  test(
    'posts an atomic range comment and summary against reviewed head',
    () async {
      final c = stub.client((r) {
        switch (r.url.path) {
          case path:
            return ok(detail());
          case '$path/reviews':
            expect(payload(r), {'head_sha': head});
            return ok({'review_id': 'new', 'head_sha': head});
          case '$path/reviews/new/comments':
            expect(payload(r), {
              'summary': 'Summary',
              'comments': [
                {
                  'client_id': 'draft-1',
                  'body': 'Revisit',
                  'location': {
                    'granularity': 'range',
                    'file_path': 'foo.dart',
                    'start_line': 2,
                    'end_line': 3,
                    'selected_text': '  first();\n\tsecond();',
                  },
                },
              ],
            });
            return ok({
              'review': {'id': 'new'},
              'results': [
                {'client_id': 'draft-1', 'comment': finding},
              ],
            });
          default:
            fail('Unexpected request');
        }
      });
      expect(
        (await EntireReviewBackend(
          c,
          ref,
          cli: stub.cli,
        ).submit(review(ReviewEvent.comment))).url,
        url,
      );
    },
  );

  test('publishes a single line with its exact code and no summary', () async {
    final single = DraftComment(
      id: 'single',
      createdAt: draft.createdAt,
      body: 'Use a constant',
      anchor: const CommentAnchor(
        path: 'foo.dart',
        side: DiffSide.head,
        line: 2,
      ),
    );
    const code = '  print("ø");  ';
    final c = stub.client((r) {
      switch (r.url.path) {
        case path:
          return ok(detail());
        case '$path/reviews':
          return ok({'review_id': 'new', 'head_sha': head});
        case '$path/reviews/new/comments':
          final json = payload(r);
          expect(json, isNot(contains('summary')));
          expect(json['comments'].single['location'], {
            'granularity': 'line',
            'file_path': 'foo.dart',
            'start_line': 2,
            'selected_text': code,
          });
          return ok({
            'review': {'id': 'new'},
            'results': [
              {'client_id': single.id, 'status': 'created', 'comment': finding},
            ],
          });
        default:
          fail('Unexpected request');
      }
    });
    await EntireReviewBackend(c, ref, cli: stub.cli).submit(
      ReviewSubmission(
        commitId: head,
        event: ReviewEvent.comment,
        comments: [single],
        selectedText: {single.id: code},
      ),
    );
  });

  test('cannot post an empty or incomplete inline selection', () async {
    for (final text in [null, '', ' \n ', 'one line']) {
      final c = stub.client((r) => fail('Unexpected request to ${r.url.path}'));
      await expectLater(
        EntireReviewBackend(c, ref, cli: stub.cli).submit(
          ReviewSubmission(
            commitId: head,
            event: ReviewEvent.approve,
            comments: [draft],
            selectedText: {draft.id: ?text},
          ),
        ),
        throwsA(
          isA<EntireException>().having(
            (e) => e.message,
            'location',
            contains('foo.dart:2'),
          ),
        ),
      );
    }
  });

  test(
    'both decisions bind the head and avoid starting empty reviews',
    () async {
      for (final event in [ReviewEvent.approve, ReviewEvent.requestChanges]) {
        final c = stub.client((r) {
          if (r.url.path == path) return ok(detail());
          expect(r.url.path, '$path/approvals');
          expect(payload(r), {
            'event': event == ReviewEvent.approve
                ? 'approve'
                : 'request_changes',
            'body': 'Summary',
            'expected_head_sha': head,
          });
          return ok({'ok': true});
        });
        await EntireReviewBackend(
          c,
          ref,
          cli: stub.cli,
        ).submit(review(event, inline: false));
      }
    },
  );

  test(
    'posts summary-only feedback without a code anchor on a draft',
    () async {
      final c = stub.client((r) {
        switch (r.url.path) {
          case path:
            return ok({...detail(), 'ready_for_review': false});
          case '$path/reviews':
            return ok({'review_id': 'new', 'head_sha': head});
          case '$path/reviews/new/comments':
            expect(payload(r), {'summary': 'Summary', 'comments': <Object>[]});
            return ok({
              'review': {'id': 'new'},
              'results': null,
            });
          default:
            fail('Unexpected request');
        }
      });
      await EntireReviewBackend(
        c,
        ref,
        cli: stub.cli,
      ).submit(review(ReviewEvent.comment, inline: false));
    },
  );

  test(
    'approval restrictions distinguish an existing vote from a draft',
    () async {
      for (final approved in [true, false]) {
        final c = stub.client((r) {
          if (r.url.path == path) {
            return ok({
              ...detail(),
              'ready_for_review': approved,
              'actions': {
                'approve': {
                  'state': approved ? 'blocked' : 'unavailable',
                  'reason': approved
                      ? 'already_approved'
                      : 'not_ready_for_review',
                },
              },
            });
          }
          expect(approved, isTrue);
          expect(r.url.path, '$path/approvals');
          expect(payload(r)['event'], 'request_changes');
          return ok({'ok': true});
        });
        final info = await EntireChangeSource(c, ref, cli: stub.cli).info();
        expect(
          info.approvalRestriction,
          contains(approved ? 'already approved' : 'draft'),
        );
        final backend = EntireReviewBackend(c, ref, cli: stub.cli);
        final submit = backend.submit(
          review(ReviewEvent.requestChanges, inline: false),
        );
        if (approved) {
          expect(info.requestChangesRestriction, isNull);
          await submit;
        } else {
          expect(info.requestChangesRestriction, contains('draft'));
          await expectLater(submit, throwsA(isA<EntireException>()));
        }
      }
    },
  );

  test(
    'explains a rejected code anchor without exposing the error body',
    () async {
      final c = stub.client((r) {
        if (r.url.path == path) return ok(detail());
        if (r.url.path == '$path/reviews') {
          return ok({'review_id': 'new', 'head_sha': head});
        }
        expect(r.url.path, '$path/reviews/new/comments');
        return http.Response(
          jsonEncode({
            'code': 'invalid_request',
            'detail': 'location.selected_text must match $credential',
          }),
          400,
          headers: {'content-type': 'application/problem+json'},
        );
      });
      await expectLater(
        EntireReviewBackend(
          c,
          ref,
          cli: stub.cli,
        ).submit(review(ReviewEvent.comment)),
        throwsA(
          isA<EntireException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('publish the comments'),
              contains('HTTP 400'),
              contains('selects code'),
              isNot(contains(credential)),
            ),
          ),
        ),
      );
    },
  );

  test('rejects moved heads and blocked approval before any POST', () async {
    for (final data in [
      {...detail(), 'head_sha': base},
      {...detail(), 'status': 'merged'},
      {...detail(), 'ready_for_review': false},
      {
        ...detail(),
        'actions': {
          'approve': {'state': 'blocked', 'reason': 'already_approved'},
        },
      },
      {
        ...detail(),
        'actions': {
          'approve': {'state': 'unavailable'},
        },
      },
    ]) {
      final c = stub.client((r) {
        expect(r.method, 'GET');
        return ok(data);
      });
      await expectLater(
        EntireReviewBackend(
          c,
          ref,
          cli: stub.cli,
        ).submit(review(ReviewEvent.approve)),
        throwsA(isA<EntireException>()),
      );
    }
  });

  test(
    'an unconfirmed batch cannot trigger approval and a failed decision is distinct',
    () async {
      for (final published in [false, true]) {
        var decisions = 0;
        final c = stub.client((r) {
          switch (r.url.path) {
            case path:
              return ok(detail());
            case '$path/reviews':
              return ok({'review_id': 'rev', 'head_sha': head});
            case '$path/reviews/rev/comments':
              expect(payload(r), isNot(contains('summary')));
              return ok({
                'review': {'id': 'rev'},
                'results': [
                  if (published) {'client_id': 'draft-1', 'comment': finding},
                ],
              });
            case '$path/approvals':
              decisions++;
              return http.Response('', 409);
            default:
              fail('Unexpected request');
          }
        });
        await expectLater(
          EntireReviewBackend(
            c,
            ref,
            cli: stub.cli,
          ).submit(review(ReviewEvent.approve)),
          throwsA(
            published ? isA<EntireDecisionFailed>() : isA<EntireException>(),
          ),
        );
        expect(decisions, published ? 1 : 0);
      }
    },
  );
}
