// End to end: a real git repository, the real isolate loader, the real
// tree-sitter analyzer and highlighter, and the real review screen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/change_sources.dart';
import 'package:yggdrasil/src/session/highlighting.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_services.dart';
import 'package:yggdrasil/src/session/session_store.dart';
import 'package:yggdrasil/src/widgets/diff/comment_composer.dart';
import 'package:yggdrasil/src/widgets/diff/block_header.dart';
import 'package:yggdrasil/src/widgets/forest/forest_view.dart';

import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/git_fixture.dart';
import '../support/harness.dart';

const _token = 'gho_e2e_reviewer_token';
const _ref = PullRequestRef(owner: 'acme', repo: 'demo', number: 7);

/// Reports the local range `main...feature` of the clone in the spec as pull
/// request [_ref]. Runs in the loading isolate.
ChangeSource _pullRequestSource(ReviewTarget target, http.Client client) =>
    _AsPullRequest(
      LocalGitChangeSource(
        (target.spec as PullRequestSpec).clonePath!,
        base: 'main',
        head: 'feature',
      ),
    );

final class _AsPullRequest implements ChangeSource {
  _AsPullRequest(this._inner);

  final ChangeSource _inner;

  @override
  Future<ChangeSetInfo> info() async {
    final i = await _inner.info();
    return ChangeSetInfo(
      title: 'Validate requests',
      baseSha: i.baseSha,
      headSha: i.headSha,
      baseLabel: 'main',
      headLabel: 'acme:feature',
      url: 'https://github.com/acme/demo/pull/7',
      pullRequest: _ref,
      author: 'kim',
    );
  }

  @override
  Future<List<FileChange>> files() => _inner.files();

  @override
  Future<String?> read(String path, DiffSide side) => _inner.read(path, side);
}

Finder _plus(String line) => find.byTooltip(
  'Add a comment on line $line (drag or Shift+click to select lines)',
);

final _composerField = find.descendant(
  of: find.byType(CommentComposer),
  matching: find.byType(TextField),
);

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'timed out');
}

void main() {
  late Directory repo;
  late String headSha;
  setUpAll(() async {
    repo = await createPolyglotRepo();
    headSha = (await Process.run('git', [
      'rev-parse',
      'feature',
    ], workingDirectory: repo.path)).stdout.toString().trim();
  });
  tearDownAll(() => repo.deleteSync(recursive: true));

  late ReviewSession session;

  Future<void> open(
    WidgetTester tester,
    ReviewSpec spec, {
    ReviewBackend? backend,
    ChangeSourceFactory sourceFactory = createChangeSource,
  }) async {
    useDesktopWindow(tester, size: const Size(1600, 1000));
    final services = fakeAppServices(
      github: FakeGitHubAccess(
        cliToken: _token,
        users: {_token: const GitHubUser(login: 'me')},
      ),
      createSession: (spec, token) => session = ReviewSession(
        target: ReviewTarget(spec, token: token),
        services: SessionServices(
          loader: IsolateAnalysisLoader(sourceFactory: sourceFactory),
          store: MemorySessionStore(),
          highlighter: TreeSitterHighlighter(),
          backend: backend,
        ),
      ),
    );
    await pumpApp(tester, services, review: spec);
    await _waitFor(tester, () => find.byType(ForestView).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String blockId) async {
    session.select(blockId);
    await tester.pump();
    // Highlights are computed after the first frame of a block.
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('local range: tree, rows, highlighting, comment, export', (
    tester,
  ) async {
    await open(
      tester,
      LocalRangeSpec(repoPath: repo.path, base: 'main', head: 'feature'),
    );
    expect(session.analysis!.warnings, isEmpty);
    // The analyzer's call resolution and definition rules are still being
    // revised, so the tree is checked by invariants rather than exact shape.
    final analysis = session.analysis!;
    final forestRows = tester
        .widget<ForestView>(find.byType(ForestView))
        .controller
        .rows
        .where((r) => !r.isHeader);
    final primary = [
      for (final r in forestRows)
        if (r.node!.kind == TreeNodeKind.block) r.blockId,
    ];
    expect(primary.toSet(), analysis.graph.blocks.keys.toSet());
    expect(primary, hasLength(primary.toSet().length), reason: 'once each');
    expect(
      analysis.graph.blocks.keys,
      containsAll([
        'src/server.rs#Server::run',
        'src/server.rs#handle',
        'src/server.rs#validate',
        'src/server.rs#legacy_log',
        'src/server.rs#defaults',
        'web/client.ts#Client.fetchUser',
        'web/client.ts#parseUser',
        'tools/report.py#format_row',
        'README.md',
      ]),
    );
    bool calls(String from, String to) =>
        analysis.graph.outgoing(from).any((e) => e.to == to);
    expect(calls('src/server.rs#Server::run', 'src/server.rs#handle'), isTrue);
    expect(calls('src/server.rs#handle', 'src/server.rs#validate'), isTrue);
    expect(
      analysis.forest.callTrees.map((t) => t.blockId),
      contains('src/server.rs#Server::run'),
    );
    // Every changed line of every file belongs to exactly one block.
    final numstat = (await tester.runAsync(
      () => Process.run('git', [
        'diff',
        '--numstat',
        'main...feature',
      ], workingDirectory: repo.path),
    ))!.stdout.toString();
    for (final line in numstat.trim().split('\n')) {
      final [added, removed, path] = line.split('\t');
      final inFile = analysis.graph.blocks.values.where((b) => b.path == path);
      expect(
        (
          inFile.fold<int>(0, (n, b) => n + b.additions),
          inFile.fold<int>(0, (n, b) => n + b.deletions),
        ),
        (int.parse(added), int.parse(removed)),
        reason: path,
      );
    }
    final blocks = session.analysis!.graph.blocks;
    expect(blocks['src/server.rs#legacy_log']!.changeType, ChangeType.removed);
    expect(blocks['src/server.rs#validate']!.changeType, ChangeType.added);

    await select(tester, 'src/server.rs#handle');
    expect(
      tester.widget<BlockHeader>(find.byType(BlockHeader)).block.id,
      'src/server.rs#handle',
    );
    final rows = session.analysis!.diffs['src/server.rs#handle']!.rows;
    expect(
      [
        for (final r in rows)
          '${r.kind.name} ${r.baseLine} ${r.headLine} ${r.text}',
      ],
      [
        'context 20 26 fn handle(req: String) {',
        'removed 21 null     legacy_log(&req);',
        'added null 27     if !validate(&req) {',
        'added null 28         return;',
        'added null 29     }',
        'context 22 30     println!("{}", req);',
        'context 23 31 }',
      ],
    );
    expect(find.text('Called by'), findsOneWidget);
    expect(find.text('Calls'), findsOneWidget);

    // Real tree-sitter highlighting reached the rows: `fn` is a keyword.
    final block = blocks['src/server.rs#handle']!;
    final head = session.highlightsFor(block, DiffSide.head)!;
    expect(head[25].map((t) => t.scope), contains(startsWith('keyword')));
    final base = session.highlightsFor(block, DiffSide.base)!;
    expect(base[20], isNotEmpty);
    final code = tester.widget<RichText>(
      find.byWidgetPredicate(
        (w) =>
            w is RichText && w.text.toPlainText() == 'fn handle(req: String) {',
      ),
    );
    final colors = <Color?>{};
    code.text.visitChildren((span) {
      colors.add(span.style?.color);
      return true;
    });
    expect(colors.length, greaterThan(2), reason: 'several token colours');

    // Local reviews accept comments anywhere, even outside hunks.
    await select(tester, 'src/server.rs#defaults');
    final timeout = session.analysis!.diffs['src/server.rs#defaults']!.rows
        .firstWhere((r) => r.text.contains('"timeout"'));
    expect(timeout.inHunk, isFalse);
    expect(_plus('${timeout.headLine}'), findsOneWidget);
    await select(tester, 'src/server.rs#handle');
    await tester.tap(_plus('27'));
    await tester.pump();
    await tester.enterText(_composerField, 'Log rejected requests?');
    await tester.pump();
    await tester.tap(find.text('Add review comment'));
    await tester.pumpAndSettle();
    expect(
      session.drafts.single.anchor,
      const CommentAnchor(path: 'src/server.rs', side: DiffSide.head, line: 27),
    );
    expect(find.text('1 draft'), findsOneWidget);
    expect(tester.widget<ForestView>(find.byType(ForestView)).draftCounts, {
      'src/server.rs#handle': 1,
    });

    final markdown = session.exportMarkdown();
    expect(markdown, contains('### src/server.rs:27\n'));
    expect(markdown, contains('> +    if !validate(&req) {\n'));
    expect(markdown, contains('Log rejected requests?'));
  });

  testWidgets('pull request: hunk rows only, submit with the head commit', (
    tester,
  ) async {
    final backend = FakeBackend();
    await open(
      tester,
      PullRequestSpec(_ref, clonePath: repo.path),
      backend: backend,
      sourceFactory: _pullRequestSource,
    );
    expect(find.text('acme/demo #7'), findsOneWidget);
    expect(find.text('Finish review'), findsOneWidget);

    await select(tester, 'src/server.rs#defaults');
    final rows = session.analysis!.diffs['src/server.rs#defaults']!.rows;
    for (final r in rows) {
      final plus = _plus(
        r.kind == DiffRowKind.removed ? '${r.baseLine} (old)' : '${r.headLine}',
      );
      expect(plus, r.inHunk ? findsOneWidget : findsNothing, reason: r.text);
    }
    expect(rows.where((r) => !r.inHunk), isNotEmpty);

    final keepalive = rows.firstWhere(
      (r) => r.kind == DiffRowKind.added && r.text.contains('keepalive'),
    );
    await tester.tap(_plus('${keepalive.headLine}'));
    await tester.pump();
    await tester.enterText(_composerField, 'Why 90?');
    await tester.pump();
    await tester.tap(find.text('Add review comment'));
    await tester.pumpAndSettle();

    expect(session.postableDrafts, hasLength(1));
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit review'));
    await tester.pumpAndSettle();
    final sent = backend.submissions.single;
    expect(sent.commitId, headSha);
    expect(sent.event, ReviewEvent.comment);
    expect(
      sent.comments.single.anchor,
      CommentAnchor(
        path: 'src/server.rs',
        side: DiffSide.head,
        line: keepalive.headLine!,
      ),
    );
    expect(sent.comments.single.body, 'Why 90?');
  });
}
