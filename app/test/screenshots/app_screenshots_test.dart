// Renders the real screens (home, loading, real-repository reviews, the
// orphaned-drafts state, export) to PNG files under build/screenshots/.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/app/app_services.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/highlighting.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_services.dart';
import 'package:yggdrasil/src/session/session_store.dart';
import 'package:yggdrasil/src/widgets/forest/forest_view.dart';

import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/git_fixture.dart';
import '../support/screenshots.dart';

const _token = 'gho_screenshot_token';
const _thruster = '/tmp/claude-0/s/805548968771/scratchpad/repos/thruster';

/// Signed in as `kim`, with two review requests and recent reviews.
AppServices _signedIn({SessionFactory? createSession}) {
  final now = DateTime.now();
  final store = MemorySessionStore();
  for (final (spec, title, age) in [
    (
      const LocalRangeSpec(
        repoPath: '/home/kim/src/thruster',
        base: 'v0.1.8',
        head: 'main',
      ),
      'Thruster since 0.1.8',
      const Duration(hours: 2),
    ),
    (
      const PullRequestSpec(
        PullRequestRef(owner: 'acme', repo: 'api', number: 512),
      ),
      'Retry idempotent requests',
      const Duration(days: 1),
    ),
  ]) {
    store.addRecentReview(
      RecentReview(spec: spec, title: title, openedAt: now.subtract(age)),
    );
  }
  return fakeAppServices(
    github:
        FakeGitHubAccess(
            cliToken: _token,
            users: {_token: const GitHubUser(login: 'kim', name: 'Kim Lee')},
          )
          ..requests = [
            ReviewRequest(
              pullRequest: const PullRequestRef(
                owner: 'acme',
                repo: 'api',
                number: 518,
              ),
              title: 'Stream large responses instead of buffering them',
              author: 'mara-k',
              updatedAt: now.subtract(const Duration(minutes: 40)),
            ),
            ReviewRequest(
              pullRequest: const PullRequestRef(
                owner: 'acme',
                repo: 'web',
                number: 77,
              ),
              title: 'Dark mode for the dashboard',
              author: 'jlee',
              isDraft: true,
              updatedAt: now.subtract(const Duration(days: 3)),
            ),
          ],
    store: store,
    createSession: createSession,
  );
}

/// A session factory on the real isolate loader and tree-sitter highlighter.
SessionFactory _realSessions(void Function(ReviewSession) onCreate) =>
    (spec, token) {
      final session = ReviewSession(
        target: ReviewTarget(spec, token: token),
        services: SessionServices(
          loader: IsolateAnalysisLoader(),
          store: MemorySessionStore(),
          highlighter: TreeSitterHighlighter(),
        ),
      );
      onCreate(session);
      return session;
    };

Future<void> _waitForReview(WidgetTester tester) async {
  for (var i = 0; i < 600; i++) {
    if (find.byType(ForestView).evaluate().isNotEmpty) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(find.byType(ForestView), findsOneWidget);
  await tester.pump();
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, ReviewSession s, String id) async {
  s.select(id);
  await tester.pump();
  await tester.pump();
  await tester.pumpAndSettle();
}

void _mockClipboard(WidgetTester tester) => tester
    .binding
    .defaultBinaryMessenger
    .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);

void main() {
  screenshotTest('home, signed out', (tester) async {
    await pumpAppForScreenshot(tester, fakeAppServices());
    await tester.pumpAndSettle();
    await saveScreenshot(tester, 'home_signed_out_light');
  });

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    screenshotTest('home, signed in ($theme)', (tester) async {
      await pumpAppForScreenshot(tester, _signedIn(), dark: dark);
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'home_signed_in_$theme');
    });
  }

  screenshotTest('loading', (tester) async {
    final loader = ScriptedLoader();
    await pumpAppForScreenshot(
      tester,
      fakeAppServices(
        createSession: (spec, token) => ReviewSession(
          target: ReviewTarget(spec),
          services: fakeServices(loader: loader),
        ),
      ),
      review: const LocalRangeSpec(
        repoPath: '/home/kim/src/thruster',
        base: 'HEAD~40',
        head: 'HEAD',
      ),
    );
    loader.jobs.single.onProgress(
      const AnalysisProgress(AnalysisStage.parsing, completed: 37, total: 112),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await saveScreenshot(tester, 'loading_light');
  });

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    screenshotTest('real repository review ($theme)', (tester) async {
      if (!Directory(_thruster).existsSync()) {
        markTestSkipped('$_thruster is not available');
        return;
      }
      late ReviewSession session;
      await pumpAppForScreenshot(
        tester,
        _signedIn(createSession: _realSessions((s) => session = s)),
        review: const LocalRangeSpec(
          repoPath: _thruster,
          base: 'HEAD~40',
          head: 'HEAD',
        ),
        dark: dark,
      );
      await _waitForReview(tester);
      final first = session.analysis!.forest.callTrees.first;
      final target = first.children.isEmpty
          ? first.blockId
          : first.children.first.blockId;
      await _select(tester, session, target);
      await saveScreenshot(tester, 'thruster_review_$theme');
    });
  }

  group('polyglot fixture', () {
    late Directory repo;
    setUp(() async => repo = await createPolyglotRepo());
    tearDown(() => repo.deleteSync(recursive: true));

    Future<ReviewSession> open(WidgetTester tester, {bool dark = false}) async {
      late ReviewSession session;
      await pumpAppForScreenshot(
        tester,
        _signedIn(createSession: _realSessions((s) => session = s)),
        review: LocalRangeSpec(
          repoPath: repo.path,
          base: 'main',
          head: 'feature',
        ),
        dark: dark,
      );
      await _waitForReview(tester);
      return session;
    }

    CommentAnchor anchorOn(
      ReviewSession s,
      String blockId,
      String text, {
      String? from,
    }) {
      final rows = s.analysis!.diffs[blockId]!.rows;
      int line(String t) => rows
          .firstWhere((r) => r.headLine != null && r.text.contains(t))
          .headLine!;
      return CommentAnchor(
        path: s.analysis!.graph.blocks[blockId]!.path,
        side: DiffSide.head,
        line: line(text),
        startLine: from == null ? null : line(from),
        startSide: from == null ? null : DiffSide.head,
      );
    }

    screenshotTest('orphaned drafts after a push', (tester) async {
      final session = await open(tester, dark: true);
      const handle = 'src/server.rs#handle';
      session.addDraft(
        anchorOn(session, 'src/server.rs#defaults', '"keepalive"'),
        'Why 90 seconds? Our load balancer closes idle connections at 60.',
      );
      session.addDraft(
        anchorOn(session, handle, 'return;', from: 'if !validate(&req) {'),
        'An early return hides the reason; consider returning an error.',
      );
      await _select(tester, session, handle);
      await saveScreenshot(tester, 'multiline_draft_dark');

      await tester.runAsync(() async {
        final file = File('${repo.path}/src/server.rs');
        // The push reverts the change to `defaults`, so its block (and the
        // draft on it) leaves the diff.
        file.writeAsStringSync(
          file.readAsStringSync().replaceFirst(
            '("keepalive", 90)',
            '("keepalive", 75)',
          ),
        );
        for (final args in [
          ['add', '-A'],
          ['commit', '--quiet', '-m', 'Log rejected requests'],
        ]) {
          await Process.run('git', [
            '-c',
            'user.name=Fixture',
            '-c',
            'user.email=fixture@example.com',
            ...args,
          ], workingDirectory: repo.path);
        }
      });
      session.reload();
      await tester.pump();
      for (var i = 0; i < 600 && session.isReloading; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(session.orphanedDrafts, isNotEmpty);
      await saveScreenshot(tester, 'orphaned_banner_dark');
      await tester.tap(find.text('Review them'));
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'orphaned_dialog_dark');
    });

    screenshotTest('export dialog', (tester) async {
      _mockClipboard(tester);
      final session = await open(tester);
      session
        ..addDraft(
          anchorOn(session, 'src/server.rs#handle', 'if !validate(&req) {'),
          'Should a rejected request be **logged**?',
        )
        ..addDraft(
          anchorOn(session, 'web/client.ts#parseUser', 'parseUser'),
          'Validate the shape instead of casting.',
        )
        ..reviewBody = 'Looks good overall; two small questions.';
      await tester.pump();
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'export_dialog_light');
    });
  });
}
