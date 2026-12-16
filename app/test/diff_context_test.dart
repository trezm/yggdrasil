import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/ygg_core.dart';
import 'package:yggdrasil/src/widgets/diff/block_diff_view.dart';
import 'package:yggdrasil/src/widgets/diff/diff_code_row.dart';
import 'package:yggdrasil/src/widgets/diff/diff_layout.dart';

import 'support/harness.dart';
import 'support/synthetic_diff.dart';

Finder _code(String text) => find.textContaining(text, findRichText: true);

Finder _plus(String line) => find.byTooltip(
  'Add a comment on line $line (drag or Shift+click to select lines)',
);

final _file = FileChange(
  path: syntheticPath,
  status: FileStatus.modified,
  hunks: parsePatch('''@@ -11,3 +11,4 @@
     one();
-    two();
+    three();
+    four();
     five();
@@ -35 +36 @@
 tail();
'''),
);

final _head = [
  for (var n = 1; n <= 60; n++)
    syntheticDiff.rows.where((r) => r.headLine == n).firstOrNull?.text ??
        'line $n;',
].join('\n');

void main() {
  test('unavailable or mismatched source never fills a gap between hunks', () {
    for (final source in [null, _head.replaceFirst('three();', 'stale();')]) {
      expect(DiffContext(_file, source).gaps(syntheticDiff.rows), isEmpty);
    }
    final context = DiffContext(_file, _head);
    final gaps = context.gaps(syntheticDiff.rows);
    expect(gaps.keys, [0, 7, 9]);
    expect(gaps.values.map((gap) => gap.count), [9, 20, 24]);
    final firstHidden = context.rowAt(
      gaps[7]!.start - syntheticDiff.rows.length,
    );
    expect((firstHidden.baseLine, firstHidden.headLine), (15, 16));
  });

  testWidgets('reveal both ends of a gap without losing rows or anchors', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(1200, 1800));
    Widget view({bool split = false, int reset = 0}) => harness(
      BlockDiffView(
        block: syntheticBlock,
        diff: syntheticDiff,
        file: _file,
        headText: _head,
        sideBySide: split,
        resetContext: reset,
        allowCommentsOutsideHunks: true,
        onAddDraft: (_, _) {},
      ),
    );
    Future<void> reveal(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(view());
    final up = find.byTooltip('Expand up');
    final down = find.byTooltip('Expand down');
    expect(up, findsNWidgets(2));
    expect(down, findsNWidgets(2));
    await reveal(up.last);
    expect(_code('line 26;'), findsOneWidget);
    expect(_code('line 25;'), findsNothing);
    expect(find.text('10 surrounding lines'), findsOneWidget);
    await reveal(down.first);
    await reveal(up.first);
    await reveal(down.last);
    expect(_code('line 1;'), findsOneWidget);
    expect(_code('line 46;'), findsOneWidget);
    expect(_code('line 47;'), findsNothing);
    expect(_plus('26'), findsNothing);
    expect(_plus('36'), findsOneWidget);
    await tester.pumpWidget(view(split: true));
    await tester.pumpAndSettle();
    expect(_code('line 25;'), findsNWidgets(2));
    await reveal(find.text('14 surrounding lines'));
    final head = tester
        .widgetList<DiffCodeRow>(find.byType(DiffCodeRow))
        .where((r) => r.column == DiffSide.head)
        .map((r) => r.row.headLine);
    expect(head, [for (var i = 1; i <= 60; i++) i]);
    await tester.pumpWidget(view(split: true, reset: 1));
    expect(_code('line 25;'), findsNothing);
    expect(find.text('20 surrounding lines'), findsOneWidget);
  });

  testWidgets('opening a fold at the bottom brings new lines into view', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(450, 300));
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: '',
      rows: [
        for (var i = 1; i <= 60; i++)
          DiffRow(
            kind: i <= 10 || i == 60 ? DiffRowKind.added : DiffRowKind.context,
            headLine: i,
            text: 'line $i;',
          ),
      ],
    );
    await tester.pumpWidget(
      harness(BlockDiffView(block: syntheticBlock, diff: diff)),
    );
    await tester.tap(find.byTooltip('Expand down'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(_code('line 23;')).dy, inInclusiveRange(0, 300));
    expect(_code('line 24;'), findsNothing);
    await tester.tap(find.byTooltip('Expand up'));
    await tester.pumpAndSettle();
    expect(_code('line 47;'), findsOneWidget);
    expect(_code('line 46;'), findsNothing);
    expect(find.text('23 unchanged lines'), findsOneWidget);
  });

  testWidgets('split edits pair by line with threads below both sides', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(1200, 1200));
    await tester.pumpWidget(
      harness(
        BlockDiffView(
          block: syntheticBlock,
          diff: syntheticDiff,
          sideBySide: true,
          comments: [
            comment(
              1,
              'Old',
              anchor: const CommentAnchor(
                path: syntheticPath,
                side: DiffSide.base,
                line: 12,
              ),
            ),
            comment(2, 'New', anchor: headAnchor(12)),
          ],
        ),
      ),
    );
    final old = tester.getTopLeft(_code('two();'));
    final added = tester.getTopLeft(_code('three();'));
    expect(old.dy, added.dy);
    expect(old.dx, lessThan(added.dx));
    final next = tester.getTopLeft(_code('four();'));
    for (final id in [1, 2]) {
      final thread = find.byKey(ValueKey('thread-$id'));
      expect(tester.getTopLeft(thread).dy, greaterThan(old.dy));
      expect(tester.getBottomLeft(thread).dy, lessThan(next.dy));
    }
    expect(next.dx, added.dx);
    expect(find.text('20 lines not shown'), findsOneWidget);
    expect(_code('one();'), findsNWidgets(2));
  });

  testWidgets('switching layout preserves the draft text and selected side', (
    tester,
  ) async {
    useDesktopWindow(tester);
    final submitted = <(DiffSide, int, String)>[];
    Widget view(bool split, {bool entire = false}) => harness(
      BlockDiffView(
        block: syntheticBlock,
        diff: syntheticDiff,
        sideBySide: split,
        headOnly: entire,
        onAddDraft: (a, body) => submitted.add((a.side, a.line, body)),
      ),
    );
    await tester.pumpWidget(view(true));
    await tester.tap(_plus('12 (old)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'On the original');
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add review comment'));
    await tester.pumpAndSettle();
    expect(submitted, [(DiffSide.base, 12, 'On the original')]);

    await tester.pumpWidget(view(true, entire: true));
    expect(_plus('12 (old)'), findsNothing);
    expect(_plus('11'), findsOneWidget);
    await tester.tap(_plus('12'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'On the change');
    await tester.pump();
    await tester.tap(find.text('Add review comment'));
    await tester.pumpAndSettle();
    expect(submitted.last, (DiffSide.head, 12, 'On the change'));
  });

  testWidgets('switching deep in a large diff keeps the visible edit', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(1100, 540));
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: '',
      rows: [
        for (var i = 2; i <= 2400; i += 2) ...[
          DiffRow(kind: DiffRowKind.removed, baseLine: i, text: 'old $i;'),
          DiffRow(kind: DiffRowKind.added, headLine: i, text: 'new $i;'),
          DiffRow(
            kind: DiffRowKind.context,
            headLine: i + 1,
            baseLine: i + 1,
            text: 'ctx $i;',
          ),
        ],
      ],
    );
    Widget view(bool split) => harness(
      BlockDiffView(
        block: syntheticBlock,
        diff: diff,
        sideBySide: split,
        comments: [comment(7, 'Look here', anchor: headAnchor(880))],
        revealThread: (id: 7, request: 1),
      ),
    );
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    for (final split in [true, false]) {
      await tester.pumpWidget(view(split));
      await tester.pumpAndSettle();
      expect(tester.getCenter(_code('new 880;')).dy, inInclusiveRange(0, 540));
      expect(find.byKey(const ValueKey('thread-7')), findsOneWidget);
      expect(find.byType(DiffCodeRow).evaluate().length, lessThan(125));
    }
  });

  testWidgets('narrow split panes scroll together with fixed gutters', (
    tester,
  ) async {
    useDesktopWindow(tester, size: const Size(410, 360));
    final diff = BlockDiff(
      blockId: syntheticBlock.id,
      fingerprint: '',
      rows: [
        DiffRow(
          kind: DiffRowKind.context,
          baseLine: 1,
          headLine: 1,
          text: 'x' * 120,
        ),
      ],
    );
    await tester.pumpWidget(
      harness(
        BlockDiffView(block: syntheticBlock, diff: diff, sideBySide: true),
      ),
    );
    final positions = [
      find.text('1').first,
      find.text('1').last,
      _code('xxx').first,
      _code('xxx').last,
    ];
    final before = positions.map(tester.getTopLeft).toList();
    final scroll = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    scroll.controller!.jumpTo(150);
    await tester.pump();
    for (final (i, finder) in positions.indexed) {
      expect(tester.getTopLeft(finder).dx, before[i].dx - (i < 2 ? 0 : 150));
    }
  });
}
