import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/screens/home/open_validation.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_store.dart';

import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

const _token = 'gho_home_token_1';
const _ref = PullRequestRef(owner: 'acme', repo: 'api', number: 42);

void main() {
  group('pull request form', () {
    Future<GitHubRemote?> none(String path, PullRequestRef ref) async => null;

    test('accepts a URL or owner/repo#n', () async {
      for (final input in [
        'https://github.com/acme/api/pull/42/files',
        ' acme/api#42 ',
      ]) {
        final check = await checkPullRequestForm(
          input: input,
          clonePath: '',
          detectRemote: none,
        );
        expect(check.spec, const PullRequestSpec(_ref));
      }
    });

    test(
      'refuses hosts other than github.com before touching the clone',
      () async {
        var detected = 0;
        final check = await checkPullRequestForm(
          input: 'https://github.com.evil.example/acme/api/pull/42',
          clonePath: '/src/api',
          detectRemote: (_, _) async {
            detected++;
            return null;
          },
        );
        expect(check.spec, isNull);
        expect(
          check.inputError,
          'Only github.com pull requests are supported; '
          'github.com.evil.example is not.',
        );
        expect(detected, 0);
        final upper = await checkPullRequestForm(
          input: 'https://GITHUB.com/acme/api/pull/42',
          clonePath: '',
          detectRemote: none,
        );
        expect(upper.spec, isNotNull);
      },
    );

    test('explains a malformed input', () async {
      final check = await checkPullRequestForm(
        input: 'acme/api',
        clonePath: '',
        detectRemote: none,
      );
      expect(check.spec, isNull);
      expect(check.inputError, startsWith('Not a pull request.'));
    });

    test('rejects a clone of another repository, or no repository', () async {
      final other = await checkPullRequestForm(
        input: 'acme/api#42',
        clonePath: '/src/web',
        detectRemote: none,
      );
      expect(other.cloneError, contains('not a clone of acme/api'));

      final notGit = await checkPullRequestForm(
        input: 'acme/api#42',
        clonePath: '/tmp',
        detectRemote: (_, _) => throw GitException('not a repo'),
      );
      expect(notGit.cloneError, 'This folder is not a git repository.');

      final ok = await checkPullRequestForm(
        input: 'acme/api#42',
        clonePath: '/src/api',
        detectRemote: (_, ref) async => GitHubRemote(
          name: 'origin',
          host: 'github.com',
          owner: ref.owner,
          repo: ref.repo,
        ),
      );
      expect(ok.spec, const PullRequestSpec(_ref, clonePath: '/src/api'));
    });
  });

  group('home screen', () {
    late List<(ReviewSpec, String?)> opened;
    late FakeGitHubAccess github;

    setUp(() {
      opened = [];
      github = FakeGitHubAccess(
        users: {_token: const GitHubUser(login: 'octo')},
      );
    });

    ReviewSession record(ReviewSpec spec, String? token) {
      opened.add((spec, token));
      return ReviewSession(
        target: ReviewTarget(spec, token: token),
        services: fakeServices(loader: ScriptedLoader()),
      );
    }

    Future<void> pumpHome(
      WidgetTester tester, {
      bool signedIn = false,
      SessionStore? store,
      Future<GitRepositoryInfo?> Function(String)? inspect,
      Future<bool> Function(String, String)? revisionExists,
    }) async {
      useDesktopWindow(tester);
      if (signedIn) github.cliToken = _token;
      await pumpApp(
        tester,
        fakeAppServices(
          github: github,
          store: store,
          createSession: record,
          inspectRepository: inspect,
          revisionExists: revisionExists,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('signed out: sign-in prompts everywhere', (tester) async {
      await pumpHome(tester);
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
      expect(
        find.text('Sign in to see pull requests that wait for you.'),
        findsOneWidget,
      );
      final open = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Open'),
      );
      expect(open.onPressed, isNull);
    });

    testWidgets('signed in: account and review requests', (tester) async {
      github.requests = [
        ReviewRequest(
          pullRequest: _ref,
          title: 'Add rate limiting',
          author: 'kim',
          updatedAt: DateTime.now().subtract(const Duration(hours: 3)),
        ),
      ];
      await pumpHome(tester, signedIn: true);
      expect(find.text('octo'), findsOneWidget);
      expect(find.text('via GitHub CLI'), findsOneWidget);
      expect(find.text('Add rate limiting'), findsOneWidget);
      expect(find.textContaining('acme/api #42 · kim'), findsOneWidget);

      await tester.tap(find.text('Add rate limiting'));
      await tester.pump();
      expect(opened.single, (const PullRequestSpec(_ref), _token));
    });

    testWidgets('review requests: empty, error and refresh', (tester) async {
      await pumpHome(tester, signedIn: true);
      expect(find.text('Nothing is waiting for your review.'), findsOneWidget);
      github.requestsError = GitHubRateLimitException(
        message: 'API rate limit exceeded',
        statusCode: 403,
      );
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.textContaining('rate limit was exceeded'), findsOneWidget);
      expect(github.requestCalls, 2);
    });

    testWidgets('opening a pull request validates the input', (tester) async {
      await pumpHome(tester, signedIn: true);
      await tester.enterText(find.byKey(const ValueKey('pr-input')), 'nope');
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Not a pull request.'), findsOneWidget);
      expect(opened, isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('pr-input')),
        'https://github.com/acme/api/pull/42',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pump();
      await tester.pump();
      expect(opened.single.$1, const PullRequestSpec(_ref));
    });

    testWidgets('a clone of another repository is explained', (tester) async {
      await pumpHome(tester, signedIn: true);
      await tester.enterText(
        find.byKey(const ValueKey('pr-input')),
        'acme/api#42',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('pr-clone')),
          matching: find.byType(TextField),
        ),
        '/src/other',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('not a clone of acme/api'), findsOneWidget);
      expect(opened, isEmpty);
    });

    testWidgets('a local folder pre-fills base and head', (tester) async {
      await pumpHome(
        tester,
        inspect: (path) async => path == '/work/app'
            ? const GitRepositoryInfo(
                root: '/work/app',
                branches: ['topic', 'main', 'release'],
                currentBranch: 'topic',
                defaultBase: 'origin/main',
              )
            : null,
        revisionExists: (repo, rev) async => rev != 'nope',
      );
      final folder = find.descendant(
        of: find.byKey(const ValueKey('local-folder')),
        matching: find.byType(TextField),
      );
      await tester.enterText(folder, '/elsewhere');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining('Not a git repository'), findsOneWidget);

      await tester.enterText(folder, '/work/app');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final base = find.descendant(
        of: find.byKey(const ValueKey('local-base')),
        matching: find.byType(TextField),
      );
      final head = find.descendant(
        of: find.byKey(const ValueKey('local-head')),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(base).controller!.text, 'origin/main');
      expect(tester.widget<TextField>(head).controller!.text, 'topic');

      await tester.enterText(head, 'rel');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'release'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'release'));
      await tester.pumpAndSettle();

      await tester.enterText(base, 'nope');
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();
      expect(
        find.text('No commit named “nope” in this repository.'),
        findsOneWidget,
      );

      await tester.enterText(base, 'main');
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pump();
      await tester.pump();
      expect(
        opened.single.$1,
        const LocalRangeSpec(
          repoPath: '/work/app',
          base: 'main',
          head: 'release',
        ),
      );
    });

    testWidgets('recent reviews and the sample open', (tester) async {
      final store = MemorySessionStore();
      const recent = LocalRangeSpec(repoPath: '/r/zod', base: 'v1', head: 'v2');
      await store.addRecentReview(
        RecentReview(spec: recent, title: 'v2 ← v1', openedAt: DateTime.now()),
      );
      await pumpHome(tester, store: store);
      expect(find.text('v2 ← v1'), findsOneWidget);
      await tester.tap(find.text('v2 ← v1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(opened.single.$1, recent);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open sample'));
      await tester.pump();
      expect(opened.last.$1, const SampleSpec());
    });
  });
}
