import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/mock_github.dart';

void main() {
  group('GitHubApi requests', () {
    test('future requests use the rotated credential', () async {
      final gh = FakeGitHub({
        'GET https://api.github.com/user': (_) => json({'login': 'octocat'}),
      });
      final api = gh.api();
      await api.viewer();
      api.updateToken('rotated');
      await api.viewer();
      expect(gh.requests.map((r) => r.headers['Authorization']), [
        'Bearer $testToken',
        'Bearer rotated',
      ]);
    });

    test(
      'github.com uses api.github.com and sends the standard headers',
      () async {
        final gh = FakeGitHub({
          'GET https://api.github.com/user': (_) => json({
            'login': 'octocat',
            'id': 1,
            'avatar_url': 'https://avatars.githubusercontent.com/u/583231?v=4',
            'name': 'The Octocat',
          }),
        });
        final user = await gh.api().viewer();
        expect(user.login, 'octocat');
        expect(user.name, 'The Octocat');
        expect(
          user.avatarUrl,
          'https://avatars.githubusercontent.com/u/583231?v=4',
        );

        final request = gh.requests.single;
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer $testToken');
        expect(request.headers['Accept'], 'application/vnd.github+json');
        expect(request.headers['X-GitHub-Api-Version'], '2022-11-28');
        expect(request.headers['User-Agent'], isNotEmpty);
      },
    );

    test('viewer tolerates a missing display name', () async {
      final gh = FakeGitHub({
        'GET https://api.github.com/user': (_) =>
            json({'login': 'x', 'name': null, 'avatar_url': null}),
      });
      final user = await gh.api().viewer();
      expect(user.name, isNull);
    });

    test('an Enterprise Cloud tenant uses https://api.<tenant>.ghe.com', () {
      expect(apiRootFor('Acme.ghe.com').toString(), 'https://api.acme.ghe.com');
      expect(apiRootFor('github.com').toString(), 'https://api.github.com');
      expect(
        apiRootFor('ghe.example.com').toString(),
        'https://ghe.example.com/api/v3',
      );
    });

    test('an Enterprise host uses https://<host>/api/v3', () async {
      final gh = FakeGitHub({
        'GET https://ghe.example.com/api/v3/user': (_) => json({'login': 'me'}),
      });
      final api = gh.api(host: 'GHE.example.com');
      expect(api.baseUri.toString(), 'https://ghe.example.com/api/v3');
      expect((await api.viewer()).login, 'me');
    });

    test('postJson sends a JSON body with a content type', () async {
      final gh = FakeGitHub({
        'POST https://api.github.com/x': (r) =>
            json({'echo': jsonDecode(r.body)}),
      });
      final result = await gh.api().postJson('/x', {'a': 'ü'});
      expect(result, {
        'echo': {'a': 'ü'},
      });
      final request = gh.requests.single;
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(request.headers['Authorization'], 'Bearer $testToken');
    });

    test('getRaw overrides Accept and returns bytes', () async {
      final gh = FakeGitHub({
        'GET https://api.github.com/raw?ref=abc': (_) =>
            http.Response.bytes([1, 2, 3], 200),
      });
      final bytes = await gh.api().getRaw('/raw', query: {'ref': 'abc'});
      expect(bytes, [1, 2, 3]);
      expect(
        gh.requests.single.headers['Accept'],
        'application/vnd.github.raw+json',
      );
    });

    test('getRaw returns null above maxBytes', () async {
      final gh = FakeGitHub({
        'GET https://api.github.com/raw': (_) =>
            http.Response.bytes(List.filled(11, 65), 200),
      });
      expect(await gh.api().getRaw('/raw', maxBytes: 10), isNull);
      expect(await gh.api().getRaw('/raw', maxBytes: 11), hasLength(11));
    });

    test('close closes the client', () async {
      final gh = FakeGitHub({});
      gh.api().close();
    });
  });

  group('pagination', () {
    test('follows rel="next" with per_page=100 and concatenates pages', () async {
      const page2 =
          'https://api.github.com/repositories/1/items?per_page=100&page=2';
      const page3 =
          'https://api.github.com/repositories/1/items?per_page=100&page=3';
      final gh = FakeGitHub({
        'GET https://api.github.com/items?state=all&per_page=100': (_) => json(
          [1, 2],
          headers: {
            'link':
                '<$page2>; rel="next", '
                '<$page3>; rel="last"',
          },
        ),
        'GET $page2': (_) => json(
          [3, 4],
          headers: {
            'link':
                '<https://api.github.com/items?per_page=100&page=1>; rel="prev", '
                '<$page3>; rel="next", <$page3>; rel="last"',
          },
        ),
        'GET $page3': (_) => json(
          [5],
          headers: {
            'link':
                '<https://api.github.com/items?per_page=100&page=2>; rel="prev"',
          },
        ),
      });
      final items = await gh.api().getPaginated(
        '/items',
        query: {'state': 'all'},
      );
      expect(items, [1, 2, 3, 4, 5]);
      expect(gh.requests, hasLength(3));
      for (final r in gh.requests) {
        expect(r.headers['Authorization'], 'Bearer $testToken');
      }
    });

    test('refuses to send the token to a next link on another host', () async {
      final gh = FakeGitHub({
        'GET https://api.github.com/items?per_page=100': (_) => json(
          [1],
          headers: {
            'link': '<https://evil.example.com/items?page=2>; rel="next"',
          },
        ),
      });
      await expectLater(
        gh.api().getPaginated('/items'),
        throwsA(isA<GitHubException>()),
      );
      expect(gh.requests, hasLength(1));
    });
  });

  group('errors', () {
    Future<GitHubException> failWith(http.Response response) async {
      final gh = FakeGitHub({
        'GET https://api.github.com/repos/o/r': (_) => response,
      });
      try {
        await gh
            .api(clock: () => DateTime.utc(2026, 1, 1))
            .getJson('/repos/o/r');
      } on GitHubException catch (e) {
        return e;
      }
      fail('no exception');
    }

    test('401 → GitHubAuthException', () async {
      final e = await failWith(
        json({
          'message': 'Bad credentials',
          'documentation_url': 'https://docs.github.com/rest',
        }, status: 401),
      );
      expect(e, isA<GitHubAuthException>());
      expect(e.statusCode, 401);
      expect(e.message, 'Bad credentials');
      expect(e.documentationUrl, 'https://docs.github.com/rest');
      expect(e.toString(), contains('Bad credentials'));
      expect(e.toString(), isNot(contains(testToken)));
    });

    test('404 → GitHubNotFoundException', () async {
      final e = await failWith(json({'message': 'Not Found'}, status: 404));
      expect(e, isA<GitHubNotFoundException>());
      expect(e.toString(), contains('GET /repos/o/r'));
    });

    test(
      '403 with x-ratelimit-remaining: 0 → rate limit with reset time',
      () async {
        final e = await failWith(
          json(
            {'message': 'API rate limit exceeded for user ID 1.'},
            status: 403,
            headers: {
              'x-ratelimit-limit': '5000',
              'x-ratelimit-remaining': '0',
              'x-ratelimit-reset': '1767225600',
            },
          ),
        );
        expect(e, isA<GitHubRateLimitException>());
        expect(e.statusCode, 403);
        expect(
          (e as GitHubRateLimitException).resetAt,
          DateTime.fromMillisecondsSinceEpoch(1767225600 * 1000, isUtc: true),
        );
        expect(e.toString(), contains('retry after'));
      },
    );

    test('403 with retry-after (secondary limit) → rate limit', () async {
      final e = await failWith(
        json(
          {'message': 'You have exceeded a secondary rate limit.'},
          status: 403,
          headers: {'retry-after': '60', 'x-ratelimit-remaining': '4999'},
        ),
      );
      expect(e, isA<GitHubRateLimitException>());
      expect(
        (e as GitHubRateLimitException).resetAt,
        DateTime.utc(2026, 1, 1, 0, 1),
      );
    });

    test('429 → rate limit', () async {
      final e = await failWith(json({'message': 'Too many'}, status: 429));
      expect(e, isA<GitHubRateLimitException>());
      expect((e as GitHubRateLimitException).resetAt, isNull);
    });

    test('plain 403 → generic GitHubException', () async {
      final e = await failWith(
        json(
          {'message': 'Resource not accessible by integration'},
          status: 403,
          headers: {'x-ratelimit-remaining': '4000'},
        ),
      );
      expect(e.runtimeType, GitHubException);
      expect(e.statusCode, 403);
    });

    test(
      '422 → GitHubValidationException with string and object errors',
      () async {
        final e = await failWith(
          json({
            'message': 'Validation Failed',
            'errors': [
              'Line could not be resolved',
              {
                'resource': 'PullRequestReviewComment',
                'code': 'custom',
                'message':
                    'pull_request_review_thread.line must be part of the diff',
              },
              {'resource': 'Issue', 'field': 'title', 'code': 'missing_field'},
            ],
            'documentation_url': 'https://docs.github.com/rest/pulls/reviews',
            'status': '422',
          }, status: 422),
        );
        expect(e, isA<GitHubValidationException>());
        expect(e.errors, [
          'Line could not be resolved',
          'pull_request_review_thread.line must be part of the diff',
          'Issue title missing_field',
        ]);
        expect(e.toString(), contains('Line could not be resolved'));
      },
    );

    test('non-JSON error body keeps the reason phrase', () async {
      final e = await failWith(
        http.Response(
          '<html>bad gateway</html>',
          502,
          reasonPhrase: 'Bad Gateway',
        ),
      );
      expect(e.statusCode, 502);
      expect(e.message, 'Bad Gateway');
    });

    test('network failure → GitHubException without status', () async {
      final api = GitHubApi(client: _ThrowingClient(), token: testToken);
      await expectLater(
        api.getJson('/user'),
        throwsA(
          isA<GitHubException>()
              .having((e) => e.statusCode, 'statusCode', isNull)
              .having(
                (e) => e.toString(),
                'toString',
                isNot(contains(testToken)),
              ),
        ),
      );
    });

    test(
      'malformed success payload → GitHubException, not TypeError',
      () async {
        final gh = FakeGitHub({
          'GET https://api.github.com/user': (_) => json({'login': 42}),
        });
        await expectLater(gh.api().viewer(), throwsA(isA<GitHubException>()));
      },
    );
  });

  test('listReviewRequests searches open PRs awaiting my review', () async {
    final gh = FakeGitHub({
      'GET https://api.github.com/search/issues?q=is%3Apr+is%3Aopen+review-requested%3A%40me+archived%3Afalse&sort=updated&order=desc&per_page=100':
          (_) => json({
            'total_count': 2,
            'incomplete_results': false,
            'items': [
              {
                'url': 'https://api.github.com/repos/acme/rocket/issues/42',
                'repository_url': 'https://api.github.com/repos/acme/rocket',
                'html_url': 'https://github.com/acme/rocket/pull/42',
                'number': 42,
                'title': 'Faster launch',
                'user': {'login': 'alice'},
                'updated_at': '2026-12-01T10:00:00Z',
                'draft': true,
                'pull_request': {
                  'url': 'https://api.github.com/repos/acme/rocket/pulls/42',
                  'html_url': 'https://github.com/acme/rocket/pull/42',
                },
              },
              {
                'repository_url': 'https://api.github.com/repos/o/r',
                'number': 1,
                'title': 'No draft field',
                'user': {'login': 'bob'},
                'updated_at': '2026-11-01T10:00:00Z',
                'pull_request': {'html_url': 'https://github.com/o/r/pull/1'},
              },
            ],
          }),
    });
    final items = await gh.api().listReviewRequests();
    expect(items, hasLength(2));
    expect(
      items[0].pullRequest,
      const PullRequestRef(owner: 'acme', repo: 'rocket', number: 42),
    );
    expect(items[0].title, 'Faster launch');
    expect(items[0].author, 'alice');
    expect(items[0].isDraft, isTrue);
    expect(items[0].updatedAt, DateTime.utc(2026, 12, 1, 10));
    expect(items[0].url, 'https://github.com/acme/rocket/pull/42');
    expect(items[1].isDraft, isFalse);
  });

  test('listReviewRequests on Enterprise keeps the host in the ref', () async {
    final gh = FakeGitHub({
      'GET https://ghe.example.com/api/v3/search/issues?q=is%3Apr+is%3Aopen+review-requested%3A%40me+archived%3Afalse&sort=updated&order=desc&per_page=100':
          (_) => json({
            'items': [
              {
                'repository_url':
                    'https://ghe.example.com/api/v3/repos/team/app',
                'number': 3,
                'title': 't',
                'user': {'login': 'u'},
                'updated_at': '2026-12-01T10:00:00Z',
              },
            ],
          }),
    });
    final items = await gh.api(host: 'ghe.example.com').listReviewRequests();
    expect(
      items.single.pullRequest,
      const PullRequestRef(
        host: 'ghe.example.com',
        owner: 'team',
        repo: 'app',
        number: 3,
      ),
    );
  });

  test('encodePath percent-encodes each segment', () {
    expect(
      encodePath(['repos', 'o', 'r', 'contents', 'a b', 'ü#.dart']),
      '/repos/o/r/contents/a%20b/%C3%BC%23.dart',
    );
  });
}

class _ThrowingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw http.ClientException('Connection refused', request.url);
}
