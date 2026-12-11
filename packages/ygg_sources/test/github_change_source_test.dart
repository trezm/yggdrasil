import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/mock_github.dart';

const _api = 'https://api.github.com/repos/acme/rocket';
final _baseTip = 'b' * 40;
final _mergeBase = 'c' * 40;
final _head = 'e' * 40;
const _ref = PullRequestRef(owner: 'acme', repo: 'rocket', number: 7);

/// A pull request from a fork (`head.repo` differs from `base.repo`).
Map<String, Object?> _pull({
  bool merged = false,
  String state = 'open',
  String? body = 'Body text',
  bool draft = false,
}) => {
  'url': '$_api/pulls/7',
  'id': 1,
  'number': 7,
  'state': state,
  'title': 'Make it faster',
  'user': {'login': 'alice', 'avatar_url': 'https://a/alice'},
  'body': body,
  'html_url': 'https://github.com/acme/rocket/pull/7',
  'draft': draft,
  'merged': merged,
  'head': {
    'label': 'alice:speed',
    'ref': 'speed',
    'sha': _head,
    'user': {'login': 'alice'},
    'repo': {'full_name': 'alice/rocket'},
  },
  'base': {
    'label': 'acme:main',
    'ref': 'main',
    'sha': _baseTip,
    'user': {'login': 'acme'},
    'repo': {'full_name': 'acme/rocket'},
  },
};

Map<String, http.Response Function(http.Request)> _infoRoutes({
  Map<String, Object?>? pull,
}) => {
  'GET $_api/pulls/7': (_) => json(pull ?? _pull()),
  'GET $_api/compare/$_baseTip...$_head?per_page=1': (_) => json({
    'status': 'diverged',
    'ahead_by': 2,
    'behind_by': 5,
    'base_commit': {'sha': _baseTip},
    'merge_base_commit': {'sha': _mergeBase},
    'commits': <Object?>[],
    'files': <Object?>[],
  }),
};

void main() {
  group('info', () {
    test('maps a fork pull request; baseSha is the merge base', () async {
      final gh = FakeGitHub(_infoRoutes());
      final source = GitHubChangeSource(gh.api(), _ref);
      final info = await source.info();
      expect(info.title, 'Make it faster');
      expect(info.description, 'Body text');
      expect(info.author, 'alice');
      expect(info.baseLabel, 'main');
      expect(info.headLabel, 'alice:speed');
      expect(info.baseSha, _mergeBase);
      expect(info.headSha, _head);
      expect(info.url, 'https://github.com/acme/rocket/pull/7');
      expect(info.pullRequest, _ref);
      expect(info.isDraft, isFalse);
      expect(info.state, 'open');
      expect(gh.urls, [
        'GET $_api/pulls/7',
        'GET $_api/compare/$_baseTip...$_head?per_page=1',
      ]);
    });

    test('caches the result', () async {
      final gh = FakeGitHub(_infoRoutes());
      final source = GitHubChangeSource(gh.api(), _ref);
      await source.info();
      await source.info();
      expect(gh.requests, hasLength(2));
    });

    test('a failure is not cached', () async {
      var fail = true;
      final routes = _infoRoutes();
      final pull = routes['GET $_api/pulls/7']!;
      routes['GET $_api/pulls/7'] = (r) =>
          fail ? json({'message': 'Server Error'}, status: 500) : pull(r);
      final source = GitHubChangeSource(FakeGitHub(routes).api(), _ref);
      await expectLater(source.info(), throwsA(isA<GitHubException>()));
      fail = false;
      expect((await source.info()).headSha, _head);
    });

    test('merged, null body, draft, missing label', () async {
      final pull = _pull(
        merged: true,
        state: 'closed',
        body: null,
        draft: true,
      );
      (pull['head']! as Map<String, Object?>).remove('label');
      final source = GitHubChangeSource(
        FakeGitHub(_infoRoutes(pull: pull)).api(),
        _ref,
      );
      final info = await source.info();
      expect(info.state, 'merged');
      expect(info.description, '');
      expect(info.isDraft, isTrue);
      expect(info.headLabel, 'speed');
    });

    test('closed and not merged', () async {
      final source = GitHubChangeSource(
        FakeGitHub(_infoRoutes(pull: _pull(state: 'closed'))).api(),
        _ref,
      );
      expect((await source.info()).state, 'closed');
    });
    group('rejects SHAs that are not full hex object ids', () {
      const bad = [
        '--output=/home/u/.bashrc',
        'HEAD',
        'main',
        'abc123',
        'ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD',
        'gggggggggggggggggggggggggggggggggggggggg',
        '0123456789012345678901234567890123456789 ',
      ];
      for (final sha in bad) {
        for (final field in ['base', 'head', 'merge_base']) {
          test('$field = "$sha"', () async {
            final pull = _pull();
            final base = field == 'base' ? sha : _baseTip;
            final head = field == 'head' ? sha : _head;
            (pull['base']! as Map<String, Object?>)['sha'] = base;
            (pull['head']! as Map<String, Object?>)['sha'] = head;
            final gh = FakeGitHub({
              'GET $_api/pulls/7': (_) => json(pull),
              'GET $_api/compare/${Uri.encodeComponent(base)}...'
                  '${Uri.encodeComponent(head)}?per_page=1': (_) => json({
                'merge_base_commit': {
                  'sha': field == 'merge_base' ? sha : _mergeBase,
                },
              }),
            });
            await expectLater(
              GitHubChangeSource(gh.api(), _ref).info(),
              throwsA(
                isA<GitHubException>().having(
                  (e) => e.message,
                  'message',
                  contains('not a commit id'),
                ),
              ),
            );
          });
        }
      }

      test('accepts SHA-256 object ids', () async {
        final pull = _pull();
        final sha256 = 'a' * 64;
        (pull['head']! as Map<String, Object?>)['sha'] = sha256;
        final gh = FakeGitHub({
          'GET $_api/pulls/7': (_) => json(pull),
          'GET $_api/compare/$_baseTip...$sha256?per_page=1': (_) => json({
            'merge_base_commit': {'sha': _mergeBase},
          }),
        });
        expect(
          (await GitHubChangeSource(gh.api(), _ref).info()).headSha,
          sha256,
        );
      });
    });
  });

  group('files', () {
    test('maps statuses, renames, patches and pages', () async {
      final gh = FakeGitHub({
        'GET $_api/pulls/7/files?per_page=100': (_) => json(
          [
            {
              'sha': '1',
              'filename': 'src/a.dart',
              'status': 'modified',
              'additions': 1,
              'deletions': 1,
              'changes': 2,
              'patch': '@@ -1,3 +1,3 @@ void main() {\n a\n-b\n+B\n c',
            },
            {
              'filename': 'src/new.dart',
              'status': 'added',
              'additions': 1,
              'deletions': 0,
              'changes': 1,
              'patch': '@@ -0,0 +1 @@\n+hello',
            },
            {
              'filename': 'old.dart',
              'status': 'removed',
              'additions': 0,
              'deletions': 1,
              'changes': 1,
              'patch': '@@ -1 +0,0 @@\n-bye',
            },
          ],
          headers: {
            'link': '<$_api/pulls/7/files?per_page=100&page=2>; rel="next"',
          },
        ),
        'GET $_api/pulls/7/files?per_page=100&page=2': (_) => json([
          {
            'filename': 'lib/renamed.dart',
            'previous_filename': 'lib/original.dart',
            'status': 'renamed',
            'additions': 0,
            'deletions': 0,
            'changes': 0,
          },
          {
            'filename': 'big.json',
            'status': 'modified',
            'additions': 9000,
            'deletions': 8000,
            'changes': 17000,
          },
          {
            'filename': 'logo.png',
            'status': 'added',
            'additions': 0,
            'deletions': 0,
            'changes': 0,
          },
          {
            'filename': 'script.sh',
            'status': 'changed',
            'additions': 0,
            'deletions': 0,
            'changes': 0,
          },
          {
            'filename': 'same.txt',
            'status': 'unchanged',
            'additions': 0,
            'deletions': 0,
            'changes': 0,
          },
          {
            'filename': 'copy.dart',
            'previous_filename': 'orig.dart',
            'status': 'copied',
            'additions': 0,
            'deletions': 0,
            'changes': 0,
          },
        ]),
      });
      final files = await GitHubChangeSource(gh.api(), _ref).files();
      expect(files.map((f) => f.path), [
        'src/a.dart',
        'src/new.dart',
        'old.dart',
        'lib/renamed.dart',
        'big.json',
        'logo.png',
        'script.sh',
        'copy.dart',
      ]);
      final [a, added, removed, renamed, big, png, mode, copy] = files;

      expect(a.status, FileStatus.modified);
      expect(a.additions, 1);
      expect(a.deletions, 1);
      expect(a.hunks, hasLength(1));
      expect(a.hunks.single.section, 'void main() {');
      expect(a.hunks.single.lines.map((l) => '$l'), [' a', '-b', '+B', ' c']);

      expect(added.status, FileStatus.added);
      expect(added.hunks.single.lines.single.headLine, 1);
      expect(removed.status, FileStatus.removed);
      expect(removed.pathOn(DiffSide.base), 'old.dart');

      expect(renamed.status, FileStatus.renamed);
      expect(renamed.previousPath, 'lib/original.dart');
      expect(renamed.hunks, isEmpty);
      expect(renamed.pathOn(DiffSide.base), 'lib/original.dart');

      expect(big.hunks, isEmpty, reason: 'patch omitted for a large diff');
      expect(big.additions, 9000);
      expect(big.isBinary, isFalse);
      expect(png.hunks, isEmpty);
      expect(png.isBinary, isFalse, reason: 'the API has no binary signal');
      expect(mode.status, FileStatus.modified);
      expect(copy.status, FileStatus.copied);
      expect(copy.previousPath, 'orig.dart');
    });
  });

  group('read', () {
    late FakeGitHub gh;
    late GitHubChangeSource source;

    void setUpRoutes(Map<String, http.Response Function(http.Request)> extra) {
      gh = FakeGitHub({..._infoRoutes(), ...extra});
      source = GitHubChangeSource(gh.api(), _ref);
    }

    test(
      'reads the merge base and the head from the base repository',
      () async {
        setUpRoutes({
          'GET $_api/contents/lib/a.dart?ref=$_mergeBase': (_) =>
              http.Response.bytes(utf8.encode('base ü'), 200),
          'GET $_api/contents/lib/a.dart?ref=$_head': (_) =>
              http.Response.bytes(utf8.encode('head ü'), 200),
        });
        expect(await source.read('lib/a.dart', DiffSide.base), 'base ü');
        expect(await source.read('lib/a.dart', DiffSide.head), 'head ü');
        final contentRequests = gh.requests.where(
          (r) => r.url.path.contains('/contents/'),
        );
        for (final r in contentRequests) {
          expect(r.headers['Accept'], 'application/vnd.github.raw+json');
          expect(r.headers['Authorization'], 'Bearer $testToken');
        }
      },
    );

    test('percent-encodes each path segment', () async {
      setUpRoutes({
        'GET $_api/contents/a%20b/%C3%BC%23.dart?ref=$_head': (_) =>
            http.Response('ok', 200),
      });
      expect(await source.read('a b/ü#.dart', DiffSide.head), 'ok');
    });

    test('404 → null', () async {
      setUpRoutes({});
      expect(await source.read('missing.dart', DiffSide.head), isNull);
    });

    test('binary (NUL byte) → null', () async {
      setUpRoutes({
        'GET $_api/contents/logo.png?ref=$_head': (_) =>
            http.Response.bytes([0x89, 0x50, 0x4e, 0x47, 0, 1, 2], 200),
      });
      expect(await source.read('logo.png', DiffSide.head), isNull);
    });

    test('invalid UTF-8 → null', () async {
      setUpRoutes({
        'GET $_api/contents/latin1.txt?ref=$_head': (_) =>
            http.Response.bytes([0x63, 0x61, 0x66, 0xe9], 200),
      });
      expect(await source.read('latin1.txt', DiffSide.head), isNull);
    });

    test('NUL byte after the first 8000 bytes is still text', () async {
      setUpRoutes({
        'GET $_api/contents/late.txt?ref=$_head': (_) =>
            http.Response.bytes([...List.filled(8000, 0x61), 0], 200),
      });
      expect(await source.read('late.txt', DiffSide.head), hasLength(8001));
    });

    test('larger than 2 MB → null; exactly 2 MB is read', () async {
      setUpRoutes({
        'GET $_api/contents/huge.txt?ref=$_head': (_) =>
            http.Response.bytes(List.filled(2 * 1024 * 1024 + 1, 0x61), 200),
        'GET $_api/contents/max.txt?ref=$_head': (_) =>
            http.Response.bytes(List.filled(2 * 1024 * 1024, 0x61), 200),
      });
      expect(await source.read('huge.txt', DiffSide.head), isNull);
      expect(
        await source.read('max.txt', DiffSide.head),
        hasLength(2 * 1024 * 1024),
      );
    });

    test('other errors propagate', () async {
      setUpRoutes({
        'GET $_api/contents/x?ref=$_head': (_) =>
            json({'message': 'Bad credentials'}, status: 401),
      });
      await expectLater(
        source.read('x', DiffSide.head),
        throwsA(isA<GitHubAuthException>()),
      );
    });
  });

  test('rejects a pull request on another host', () {
    expect(
      () => GitHubChangeSource(
        FakeGitHub({}).api(),
        const PullRequestRef(
          host: 'ghe.example.com',
          owner: 'o',
          repo: 'r',
          number: 1,
        ),
      ),
      throwsArgumentError,
    );
    expect(
      () => GitHubReviewBackend(
        FakeGitHub({}).api(),
        const PullRequestRef(
          host: 'ghe.example.com',
          owner: 'o',
          repo: 'r',
          number: 1,
        ),
      ),
      throwsArgumentError,
    );
  });
}
