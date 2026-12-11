// Renders the review layout to PNG files under build/screenshots/ for visual
// inspection. Skipped when the font files are not installed.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/theme/ygg_theme.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/review_screen.dart';

const _handle = 'src/server.rs#Server::handle_request';
const _route = 'src/server.rs#Server::route';
const _parse = 'src/parse.rs#parse_request';
final _now = DateTime.utc(2026, 12, 11, 10);
final _boundary = GlobalKey();

Future<void> _pump(
  WidgetTester tester, {
  required String selected,
  bool dark = false,
  String filter = '',
}) async {
  useDesktopWindow(tester);
  final sample = buildSampleReview();
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? YggTheme.dark() : YggTheme.light(),
        home: SampleReviewScreen(
          sample: sample,
          selected: selected,
          filter: filter,
          now: _now,
          viewed: const {
            'src/main.rs#main',
            'src/config.rs#load',
            'src/config.rs#parse_value',
            'src/config.rs#parse_array',
            'src/server.rs#Server::run',
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File('build/screenshots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Finder _plus(String line) => find.byTooltip(
  'Add a comment on line $line (drag or Shift+click to select lines)',
);

int _headLine(String blockId, String text) => buildSampleReview()
    .diff(blockId)
    .rows
    .firstWhere((r) => r.headLine != null && r.text.contains(text))
    .headLine!;

void main() {
  late bool fonts;
  setUpAll(() async => fonts = await loadRealFonts());

  void shot(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      if (!fonts) {
        markTestSkipped('fonts not installed');
        return;
      }
      debugDisableShadows = false;
      try {
        await body(tester);
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    shot('overview ($theme)', (tester) async {
      await _pump(tester, selected: _handle, dark: dark);
      await _shoot(tester, 'overview_$theme');
    });

    shot('composer with a multi-line range ($theme)', (tester) async {
      await _pump(tester, selected: _route, dark: dark);
      await tester.tap(_plus('${_headLine(_route, 'authorize(req)?;')}'));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(
        _plus('${_headLine(_route, '.ok_or(HttpError::NotFound)')}'),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.enterText(
        find.byType(TextField).last,
        'Could this be a `match` instead?',
      );
      await _shoot(tester, 'composer_$theme');
    });

    shot('thread with replies ($theme)', (tester) async {
      await _pump(tester, selected: _parse, dark: dark);
      await tester.tap(find.text('Reply…').first);
      await _shoot(tester, 'thread_$theme');
    });
  }

  shot('collapsed context expanded', (tester) async {
    await _pump(tester, selected: _handle);
    await tester.tap(find.textContaining('unchanged lines').first);
    await _shoot(tester, 'expanded_context_light');
  });

  shot('forest with a filter', (tester) async {
    await _pump(tester, selected: _parse, filter: 'header');
    await _shoot(tester, 'forest_filter_light');
  });

  shot('submit dialog', (tester) async {
    await _pump(tester, selected: _handle, dark: true);
    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request changes'));
    await _shoot(tester, 'submit_dialog_dark');
  });
}
