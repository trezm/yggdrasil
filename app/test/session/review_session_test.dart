import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/ygg_core.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/session/error_text.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_store.dart';

import '../support/fakes.dart';
import 'session_fixture.dart';

const _local = ReviewTarget(
  LocalRangeSpec(repoPath: '/repo', base: 'main', head: 'feature'),
);
const _pr = ReviewTarget(
  PullRequestSpec(PullRequestRef(owner: 'o', repo: 'r', number: 1)),
  token: 'secret-token',
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late ScriptedLoader loader;
  setUp(() => loader = ScriptedLoader());

  ReviewSession session({
    ReviewTarget target = _local,
    FakeBackend? backend,
    SessionStore? store,
    void Function()? onClose,
  }) {
    final s = ReviewSession(
      target: target,
      services: fakeServices(
        loader: loader,
        backend: backend,
        store: store,
        onClose: onClose,
      ),
    )..start();
    addTearDown(() {
      if (!disposed.contains(s)) s.dispose();
    });
    return s;
  }

  Future<ReviewSession> ready({
    ReviewTarget target = _local,
    FakeBackend? backend,
    SessionStore? store,
  }) async {
    final s = session(target: target, backend: backend, store: store);
    loader.jobs.last.complete(await version1());
    await _settle();
    return s;
  }

  group('loading', () {
    test('reports progress, then the analysis and a first selection', () async {
      final s = session();
      var notifications = 0;
      s.addListener(() => notifications++);
      expect(s.phase, LoadPhase.loading);
      expect(s.analysis, isNull);

      loader.jobs.single.onProgress(
        const AnalysisProgress(AnalysisStage.parsing, completed: 2, total: 5),
      );
      expect(s.progress?.stage, AnalysisStage.parsing);
      expect(s.progress?.completed, 2);

      loader.jobs.single.complete(await version1());
      await _settle();
      expect(s.phase, LoadPhase.ready);
      expect(s.progress, isNull);
      expect(s.analysis!.graph.blocks.keys, {helperId, logId, utilId});
      expect(s.selectedBlockId, s.analysis!.forest.roots.first.blockId);
      expect(notifications, greaterThanOrEqualTo(2));
    });

    test(
      'a failure is described in plain words and retry loads again',
      () async {
        final s = session(target: _pr);
        loader.jobs.single.fail(
          GitHubAuthException(message: 'Bad credentials secret-token'),
        );
        await _settle();
        expect(s.phase, LoadPhase.failed);
        expect(s.loadError!.remedy, ErrorRemedy.signIn);
        expect(s.loadError!.message, isNot(contains('secret-token')));

        s.reload();
        expect(s.phase, LoadPhase.loading);
        expect(loader.jobs, hasLength(2));
        loader.jobs.last.complete(await version1());
        await _settle();
        expect(s.phase, LoadPhase.ready);
        expect(s.loadError, isNull);
      },
    );

    test('a failed reload keeps the previous analysis', () async {
      final s = await ready();
      final before = s.analysis;
      s.reload();
      expect(s.isReloading, isTrue);
      loader.jobs.last.fail(GitException('boom'));
      await _settle();
      expect(s.phase, LoadPhase.failed);
      expect(s.analysis, same(before));
    });

    test('progress of a superseded job is ignored', () async {
      final s = await ready();
      s.reload();
      final first = loader.jobs[1];
      s.reload();
      expect(first.cancelled, isTrue);
      first.onProgress(const AnalysisProgress(AnalysisStage.readingFiles));
      expect(s.progress, isNull);
    });
  });

  group('viewed', () {
    test('a mark holds only while the fingerprint is unchanged', () async {
      final s = await ready();
      s
        ..setViewed(helperId, true)
        ..setViewed(logId, true)
        ..setViewed(utilId, true);
      expect(s.viewedIds, {helperId, logId, utilId});

      s.reload();
      loader.jobs.last.complete(await version2());
      await _settle();
      // helper changed differently, log is no longer changed, util is as it
      // was.
      expect(s.viewedIds, {utilId});
      expect(s.isViewed(helperId), isFalse);

      s.setViewed(utilId, false);
      expect(s.viewedIds, isEmpty);
    });
  });

  group('drafts', () {
    test('add, edit and delete', () async {
      final s = await ready();
      final d = s.addDraft(headAnchor(helperChangedLine), 'Why three?');
      expect(d.blockId, helperId);
      s.updateDraft(d.id, 'Why not two?');
      expect(s.drafts.single.body, 'Why not two?');
      s.deleteDraft(d.id);
      expect(s.drafts, isEmpty);
    });

    test('draft and thread counts are per block', () async {
      final backend = FakeBackend(
        comments: [
          ReviewComment(
            id: 1,
            path: 'a.toy',
            anchor: headAnchor(logChangedLine),
            author: const ReviewUser(login: 'x'),
            body: 'root',
            createdAt: DateTime.utc(2026),
          ),
          ReviewComment(
            id: 2,
            inReplyToId: 1,
            path: 'a.toy',
            anchor: headAnchor(logChangedLine),
            author: const ReviewUser(login: 'y'),
            body: 'reply',
            createdAt: DateTime.utc(2026),
          ),
          ReviewComment(
            id: 3,
            path: 'a.toy',
            author: const ReviewUser(login: 'x'),
            body: 'outdated',
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      final s = await ready(target: _pr, backend: backend);
      await _settle();
      s
        ..addDraft(headAnchor(helperChangedLine), 'one')
        ..addDraft(headAnchor(helperChangedLine - 1), 'two')
        ..addDraft(headAnchor(2, path: 'b.toy'), 'three');
      expect(s.draftCounts, {helperId: 2, utilId: 1});
      expect(s.threadCounts, {logId: 1});
    });

    test('drafts off the diff after a reload are orphaned but kept', () async {
      final s = await ready(target: _pr, backend: FakeBackend());
      final onHelper = s.addDraft(headAnchor(helperChangedLine), 'still here');
      final onLog = s.addDraft(headAnchor(logChangedLine), 'log line');
      expect(s.orphanedDrafts, isEmpty);

      s.reload();
      loader.jobs.last.complete(await version2());
      await _settle();
      expect(s.drafts.map((d) => d.id), [onHelper.id, onLog.id]);
      expect(s.orphanedDrafts.map((d) => d.id), [onLog.id]);
      expect(s.postableDrafts.map((d) => d.id), [onHelper.id]);
      expect(s.draftCounts, {helperId: 1});
    });

    test('rows outside hunks accept comments only in local reviews', () async {
      final pr = await ready(target: _pr, backend: FakeBackend());
      pr.addDraft(headAnchor(helperOutsideHunkLine), 'context');
      expect(pr.orphanedDrafts, hasLength(1));

      final local = await ready();
      local.addDraft(headAnchor(helperOutsideHunkLine), 'context');
      expect(local.orphanedDrafts, isEmpty);
    });

    test('a range must stay within one block', () async {
      final s = await ready(target: _pr, backend: FakeBackend());
      s.addDraft(
        headAnchor(logChangedLine, start: helperChangedLine),
        'spans two blocks',
      );
      s.addDraft(
        headAnchor(helperChangedLine, start: helperChangedLine - 2),
        'fine',
      );
      expect(s.orphanedDrafts.single.body, 'spans two blocks');
    });
  });

  group('submit', () {
    test(
      'sends the head commit and the postable drafts, then clears them',
      () async {
        final backend = FakeBackend();
        final s = await ready(target: _pr, backend: backend);
        final good = s.addDraft(headAnchor(helperChangedLine), 'good');
        s.addDraft(headAnchor(helperOutsideHunkLine), 'orphan');
        await s.submit(ReviewEvent.requestChanges, 'Please fix');

        final sent = backend.submissions.single;
        expect(sent.commitId, 'h' * 40);
        expect(sent.event, ReviewEvent.requestChanges);
        expect(sent.body, 'Please fix');
        expect(sent.comments.map((d) => d.id), [good.id]);
        expect(sent.comments.single.anchor, headAnchor(helperChangedLine));

        final state = s.submitState as SubmitSucceeded;
        expect(state.review.url, contains('pullrequestreview-7'));
        expect(state.commentCount, 1);
        expect(s.drafts.single.body, 'orphan');
        expect(s.reviewBody, isEmpty);
        await _settle();
        expect(backend.listCalls, 2);
      },
    );

    test('a failure keeps drafts and body and shows GitHub’s errors', () async {
      final backend = FakeBackend()
        ..submitError = GitHubValidationException(
          message: 'Unprocessable Entity',
          errors: ['Line could not be resolved', 'Path is invalid'],
        );
      final s = await ready(target: _pr, backend: backend);
      s.addDraft(headAnchor(helperChangedLine), 'good');
      await s.submit(ReviewEvent.comment, 'Body');
      final state = s.submitState as SubmitFailed;
      expect(state.error.details, [
        'Line could not be resolved',
        'Path is invalid',
      ]);
      expect(s.drafts, hasLength(1));
      expect(s.reviewBody, 'Body');
    });
  });

  test('reply posts immediately and appends the comment', () async {
    final root = ReviewComment(
      id: 1,
      path: 'a.toy',
      anchor: headAnchor(logChangedLine),
      author: const ReviewUser(login: 'x'),
      body: 'root',
      createdAt: DateTime.utc(2026),
    );
    final backend = FakeBackend(comments: [root]);
    final s = await ready(target: _pr, backend: backend);
    await _settle();
    await s.reply(1, 'Thanks');
    expect(s.comments.last.body, 'Thanks');
    expect(s.comments.last.inReplyToId, 1);

    backend.replyError = GitHubException(message: 'down', statusCode: 502);
    await expectLater(
      s.reply(1, 'again'),
      throwsA(
        isA<ReplyFailedException>().having(
          (e) => '$e',
          'message',
          contains('HTTP 502'),
        ),
      ),
    );
  });

  test('failing to load comments is a warning, not fatal', () async {
    final backend = FakeBackend()..listError = GitHubException(message: 'x');
    final s = await ready(target: _pr, backend: backend);
    await _settle();
    expect(s.phase, LoadPhase.ready);
    expect(s.warnings.single, startsWith('Existing comments could not'));
  });

  test('export renders title, body and quoted snippets', () async {
    final s = await ready();
    s.reviewBody = 'Overall fine.';
    s.addDraft(
      headAnchor(helperChangedLine, start: helperChangedLine - 1),
      'Check this',
    );
    s.addDraft(headAnchor(2, path: 'b.toy'), 'And this');
    final md = s.exportMarkdown();
    expect(
      md,
      '# Review: Fake change\n'
      '\n'
      'repo · `main` ← `feature` · bbbbbbbbbb..hhhhhhhhhh\n'
      '\n'
      'Overall fine.\n'
      '\n'
      '## Comments (2)\n'
      '\n'
      '### a.toy:12-13\n'
      '\n'
      '> ```diff\n'
      '>    a5\n'
      '> -  two\n'
      '> +  three\n'
      '> ```\n'
      '\n'
      'Check this\n'
      '\n'
      '### b.toy:2\n'
      '\n'
      '> ```diff\n'
      '> +  b\n'
      '> ```\n'
      '\n'
      'And this',
    );
  });

  test('state persists across sessions with the same key', () async {
    final store = MemorySessionStore();
    final first = await ready(store: store);
    first
      ..addDraft(headAnchor(helperChangedLine), 'persisted')
      ..setViewed(utilId, true)
      ..reviewBody = 'Body';
    first.dispose();
    disposed.add(first);
    await _settle();

    final second = await ready(store: store);
    await _settle();
    expect(second.drafts.single.body, 'persisted');
    expect(second.viewedIds, {utilId});
    expect(second.reviewBody, 'Body');
    expect((await store.recentReviews()).single.title, 'Fake change');
  });

  test('dispose cancels loading and closes the services', () async {
    var closed = false;
    final s = session(onClose: () => closed = true);
    s.dispose();
    disposed.add(s);
    expect(loader.jobs.single.cancelled, isTrue);
    expect(closed, isTrue);
  });

  test('highlights are computed lazily and announced', () async {
    final s = await ready();
    final block = s.analysis!.graph.blocks[helperId]!;
    var notified = false;
    s.addListener(() => notified = true);
    expect(s.highlightsFor(block, DiffSide.head), isNull);
    await _settle();
    expect(notified, isTrue);
    final tokens = s.highlightsFor(block, DiffSide.head)!;
    expect(tokens[5].single.scope, 'keyword');
  });
}

final disposed = <ReviewSession>{};
