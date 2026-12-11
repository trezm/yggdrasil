import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/widgets/diff/block_diff_view.dart';
import 'package:yggdrasil/src/widgets/diff/diff_code_row.dart';

import 'support/harness.dart';
import 'support/synthetic_diff.dart';

Finder _plus(String line) => find.byTooltip(
  'Add a comment on line $line (drag or Shift+click to select lines)',
);

Finder _code(String text) => find.textContaining(text, findRichText: true);

Future<List<(CommentAnchor, String)>> _pump(
  WidgetTester tester, {
  bool outsideHunks = false,
  List<DraftComment> drafts = const [],
  List<ReviewComment> comments = const [],
  void Function(String, String)? onUpdate,
  ValueChanged<String>? onDelete,
  Future<void> Function(int, String)? onReply,
}) async {
  useDesktopWindow(tester, size: const Size(1200, 1600));
  final added = <(CommentAnchor, String)>[];
  await tester.pumpWidget(
    harness(
      BlockDiffView(
        block: syntheticBlock,
        diff: syntheticDiff,
        drafts: drafts,
        comments: comments,
        allowCommentsOutsideHunks: outsideHunks,
        now: DateTime.utc(2026, 12, 10, 12),
        onAddDraft: (a, b) => added.add((a, b)),
        onUpdateDraft: onUpdate ?? (_, _) {},
        onDeleteDraft: onDelete ?? (_) {},
        onReply: onReply ?? (_, _) async {},
      ),
    ),
  );
  return added;
}

Future<void> _shiftTap(WidgetTester tester, Finder finder) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.tap(finder);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

Future<void> _submit(WidgetTester tester, String body) async {
  await tester.enterText(find.byType(TextField), body);
  await tester.pump();
  await tester.tap(find.text('Add review comment'));
  await tester.pump();
}

void main() {
  testWidgets('"+" only on commentable rows; others explain why', (
    tester,
  ) async {
    await _pump(tester);
    for (final line in ['11', '12 (old)', '12', '13', '14', '36']) {
      expect(_plus(line), findsOneWidget, reason: line);
    }
    expect(_plus('10'), findsNothing);
    expect(_plus('15'), findsNothing);
    final outside = find.ancestor(
      of: _code('fn a() {'),
      matching: find.byType(DiffCodeRow),
    );
    expect(
      find.descendant(
        of: outside,
        matching: find.byTooltip(kNotCommentableMessage),
      ),
      findsOneWidget,
    );
  });

  testWidgets('allowCommentsOutsideHunks makes every line row commentable', (
    tester,
  ) async {
    await _pump(tester, outsideHunks: true);
    expect(_plus('10'), findsOneWidget);
    expect(_plus('15'), findsOneWidget);
    expect(find.byTooltip(kNotCommentableMessage), findsNothing);
  });

  testWidgets('single-line comment has the exact anchor', (tester) async {
    final added = await _pump(tester);
    await tester.tap(_plus('12'));
    await tester.pump();
    expect(find.text('Commenting on line 12'), findsOneWidget);
    await _submit(tester, 'Why three?');
    expect(added, [(headAnchor(12), 'Why three?')]);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('comment on a removed line anchors on the base side', (
    tester,
  ) async {
    final added = await _pump(tester);
    await tester.tap(_plus('12 (old)'));
    await tester.pump();
    await _submit(tester, 'gone');
    expect(
      added.single.$1,
      const CommentAnchor(path: syntheticPath, side: DiffSide.base, line: 12),
    );
  });

  testWidgets('shift-click selects a multi-line range across sides', (
    tester,
  ) async {
    final added = await _pump(tester);
    await tester.tap(_plus('12 (old)'));
    await tester.pump();
    await _shiftTap(tester, _plus('14'));
    final selected = tester
        .widgetList<DiffCodeRow>(find.byType(DiffCodeRow))
        .where((r) => r.selected);
    expect(selected.map((r) => r.index), [2, 3, 4, 5]);
    expect(find.text('Commenting on lines 12 (old) – 14'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'range');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(added, [
      (headAnchor(14, start: 12, startSide: DiffSide.base), 'range'),
    ]);
  });

  testWidgets('a range is clamped at the first non-commentable row', (
    tester,
  ) async {
    final added = await _pump(tester);
    await tester.tap(_plus('13'));
    await tester.pump();
    await _shiftTap(tester, _plus('36'));
    await _submit(tester, 'clamped');
    expect(added.single.$1, headAnchor(14, start: 13));
  });

  testWidgets(
    'dragging from "+" selects a range, clamped at non-commentable rows',
    (tester) async {
      final added = await _pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(_plus('11')),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 6));
      await gesture.moveTo(tester.getCenter(_code('fn a() {')));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(_code('four();')));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      final selected = tester
          .widgetList<DiffCodeRow>(find.byType(DiffCodeRow))
          .where((r) => r.selected);
      expect(selected.map((r) => r.index), [1, 2, 3, 4]);
      await _submit(tester, 'dragged');
      expect(added.single.$1, headAnchor(13, start: 11));
    },
  );

  testWidgets('Esc cancels and an empty body cannot be submitted', (
    tester,
  ) async {
    final added = await _pump(tester);
    await tester.tap(_plus('11'));
    await tester.pump();
    final button = find.widgetWithText(FilledButton, 'Add review comment');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(added, isEmpty);
  });

  testWidgets('drafts render under their anchor with edit and delete', (
    tester,
  ) async {
    final updates = <(String, String)>[];
    final deletes = <String>[];
    await _pump(
      tester,
      drafts: [
        DraftComment(
          id: 'd1',
          anchor: headAnchor(13),
          body: 'first **draft**',
          createdAt: DateTime.utc(2026),
        ),
        DraftComment(
          id: 'elsewhere',
          anchor: const CommentAnchor(
            path: 'other.rs',
            side: DiffSide.head,
            line: 13,
          ),
          body: 'ignored',
          createdAt: DateTime.utc(2026),
        ),
        DraftComment(
          id: 'nowhere',
          anchor: headAnchor(99),
          body: 'ignored too',
          createdAt: DateTime.utc(2026),
        ),
      ],
      onUpdate: (id, body) => updates.add((id, body)),
      onDelete: deletes.add,
    );
    expect(find.text('Pending'), findsOneWidget);
    expect(_code('ignored'), findsNothing);
    final card = tester.getTopLeft(find.text('Pending')).dy;
    expect(card, greaterThan(tester.getTopLeft(_code('four();')).dy));
    expect(card, lessThan(tester.getTopLeft(_code('five();')).dy));

    await tester.tap(find.byTooltip('Edit comment'));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'first **draft**'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'edited');
    await tester.pump();
    await tester.tap(find.text('Update comment'));
    await tester.pump();
    expect(updates, [('d1', 'edited')]);

    await tester.tap(find.byTooltip('Delete comment'));
    expect(deletes, ['d1']);
  });

  testWidgets('threads group replies oldest first under the root anchor', (
    tester,
  ) async {
    await _pump(
      tester,
      comments: [
        comment(
          3,
          'second reply',
          replyTo: 1,
          anchor: headAnchor(14),
          minute: 30,
        ),
        comment(
          1,
          'root comment',
          anchor: headAnchor(14, start: 12),
          minute: 1,
          login: 'mara-k',
        ),
        comment(
          2,
          'first reply',
          replyTo: 1,
          anchor: headAnchor(14),
          minute: 10,
          login: 'alice',
        ),
        comment(4, 'outdated', minute: 2),
        comment(5, 'other line', anchor: headAnchor(77), minute: 3),
      ],
    );
    double y(String text) =>
        tester.getTopLeft(find.text(text, findRichText: true)).dy;
    expect(y('root comment'), lessThan(y('first reply')));
    expect(y('first reply'), lessThan(y('second reply')));
    expect(
      y('root comment'),
      greaterThan(tester.getTopLeft(_code('five();')).dy),
    );
    expect(find.textContaining('Lines 12–14'), findsOneWidget);
    expect(find.text('MK'), findsOneWidget);
    expect(find.text('2 h ago'), findsWidgets);
    expect(find.text('outdated', findRichText: true), findsNothing);
    expect(find.text('other line', findRichText: true), findsNothing);
  });

  testWidgets('reply shows progress, then clears on success', (tester) async {
    final completer = Completer<void>();
    final replies = <(int, String)>[];
    await _pump(
      tester,
      comments: [comment(1, 'root', anchor: headAnchor(12))],
      onReply: (id, body) {
        replies.add((id, body));
        return completer.future;
      },
    );
    await tester.tap(find.text('Reply…'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'thanks');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Reply'));
    await tester.pump();
    expect(replies, [(1, 'thanks')]);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    completer.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Reply…'), findsOneWidget);
  });

  testWidgets('a failed reply shows the error and keeps the text', (
    tester,
  ) async {
    await _pump(
      tester,
      comments: [comment(1, 'root', anchor: headAnchor(12))],
      onReply: (_, _) => Future.error(StateError('offline')),
    );
    await tester.tap(find.text('Reply…'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'keep me');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Reply'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Could not post the reply'), findsOneWidget);
    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'keep me'), findsOneWidget);
  });
}
