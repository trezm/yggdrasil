import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/theme/review_colors.dart';
import 'package:yggdrasil/src/widgets/diff/block_diff_view.dart';
import 'package:yggdrasil/src/widgets/diff/diff_code_row.dart';
import 'package:yggdrasil/src/widgets/diff/diff_parts.dart';

import 'support/harness.dart';
import 'support/synthetic_diff.dart';

const _handle = 'src/server.rs#Server::handle_request';
const _route = 'src/server.rs#Server::route';

Future<SampleReview> _pumpSample(
  WidgetTester tester,
  String id, {
  ValueChanged<String>? onOpenBlock,
}) async {
  useDesktopWindow(tester, size: const Size(1200, 2400));
  final s = buildSampleReview();
  final block = s.block(id);
  await tester.pumpWidget(
    harness(
      BlockDiffView(
        block: block,
        diff: s.diff(id),
        graph: s.graph,
        headHighlights: s.headHighlights[block.path],
        baseHighlights: s.baseHighlights[block.path],
        onOpenBlock: onOpenBlock,
        onAddDraft: (_, _) {},
      ),
    ),
  );
  return s;
}

Finder _code(String text) => find.textContaining(text, findRichText: true);

/// The TextSpan leaf with exactly [text] inside the row containing [line].
TextSpan? _leaf(WidgetTester tester, String line, String text) {
  final rich = tester.widget<RichText>(_code(line).first);
  TextSpan? found;
  rich.text.visitChildren((span) {
    if (span is TextSpan && span.text == text) {
      found = span;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  testWidgets('renders rows with line numbers and markers', (tester) async {
    await tester.pumpWidget(
      harness(
        BlockDiffView(
          block: syntheticBlock,
          diff: syntheticDiff,
          onAddDraft: (_, _) {},
        ),
      ),
    );
    final rows = tester
        .widgetList<DiffCodeRow>(find.byType(DiffCodeRow))
        .toList();
    expect(rows, hasLength(8));
    expect(find.text('10'), findsNWidgets(2));
    expect(find.text('36'), findsOneWidget);
    expect(find.text('+'), findsNWidgets(2));
    expect(find.text('−'), findsOneWidget);
    expect(find.text('20 lines not shown'), findsOneWidget);
    // Removed rows show only the base line number.
    final removed = find.ancestor(
      of: _code('two();'),
      matching: find.byType(DiffCodeRow),
    );
    expect(
      find.descendant(of: removed, matching: find.text('12')),
      findsOneWidget,
    );
  });

  testWidgets('collapses long unchanged runs and expands them on click', (
    tester,
  ) async {
    await _pumpSample(tester, _handle);
    expect(find.byType(DiffCollapsedRow), findsOneWidget);
    expect(find.text('21 unchanged lines'), findsOneWidget);
    expect(_code('Keep-alive is negotiated'), findsNothing);
    // Three context rows are kept next to the change.
    expect(_code('.map(|addr| addr.to_string())'), findsOneWidget);
    await tester.tap(find.text('21 unchanged lines'));
    await tester.pump();
    expect(_code('Keep-alive is negotiated'), findsOneWidget);
    expect(find.byType(DiffCollapsedRow), findsNothing);
  });

  testWidgets('applies highlight tokens by side', (tester) async {
    await _pumpSample(tester, _handle);
    const colors = ReviewColors.light;
    expect(
      _leaf(tester, 'let started = Instant::now();', 'let')!.style,
      colors.styleFor('keyword'),
    );
    expect(
      _leaf(tester, 'let started = Instant::now();', 'Instant')!.style,
      colors.styleFor('type'),
    );
    // A removed row is highlighted from the base file.
    expect(
      _leaf(tester, 'fn handle_request(&self, mut stream', 'fn')!.style,
      colors.styleFor('keyword'),
    );
  });

  testWidgets('tolerates missing and out-of-range highlights', (tester) async {
    await tester.pumpWidget(
      harness(
        BlockDiffView(
          block: syntheticBlock,
          diff: syntheticDiff,
          headHighlights: const [
            [HighlightToken(0, 99, 'keyword')],
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(_code('tail();'), findsOneWidget);
  });

  testWidgets('call-site links open their target', (tester) async {
    final opened = <String>[];
    await _pumpSample(tester, _handle, onOpenBlock: opened.add);
    await tester.tap(find.widgetWithText(CallSiteLink, 'parse_request').last);
    await tester.tap(find.widgetWithText(CallSiteLink, 'legacy_dispatch'));
    expect(opened, [
      'src/parse.rs#parse_request',
      'src/server.rs#legacy_dispatch',
    ]);
    final link = tester.widget<CallSiteLink>(
      find.widgetWithText(CallSiteLink, 'route'),
    );
    expect(link.tooltip, 'Server::route');
  });

  testWidgets('ambiguous call sites use the dimmed link style', (tester) async {
    await _pumpSample(tester, _route);
    final link = tester.widget<CallSiteLink>(
      find.widgetWithText(CallSiteLink, 'handle'),
    );
    expect(link.tooltip, contains('name-only'));
    expect(link.style.decorationStyle, TextDecorationStyle.dashed);
  });

  testWidgets('shows a placeholder for blocks without rows', (tester) async {
    final s = buildSampleReview();
    await tester.pumpWidget(
      harness(
        BlockDiffView(
          block: s.block('assets/logo.png'),
          diff: s.diff('assets/logo.png'),
        ),
      ),
    );
    expect(find.textContaining('No textual diff for logo.png'), findsOneWidget);
  });

  testWidgets('long lines scroll horizontally as one; gutters stay', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(700, 600));
    final long = 'x' * 400;
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: '',
      rows: [
        DiffRow(kind: DiffRowKind.added, text: long, headLine: 1, inHunk: true),
        const DiffRow(
          kind: DiffRowKind.added,
          text: 'short',
          headLine: 2,
          inHunk: true,
        ),
      ],
    );
    await tester.pumpWidget(
      harness(BlockDiffView(block: syntheticBlock, diff: diff)),
    );
    final bar = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    expect(bar, findsOneWidget);
    final gutterBefore = tester.getTopLeft(find.text('1'));
    final codeBefore = tester.getTopLeft(_code('short'));

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getCenter(_code('short'))),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(150, 0)));
    await tester.pump();

    final controller = tester.widget<SingleChildScrollView>(bar).controller!;
    expect(controller.offset, 150);
    expect(tester.getTopLeft(find.text('1')), gutterBefore);
    expect(tester.getTopLeft(_code('short')).dx, codeBefore.dx - 150);
    expect(tester.getTopLeft(_code('xxxx')).dx, codeBefore.dx - 150);
  });

  testWidgets('jumps directly to a finding in a long virtualised function', (
    tester,
  ) async {
    useDesktopWindow(tester);
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: 'long',
      rows: [
        for (var i = 1; i <= 1800; i++)
          DiffRow(
            kind: DiffRowKind.added,
            text: 'line $i;',
            headLine: i,
            inHunk: true,
          ),
      ],
    );
    final comments = [
      for (final i in [12, 25, 1480])
        ReviewComment(
          id: i,
          path: syntheticBlock.path,
          anchor: CommentAnchor(
            path: syntheticBlock.path,
            side: DiffSide.head,
            line: i,
          ),
          author: const ReviewUser(login: 'reviewer'),
          body: 'Finding $i',
          createdAt: DateTime.utc(2026),
        ),
    ];
    Widget view(int request) => harness(
      BlockDiffView(
        block: syntheticBlock,
        diff: diff,
        comments: comments,
        revealThread: request == 0 ? null : (id: 1480, request: request),
      ),
    );
    await tester.pumpWidget(view(0));
    expect(_code('line 1480;'), findsNothing);
    await tester.pumpWidget(view(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('thread-1480')), findsOneWidget);
    expect(tester.getTopLeft(_code('line 1480;')).dy, inInclusiveRange(0, 450));
    expect(find.byType(DiffCodeRow).evaluate().length, lessThan(80));
  });

  testWidgets('stays virtualised for a 3,000-row block', (tester) async {
    useDesktopWindow(tester, size: const Size(1200, 900));
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: '',
      rows: [
        for (var i = 1; i <= 3000; i++)
          DiffRow(
            kind: i.isEven ? DiffRowKind.added : DiffRowKind.context,
            text: 'line $i;',
            baseLine: i,
            headLine: i,
            inHunk: true,
          ),
      ],
    );
    await tester.pumpWidget(
      harness(
        BlockDiffView(block: syntheticBlock, diff: diff, onAddDraft: (_, _) {}),
      ),
    );
    expect(find.byType(DiffCodeRow).evaluate().length, lessThan(80));
    await tester.fling(find.byType(ListView), const Offset(0, -20000), 8000);
    await tester.pumpAndSettle();
    expect(find.byType(DiffCodeRow).evaluate().length, lessThan(80));
    expect(_code('line 1;'), findsNothing);
  });
}
