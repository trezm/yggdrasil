import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/sample_services.dart';
import 'package:yggdrasil/src/widgets/diff/block_header.dart';

import '../session/session_fixture.dart';
import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

const _local = LocalRangeSpec(repoPath: '/repo', base: 'main', head: 'feature');
const _pr = PullRequestSpec(PullRequestRef(owner: 'o', repo: 'r', number: 1));

/// The block shown in the diff pane.
String? _shown(WidgetTester tester) {
  final headers = tester.widgetList<BlockHeader>(find.byType(BlockHeader));
  return headers.isEmpty ? null : headers.single.block.id;
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

void main() {
  late ScriptedLoader loader;
  late ReviewSession session;
  setUp(() => loader = ScriptedLoader());

  Future<void> open(
    WidgetTester tester,
    ReviewSpec spec, {
    FakeBackend? backend,
    Future<ReviewAnalysis>? analysis,
  }) async {
    useDesktopWindow(tester);
    final services = fakeAppServices(
      github: FakeGitHubAccess(
        cliToken: 'gho_reviewer_token',
        users: {'gho_reviewer_token': const GitHubUser(login: 'me')},
      ),
      createSession: (spec, token) => session = ReviewSession(
        target: ReviewTarget(spec, token: token),
        services: fakeServices(loader: loader, backend: backend),
      ),
    );
    await pumpApp(tester, services, review: spec);
    // The loading spinner animates until the analysis arrives.
    await tester.pump(const Duration(milliseconds: 400));
    if (analysis != null) {
      final a = await tester.runAsync(() => analysis);
      loader.jobs.last.complete(a!);
      await tester.pumpAndSettle();
    }
  }

  testWidgets('loading shows stage and counts, then the review', (
    tester,
  ) async {
    await open(tester, _local);
    expect(find.text('Analysing repo'), findsOneWidget);
    loader.jobs.single.onProgress(
      const AnalysisProgress(AnalysisStage.parsing, completed: 3, total: 8),
    );
    await tester.pump();
    expect(find.text('Parsing 3 / 8'), findsOneWidget);
    final a = await tester.runAsync(version1);
    loader.jobs.single.complete(a!);
    await tester.pumpAndSettle();
    expect(find.text('Fake change'), findsOneWidget);
    expect(find.text('main ← feature'), findsOneWidget);
    expect(_shown(tester), session.selectedBlockId);
    expect(find.text('Export'), findsOneWidget);
  });

  testWidgets(
    'layout follows the review, expanded context stays with the block',
    (tester) async {
      await open(tester, _local, analysis: version1());
      session.select(helperId);
      await tester.pumpAndSettle();
      final before = find.text('Before  ·  main');
      final reset = find.byTooltip('Reset context');
      final earlier = find.textContaining('fn main', findRichText: true);
      expect(before, findsNothing);
      expect(earlier, findsNothing);
      await tester.tap(find.byTooltip('Expand up'));
      await tester.pumpAndSettle();
      expect(earlier, findsOneWidget);
      await tester.tap(find.byTooltip('Side by side'));
      await tester.pumpAndSettle();
      expect(earlier, findsNWidgets(2));
      expect(before, findsOneWidget);
      expect(find.text('After  ·  feature'), findsOneWidget);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(earlier, findsNothing);
      expect(reset, findsNothing);
      await tester.tap(find.byTooltip('Expand down'));
      await tester.pumpAndSettle();
      expect(reset, findsOneWidget);
      session.select(logId);
      await tester.pumpAndSettle();
      expect(before, findsOneWidget);
      expect(reset, findsNothing);
      await tester.tap(find.byTooltip('Unified'));
      await tester.pumpAndSettle();
      expect(before, findsNothing);
    },
  );

  testWidgets('a load error is explained and Retry loads again', (
    tester,
  ) async {
    await open(tester, _local);
    loader.jobs.single.fail(
      GitException('"main" and "x" have no common ancestor'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not open repo'), findsOneWidget);
    expect(find.textContaining('have no common ancestor'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(loader.jobs, hasLength(2));
    expect(find.text('Analysing repo'), findsOneWidget);
    final a = await tester.runAsync(version1);
    loader.jobs.last.complete(a!);
    await tester.pumpAndSettle();
    expect(find.byType(BlockHeader), findsOneWidget);
  });

  testWidgets('an empty change set says so', (tester) async {
    await open(
      tester,
      _local,
      analysis: toyAnalysis(FakeSource({'a.toy': ('x\n', 'x\n')})),
    );
    expect(find.text('Nothing to review'), findsOneWidget);
  });

  testWidgets('reconnecting after a 401 retries the PR with the new login', (
    tester,
  ) async {
    useDesktopWindow(tester);
    final github = FakeGitHubAccess(
      cliToken: 'old-token',
      users: {
        'old-token': const GitHubUser(login: 'me'),
        'new-token': const GitHubUser(login: 'me'),
      },
    );
    final services = fakeAppServices(
      github: github,
      createSession: (spec, token) => session = ReviewSession(
        target: ReviewTarget(spec, token: token),
        services: fakeServices(loader: loader),
      ),
    );
    await pumpApp(tester, services, review: _pr);
    loader.jobs.single.fail(GitHubAuthException(message: 'Expired'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    github.cliToken = 'new-token';
    await tester.tap(find.text('Use gh login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(session.target.token, 'new-token');
    expect(loader.jobs, hasLength(2));
    loader.jobs.last.complete((await tester.runAsync(version1))!);
    await tester.pumpAndSettle();
    expect(find.byType(BlockHeader), findsOneWidget);
    session.addDraft(headAnchor(helperChangedLine), 'Keep me');
    session.updateToken('rotated-token');
    expect(session.drafts.single.body, 'Keep me');
    expect(loader.jobs, hasLength(2));
  });

  testWidgets('j / k navigate, v marks viewed and advances, r reloads', (
    tester,
  ) async {
    await open(tester, _local, analysis: version1());
    final order = [helperId, logId, utilId];
    expect(_shown(tester), order[0]);
    await _key(tester, LogicalKeyboardKey.keyJ);
    expect(_shown(tester), order[1]);
    await _key(tester, LogicalKeyboardKey.keyK);
    expect(_shown(tester), order[0]);

    await _key(tester, LogicalKeyboardKey.keyV);
    expect(session.isViewed(order[0]), isTrue);
    expect(_shown(tester), order[1]);
    expect(find.text('1 / 3 viewed'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.keyK);
    await _key(tester, LogicalKeyboardKey.keyV);
    expect(session.isViewed(order[0]), isFalse);
    expect(_shown(tester), order[0]);

    await _key(tester, LogicalKeyboardKey.keyR);
    expect(loader.jobs, hasLength(2));
    expect(session.isReloading, isTrue);
  });

  testWidgets('/ focuses the filter; typing there does not navigate', (
    tester,
  ) async {
    await open(tester, _local, analysis: version1());
    await _key(tester, LogicalKeyboardKey.slash);
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Filter by name or path'),
    );
    expect(field.focusNode!.hasFocus, isTrue);
    await tester.enterText(
      find.widgetWithText(TextField, 'Filter by name or path'),
      'j',
    );
    await _key(tester, LogicalKeyboardKey.keyJ);
    expect(_shown(tester), helperId);
  });

  testWidgets('Finish review submits and reports success', (tester) async {
    final backend = FakeBackend();
    await open(tester, _pr, backend: backend, analysis: version1());
    session.addDraft(headAnchor(helperChangedLine), 'Why?');
    await tester.pump();
    expect(find.text('1 draft'), findsOneWidget);
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    expect(find.text('1 pending comment will be submitted'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Looks good');
    await tester.tap(find.text('Approve'));
    await tester.pump();
    await tester.tap(find.text('Submit review'));
    await tester.pumpAndSettle();
    final sent = backend.submissions.single;
    expect(sent.event, ReviewEvent.approve);
    expect(sent.body, 'Looks good');
    expect(sent.comments.single.body, 'Why?');
    expect(find.text('Review submitted with 1 comment.'), findsOneWidget);
    expect(find.text('0 drafts'), findsOneWidget);
  });

  testWidgets('a rejected review shows GitHub’s errors and keeps drafts', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..submitError = GitHubValidationException(
        message: 'Unprocessable Entity',
        errors: ['pull_request_review_thread.line must be part of the diff'],
      );
    await open(tester, _pr, backend: backend, analysis: version1());
    session.addDraft(headAnchor(helperChangedLine), 'Why?');
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit review'));
    await tester.pumpAndSettle();
    expect(find.text('The review was not submitted'), findsOneWidget);
    expect(
      find.textContaining('line must be part of the diff'),
      findsOneWidget,
    );
    expect(session.drafts, hasLength(1));
  });

  testWidgets('an expired login offers sign-in without resubmitting a review', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..submitError = GitHubAuthException(message: 'Expired');
    await open(tester, _pr, backend: backend, analysis: version1());
    session.addDraft(headAnchor(helperChangedLine), 'Why?');
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to GitHub'), findsOneWidget);
    await tester.tap(find.text('Use gh login'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to GitHub'), findsNothing);
    expect(session.drafts.single.body, 'Why?');
    expect(backend.submissions, hasLength(1));
  });

  testWidgets('a local range titled with its range shows it once', (
    tester,
  ) async {
    await open(tester, _local, analysis: version1(title: 'main ← feature'));
    expect(find.text('main ← feature'), findsOneWidget);
  });

  testWidgets('orphaned drafts are listed and can be deleted', (tester) async {
    await open(tester, _pr, backend: FakeBackend(), analysis: version1());
    session.addDraft(headAnchor(logChangedLine), 'About log');
    session.reload();
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is LinearProgressIndicator && w.value == null,
      ),
      findsOneWidget,
    );
    final a = await tester.runAsync(version2);
    loader.jobs.last.complete(a!);
    await tester.pumpAndSettle();
    expect(
      find.text(
        '1 pending comment is no longer on the diff and will not be '
        'submitted.',
      ),
      findsOneWidget,
    );
    expect(find.text('1 draft · 1 not on a changed line'), findsOneWidget);
    await tester.tap(find.text('Review them'));
    await tester.pumpAndSettle();
    expect(find.text('a.toy:17'), findsOneWidget);
    expect(find.text('About log'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete comment'));
    await tester.pumpAndSettle();
    expect(find.text('None left.'), findsOneWidget);
    expect(session.drafts, isEmpty);
  });

  testWidgets('Export copies Markdown for local reviews', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await open(tester, _local, analysis: version1());
    session.addDraft(headAnchor(helperChangedLine), 'Rename this');
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.text('Copied to the clipboard.'), findsOneWidget);
    expect(copied.single, contains('### a.toy:13'));
    expect(copied.single, contains('Rename this'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Overall comment'),
      'Summary',
    );
    await tester.tap(find.text('Copy Markdown'));
    await tester.pumpAndSettle();
    expect(copied.last, contains('\nSummary\n'));
    expect(session.reviewBody, 'Summary');
  });

  testWidgets('the sample opens in demo mode', (tester) async {
    useDesktopWindow(tester);
    final services = fakeAppServices(
      createSession: (spec, token) =>
          ReviewSession(target: ReviewTarget(spec), services: sampleServices()),
    );
    await pumpApp(tester, services, review: const SampleSpec());
    await tester.pumpAndSettle();
    expect(find.text('Sample review'), findsOneWidget);
    expect(find.text('Finish review'), findsOneWidget);
    expect(find.byType(BlockHeader), findsOneWidget);
  });
}
