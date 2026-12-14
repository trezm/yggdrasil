import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/widgets/review/submit_review_dialog.dart';

import 'support/harness.dart';

Future<Future<(ReviewEvent, String)?>> _show(
  WidgetTester tester, {
  required int pending,
  bool canApprove = true,
}) async {
  await tester.pumpWidget(harness(const SizedBox()));
  final future = showSubmitReviewDialog(
    tester.element(find.byType(SizedBox)),
    pendingCount: pending,
    canApprove: canApprove,
  );
  await tester.pumpAndSettle();
  return future;
}

Finder get _submit => find.widgetWithText(FilledButton, 'Submit review');

bool _enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_submit).onPressed != null;

void main() {
  test('validation matrix follows GitHub', () {
    for (final (event, body, pending, ok) in [
      (ReviewEvent.comment, '', 0, false),
      (ReviewEvent.comment, '  ', 0, false),
      (ReviewEvent.comment, '', 2, true),
      (ReviewEvent.comment, 'lgtm', 0, true),
      (ReviewEvent.approve, '', 0, true),
      (ReviewEvent.approve, 'nice', 3, true),
      (ReviewEvent.requestChanges, '', 0, false),
      (ReviewEvent.requestChanges, '', 5, false),
      (ReviewEvent.requestChanges, 'fix it', 0, true),
    ]) {
      expect(
        submitReviewProblem(event, body, pending) == null,
        ok,
        reason: '$event "$body" $pending',
      );
    }
  });

  testWidgets('shows the pending summary and validates as the form changes', (
    tester,
  ) async {
    final result = await _show(tester, pending: 0);
    expect(find.text('No pending comments'), findsOneWidget);
    expect(_enabled(tester), isFalse);

    await tester.tap(find.text('Approve'));
    await tester.pump();
    expect(_enabled(tester), isTrue);

    await tester.tap(find.text('Request changes'));
    await tester.pump();
    expect(_enabled(tester), isFalse);
    expect(
      find.text('Requesting changes needs a summary comment.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '  Please split this.  ');
    await tester.pump();
    expect(_enabled(tester), isTrue);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(await result, (ReviewEvent.requestChanges, 'Please split this.'));
  });

  testWidgets('comment with pending comments needs no body', (tester) async {
    final result = await _show(tester, pending: 3);
    expect(find.text('3 pending comments will be submitted'), findsOneWidget);
    expect(_enabled(tester), isTrue);
    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(await result, (ReviewEvent.comment, ''));
  });

  testWidgets('approve can be disabled', (tester) async {
    await _show(tester, pending: 1, canApprove: false);
    final tile = tester.widget<RadioListTile<ReviewEvent>>(
      find.widgetWithText(RadioListTile<ReviewEvent>, 'Approve'),
    );
    expect(tile.enabled, isFalse);
    expect(find.text('You cannot approve this pull request.'), findsOneWidget);
  });

  testWidgets('Entire keeps feedback available when a decision is blocked', (
    tester,
  ) async {
    for (final draft in [true, false]) {
      final reason = draft
          ? 'the Change is still a draft'
          : 'you already approved this revision';
      await tester.pumpWidget(
        harness(
          SubmitReviewDialog(
            pendingCount: 1,
            entire: true,
            canApprove: false,
            restriction: reason,
            requestChangesRestriction: draft ? reason : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      bool? enabled(String label) => tester
          .widget<RadioListTile<ReviewEvent>>(
            find.widgetWithText(RadioListTile<ReviewEvent>, label),
          )
          .enabled;
      expect(enabled('Approve'), isFalse);
      expect(enabled('Request changes'), !draft);
      expect(enabled('Comment'), isTrue);
      expect(_enabled(tester), isTrue);
      expect(find.textContaining(reason), findsWidgets);
    }
  });

  testWidgets('cancel returns null', (tester) async {
    final result = await _show(tester, pending: 1);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });
}
