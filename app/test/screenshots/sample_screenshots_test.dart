// Renders the sample review through the real app to PNG files under
// build/screenshots/ for visual inspection.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/session/review_session.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/sample_services.dart';
import 'package:yggdrasil/src/widgets/diff/comment_composer.dart';

import '../support/app_harness.dart';
import '../support/screenshots.dart';

const _handle = 'src/server.rs#Server::handle_request';
const _route = 'src/server.rs#Server::route';
const _parse = 'src/parse.rs#parse_request';
final _now = DateTime.utc(2026, 12, 11, 10);

Finder _plus(String line) => find.byTooltip(
  'Add a comment on line $line (drag or Shift+click to select lines)',
);

int _headLine(String blockId, String text) => buildSampleReview()
    .diff(blockId)
    .rows
    .firstWhere((r) => r.headLine != null && r.text.contains(text))
    .headLine!;

Future<ReviewSession> _open(
  WidgetTester tester, {
  required String selected,
  bool dark = false,
}) async {
  late ReviewSession session;
  final services = fakeAppServices(
    createSession: (spec, token) => session = ReviewSession(
      target: ReviewTarget(spec),
      services: sampleServices(clock: () => _now),
    ),
  );
  await pumpAppForScreenshot(
    tester,
    services,
    review: const SampleSpec(),
    dark: dark,
  );
  await tester.pumpAndSettle();
  for (final id in const [
    'src/main.rs#main',
    'src/config.rs#load',
    'src/config.rs#parse_value',
    'src/config.rs#parse_array',
    'src/server.rs#Server::run',
  ]) {
    session.setViewed(id, true);
  }
  session.select(selected);
  await tester.pump();
  await tester.pumpAndSettle();
  return session;
}

void main() {
  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    screenshotTest('sample overview ($theme)', (tester) async {
      await _open(tester, selected: _handle, dark: dark);
      await saveScreenshot(tester, 'sample_overview_$theme');
    });

    screenshotTest('side-by-side review ($theme)', (tester) async {
      await _open(tester, selected: _handle, dark: dark);
      await tester.tap(find.byTooltip('Side by side'));
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'sample_split_$theme');
      await tester.tap(find.byTooltip('Expand down').first);
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'sample_split_context_$theme');
    });

    screenshotTest('composer with a multi-line range ($theme)', (tester) async {
      await _open(tester, selected: _route, dark: dark);
      await tester.tap(_plus('${_headLine(_route, 'authorize(req)?;')}'));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(
        _plus('${_headLine(_route, '.ok_or(HttpError::NotFound)')}'),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.enterText(
        find.descendant(
          of: find.byType(CommentComposer),
          matching: find.byType(TextField),
        ),
        'Could this be a `match` instead?',
      );
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'sample_composer_$theme');
    });

    screenshotTest('thread with replies ($theme)', (tester) async {
      await _open(tester, selected: _parse, dark: dark);
      await tester.tap(find.text('Reply…').first);
      await tester.pumpAndSettle();
      await saveScreenshot(tester, 'sample_thread_$theme');
    });
  }

  screenshotTest('collapsed context expanded', (tester) async {
    await _open(tester, selected: _handle);
    await tester.tap(find.textContaining('unchanged lines').first);
    await tester.pumpAndSettle();
    await saveScreenshot(tester, 'sample_expanded_context_light');
  });

  screenshotTest('forest with a filter', (tester) async {
    await _open(tester, selected: _parse);
    await tester.enterText(
      find.widgetWithText(TextField, 'Filter by name or path'),
      'header',
    );
    await tester.pumpAndSettle();
    await saveScreenshot(tester, 'sample_forest_filter_light');
  });

  screenshotTest('submit dialog', (tester) async {
    await _open(tester, selected: _handle, dark: true);
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request changes'));
    await tester.pumpAndSettle();
    await saveScreenshot(tester, 'submit_dialog_dark');
  });
}
