import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/app/launch.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';

import 'session/session_fixture.dart';
import 'support/app_harness.dart';
import 'support/fakes.dart';
import 'support/harness.dart';

const url = 'https://entire.com/et/acme/-/trails/7/changes/frontend/8';
final spec = EntireSpec.tryParse(url)!;
final sibling = EntireSpec.tryParse(url.replaceFirst('frontend', 'api'))!;

class _Access implements EntireAccess {
  final data = EntireTrail('et/acme', 7, 'Upload flow', [
    EntireChange(spec.change, 'Forms', 'open'),
    EntireChange(sibling.change, 'Endpoint', 'open'),
  ]);
  int calls = 0;
  @override
  Future<EntireInbox> inbox() async {
    calls++;
    return EntireInbox('tester', [data]);
  }

  @override
  Future<EntireTrail> trail(EntireLink link) async => data;
}

void main() {
  test('launch and recents store the canonical Change URL only', () {
    final launch = parseLaunchArguments(['$url#file']) as LaunchReview;
    expect(launch.spec, spec);
    expect(launch.spec.toJson(), {'type': 'entire', 'url': url});
    expect(ReviewSpec.tryFromJson(spec.toJson()), spec);
    expect(
      ReviewSpec.tryFromJson({'type': 'entire', 'url': 'https://bad.example/'}),
      isNull,
    );
    expect(parseLaunchArguments([url, '--repo', '/clone']), isA<LaunchError>());
    expect(spec.storageKey, isNot(sibling.storageKey));
  });
  late ScriptedLoader loader;
  late ReviewSession session;
  late FakeBackend backend;
  late _Access access;
  setUp(() {
    access = _Access();
    loader = ScriptedLoader();
    backend = FakeBackend();
  });

  Future<void> pump(
    WidgetTester tester, {
    bool review = false,
    bool github = false,
  }) async {
    useDesktopWindow(tester);
    await pumpApp(
      tester,
      fakeAppServices(
        entire: access,
        github: github
            ? FakeGitHubAccess(
                cliToken: 'test-github',
                users: {'test-github': const GitHubUser(login: 'octo')},
              )
            : null,
        createSession: (s, token) => session = ReviewSession(
          target: ReviewTarget(s, token: token),
          services: fakeServices(loader: loader, backend: backend),
        ),
      ),
      review: review ? spec : null,
    );
    if (review) {
      await tester.pump(const Duration(milliseconds: 450));
      loader.jobs.single.complete((await tester.runAsync(version1))!);
    }
    await tester.pumpAndSettle();
  }

  testWidgets('grouped inbox and refresh are independent of GitHub auth', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Upload flow'), findsOneWidget);
    expect(find.text('tester via Entire CLI'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh Entire Changes'));
    await tester.pumpAndSettle();
    expect(access.calls, 2);
    await tester.tap(find.text('api #8 · Endpoint'));
    await tester.pump();
    expect(session.spec, sibling);
    expect(session.target.token, isNull);
  });

  testWidgets(
    'pasting a Trail opens a repository picker without a GitHub login',
    (tester) async {
      await pump(tester);
      await tester.enterText(
        find.byKey(const ValueKey('pr-input')),
        url.split('/changes').first,
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('pr-clone')), findsNothing);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Trail #7 · Upload flow'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('frontend #8 · Forms'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(session.spec, spec);
    },
  );

  testWidgets(
    'pasted Change never passes along a signed-in GitHub credential',
    (tester) async {
      await pump(tester, github: true);
      await tester.enterText(find.byKey(const ValueKey('pr-input')), url);
      await tester.pump();
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(session.spec, spec);
      expect(session.target.token, isNull);
    },
  );

  testWidgets(
    'finding list includes whole-change notes, jumps to the function and exposes reply',
    (tester) async {
      backend.comments.addAll([
        ReviewComment(
          id: 1,
          path: 'a.toy',
          author: const ReviewUser(login: 'Bot'),
          agentName: 'Review',
          severity: 'medium',
          status: 'open',
          body: 'Check this line',
          createdAt: DateTime.utc(2026),
          anchor: headAnchor(logChangedLine),
        ),
        ReviewComment(
          id: 2,
          path: '',
          author: const ReviewUser(login: 'Human'),
          body: 'Change note',
          createdAt: DateTime.utc(2026),
          canReply: false,
        ),
      ]);
      await pump(tester, review: true, github: true);
      expect(session.threadCounts[logId], 1);
      await tester.tap(find.byTooltip('Entire comments and agent findings'));
      await tester.pumpAndSettle();
      expect(find.text('Whole Change'), findsOneWidget);
      await tester.tap(find.text('Agent findings (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Whole Change'), findsNothing);
      expect(find.text('Agent finding · medium severity · open'), findsWidgets);
      await tester.tap(find.text('Show in tree'));
      await tester.pumpAndSettle();
      expect(session.selectedBlockId, logId);
      expect(find.text('Reply…'), findsOneWidget);
      await tester.tap(find.text('Finish review'));
      await tester.pumpAndSettle();
      expect(find.text('Review on Entire'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(backend.submissions, isEmpty);
    },
  );

  testWidgets(
    'Submit review uses the exact reviewed lines and preserves drafts on error',
    (tester) async {
      await pump(tester, review: true);
      final single = session.addDraft(headAnchor(logChangedLine), 'Single');
      final range = session.addDraft(
        headAnchor(helperChangedLine, start: helperChangedLine - 1),
        'Range',
      );
      backend.submitError = const EntireException('The review was rejected.');
      await tester.tap(find.text('Finish review'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'My summary',
      );
      await tester.pump();
      await tester.tap(find.text('Submit review'));
      await tester.pumpAndSettle();
      expect(find.text('The review was rejected.'), findsOneWidget);
      final submitted = backend.submissions.single;
      expect(submitted.event, ReviewEvent.comment);
      expect(submitted.body, 'My summary');
      expect(submitted.selectedText, {
        single.id: '  y',
        range.id: '  a5\n  three',
      });
      expect(session.drafts, [single, range]);
      expect(session.reviewBody, 'My summary');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      backend.submitError = null;
      await tester.tap(find.text('Finish review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit review'));
      await tester.pumpAndSettle();
      expect(backend.submissions.last.selectedText, submitted.selectedText);
      expect(backend.submissions.last.body, 'My summary');
      expect(session.drafts, isEmpty);
      expect(session.reviewBody, isEmpty);
    },
  );

  testWidgets(
    'only confirmed inline drafts are removed if the decision fails',
    (tester) async {
      await pump(tester, review: true);
      session.addDraft(headAnchor(helperChangedLine), 'published');
      session.addDraft(
        const CommentAnchor(
          path: 'a.toy',
          side: DiffSide.base,
          line: helperChangedLine,
        ),
        'old line',
      );
      expect(session.postableDrafts, hasLength(1));
      backend.submitError = const EntireDecisionFailed();
      await session.submit(ReviewEvent.approve, 'My summary');
      await tester.pumpAndSettle();
      expect(session.drafts.single.body, 'old line');
      expect(session.reviewBody, 'My summary');
      expect(
        find.text('Comments published, decision unconfirmed'),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    },
  );
}
