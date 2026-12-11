import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/mock_github.dart';
import 'support/temp_repo.dart';

const _ref = PullRequestRef(owner: 'acme', repo: 'rocket', number: 7);
const _api = 'https://api.github.com/repos/acme/rocket';

void main() {
  group('GitHubRemote.parseUrl', () {
    final table = <String, (String, String, String)?>{
      'https://github.com/acme/rocket': ('github.com', 'acme', 'rocket'),
      'https://github.com/acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'https://github.com/acme/rocket/': ('github.com', 'acme', 'rocket'),
      'http://GitHub.com/acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'https://user:secret@github.com/acme/rocket.git': (
        'github.com',
        'acme',
        'rocket',
      ),
      'git@github.com:acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'git@github.com:acme/rocket': ('github.com', 'acme', 'rocket'),
      'github.com:acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'ssh://git@github.com/acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'ssh://git@ssh.github.com:443/acme/rocket.git': (
        'github.com',
        'acme',
        'rocket',
      ),
      'ssh://git@ghe.example.com:2222/team/app.git': (
        'ghe.example.com',
        'team',
        'app',
      ),
      'git://github.com/acme/rocket.git': ('github.com', 'acme', 'rocket'),
      'https://github.com/acme/rocket.js.git': (
        'github.com',
        'acme',
        'rocket.js',
      ),
      '/home/me/src/rocket': null,
      '../rocket.git': null,
      'C:/src/rocket': null,
      'file:///srv/git/acme/rocket.git': null,
      'https://github.com/acme': null,
      'https://github.com/acme/rocket/extra': null,
      '': null,
    };
    for (final MapEntry(key: url, value: expected) in table.entries) {
      test(url.isEmpty ? '(empty)' : url, () {
        final remote = GitHubRemote.parseUrl(url, name: 'origin');
        if (expected == null) {
          expect(remote, isNull);
        } else {
          expect(remote, isNotNull);
          expect((remote!.host, remote.owner, remote.repo), expected);
          expect(remote.name, 'origin');
          expect('$remote', isNot(contains('secret')));
        }
      });
    }

    test('matches compares case-insensitively', () {
      final remote = GitHubRemote.parseUrl('git@github.com:Acme/Rocket.git')!;
      expect(remote.matches(_ref), isTrue);
      expect(
        remote.matches(
          const PullRequestRef(owner: 'acme', repo: 'other', number: 1),
        ),
        isFalse,
      );
      expect(
        remote.matches(
          const PullRequestRef(
            host: 'ghe.example.com',
            owner: 'acme',
            repo: 'rocket',
            number: 1,
          ),
        ),
        isFalse,
      );
    });
  });

  group('with a local "GitHub" remote', () {
    late GitSandbox sandbox;
    late String bare;
    late String clone;
    late String mergeBase;
    late String prHead;
    late String mainTip;

    setUp(() async {
      sandbox = await GitSandbox.create();
      bare = await sandbox.init('remote.git', bare: true);
      await sandbox.init('author');
      await sandbox.write(
        'author',
        'src/app.dart',
        'void main() {\n  run();\n}\n',
      );
      await sandbox.write('author', 'README.md', 'readme\n');
      mergeBase = await sandbox.commit('author', 'Initial');
      await sandbox.git('author', ['remote', 'add', 'origin', bare]);
      await sandbox.git('author', ['push', '-q', 'origin', 'main']);

      await sandbox.git('author', ['checkout', '-q', '-b', 'pr']);
      await sandbox.write(
        'author',
        'src/app.dart',
        'void main() {\n  run(fast: true);\n}\n',
      );
      await sandbox.write('author', 'src/new.dart', 'int x = 1;\n');
      prHead = await sandbox.commit('author', 'Go fast');
      // Only the pull request ref, as GitHub exposes it: no branch.
      await sandbox.git('author', [
        'push',
        '-q',
        'origin',
        'pr:refs/pull/7/head',
      ]);

      await sandbox.git('author', ['checkout', '-q', 'main']);
      await sandbox.write('author', 'README.md', 'readme v2\n');
      mainTip = await sandbox.commit('author', 'Docs');
      await sandbox.git('author', ['push', '-q', 'origin', 'main']);

      await sandbox.git('', ['clone', '-q', bare, 'clone']);
      clone = p.join(sandbox.root, 'clone');
      // The clone believes it talks to GitHub; git is redirected to the bare
      // repository.
      await sandbox.git('clone', [
        'remote',
        'set-url',
        'origin',
        'https://github.com/acme/rocket.git',
      ]);
      await sandbox.git('clone', [
        'config',
        'url.$bare.insteadOf',
        'https://github.com/acme/rocket.git',
      ]);
    });

    FakeGitHub github({String? head, String api = _api}) => FakeGitHub({
      'GET $api/pulls/7': (_) => json({
        'number': 7,
        'state': 'open',
        'title': 'Go fast',
        'body': null,
        'user': {'login': 'alice'},
        'html_url': 'https://github.com/acme/rocket/pull/7',
        'draft': false,
        'merged': false,
        'head': {'label': 'alice:pr', 'ref': 'pr', 'sha': head ?? prHead},
        'base': {'label': 'acme:main', 'ref': 'main', 'sha': mainTip},
      }),
      'GET $api/compare/$mainTip...${head ?? prHead}?per_page=1': (_) => json({
        'merge_base_commit': {'sha': mergeBase},
      }),
    });

    test('detect prefers upstream, then origin', () async {
      expect(
        (await GitHubRemote.detect(
          clone,
          environment: sandbox.environment,
        ))?.name,
        'origin',
      );
      await sandbox.git('clone', [
        'remote',
        'add',
        'upstream',
        'git@github.com:acme/rocket.git',
      ]);
      await sandbox.git('clone', [
        'remote',
        'add',
        'aaa',
        'git@github.com:x/y.git',
      ]);
      final remote = await GitHubRemote.detect(
        clone,
        environment: sandbox.environment,
      );
      expect(remote?.name, 'upstream');
      expect(
        (await GitHubRemote.detect(
          clone,
          matching: const PullRequestRef(owner: 'x', repo: 'y', number: 1),
          environment: sandbox.environment,
        ))?.name,
        'aaa',
      );
      expect(
        await GitHubRemote.detect(
          clone,
          matching: const PullRequestRef(owner: 'no', repo: 'pe', number: 1),
          environment: sandbox.environment,
        ),
        isNull,
      );
    });

    test(
      'fetchPullRequest fetches the head into refs/yggdrasil/pr/<n>',
      () async {
        final remote = (await GitHubRemote.detect(
          clone,
          environment: sandbox.environment,
        ))!;
        final head = await fetchPullRequest(
          clone,
          remote,
          7,
          mergeBase,
          environment: sandbox.environment,
        );
        expect(head, prHead);
        expect(
          await sandbox.git('clone', ['rev-parse', 'refs/yggdrasil/pr/7']),
          prHead,
        );
      },
    );

    test('fetchPullRequest fetches a missing base commit by SHA', () async {
      await sandbox.git('author', ['checkout', '-q', '-b', 'side', mergeBase]);
      await sandbox.write('author', 'side.txt', 'side\n');
      final side = await sandbox.commit('author', 'Side');
      await sandbox.git('author', ['push', '-q', 'origin', 'side']);
      final remote = (await GitHubRemote.detect(
        clone,
        environment: sandbox.environment,
      ))!;
      await fetchPullRequest(
        clone,
        remote,
        7,
        side,
        environment: sandbox.environment,
      );
      expect(await sandbox.git('clone', ['cat-file', '-t', side]), 'commit');
    });

    test(
      'fetchPullRequest rejects arguments that git could read as options',
      () async {
        final remote = (await GitHubRemote.detect(
          clone,
          environment: sandbox.environment,
        ))!;
        for (final sha in [
          '--upload-pack=touch /tmp/x',
          'HEAD',
          'abc',
          'A' * 40,
        ]) {
          await expectLater(
            fetchPullRequest(
              clone,
              remote,
              7,
              sha,
              environment: sandbox.environment,
            ),
            throwsArgumentError,
            reason: sha,
          );
        }
        await expectLater(
          fetchPullRequest(
            clone,
            const GitHubRemote(
              name: '--upload-pack=touch /tmp/x',
              host: 'github.com',
              owner: 'acme',
              repo: 'rocket',
            ),
            7,
            mergeBase,
            environment: sandbox.environment,
          ),
          throwsArgumentError,
        );
        await expectLater(
          fetchPullRequest(
            clone,
            remote,
            0,
            mergeBase,
            environment: sandbox.environment,
          ),
          throwsArgumentError,
        );
        expect(
          await sandbox.git('clone', ['for-each-ref', 'refs/yggdrasil/']),
          isEmpty,
          reason: 'nothing was fetched',
        );
      },
    );

    test('fetchPullRequest fails for an unknown pull request', () async {
      final remote = (await GitHubRemote.detect(
        clone,
        environment: sandbox.environment,
      ))!;
      await expectLater(
        fetchPullRequest(
          clone,
          remote,
          99,
          mergeBase,
          environment: sandbox.environment,
        ),
        throwsA(isA<GitException>()),
      );
    });

    test(
      'ClonedPullRequestSource: API metadata, local files at the API SHAs',
      () async {
        final gh = github();
        final source = ClonedPullRequestSource(
          gh.api(),
          _ref,
          clone,
          environment: sandbox.environment,
        );
        final info = await source.info();
        expect(info.baseSha, mergeBase);
        expect(info.headSha, prHead);
        expect(info.title, 'Go fast');

        final files = {for (final f in await source.files()) f.path: f};
        expect(files.keys, unorderedEquals(['src/app.dart', 'src/new.dart']));
        expect(files['src/new.dart']!.status, FileStatus.added);
        expect(
          await source.read('src/app.dart', DiffSide.base),
          'void main() {\n  run();\n}\n',
        );
        expect(
          await source.read('src/app.dart', DiffSide.head),
          contains('fast'),
        );
        expect(await source.read('README.md', DiffSide.base), 'readme\n');
        expect(await source.read('src/new.dart', DiffSide.base), isNull);
        // Only metadata came from the API.
        expect(gh.requests.map((r) => r.url.path), [
          '/repos/acme/rocket/pulls/7',
          '/repos/acme/rocket/compare/$mainTip...$prHead',
        ]);
      },
    );

    test('ClonedPullRequestSource fails clearly when the head moved', () async {
      final source = ClonedPullRequestSource(
        github(head: mainTip).api(),
        _ref,
        clone,
        environment: sandbox.environment,
      );
      await expectLater(
        source.files(),
        throwsA(
          isA<PullRequestHeadMismatchException>()
              .having((e) => e.expected, 'expected', mainTip)
              .having((e) => e.actual, 'actual', prHead),
        ),
      );
    });

    test('ClonedPullRequestSource without a matching remote', () async {
      final source = ClonedPullRequestSource(
        github(api: 'https://api.github.com/repos/other/repo').api(),
        const PullRequestRef(owner: 'other', repo: 'repo', number: 7),
        clone,
        environment: sandbox.environment,
      );
      await expectLater(
        source.read('README.md', DiffSide.head),
        throwsA(
          isA<GitException>().having(
            (e) => '$e',
            'toString',
            contains('No remote'),
          ),
        ),
      );
    });
  });
}
