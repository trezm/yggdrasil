import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/app/app_services.dart';
import 'package:yggdrasil/src/session/review_spec.dart';

import 'app_harness.dart';
import 'fonts.dart';
import 'harness.dart';

final _boundary = GlobalKey();

/// Declares a screenshot test: real fonts and shadows, skipped when the
/// fonts are not installed.
void screenshotTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    if (!await loadRealFonts()) {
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

/// Pumps the app in a desktop-sized window inside a capturable boundary.
Future<void> pumpAppForScreenshot(
  WidgetTester tester,
  AppServices services, {
  ReviewSpec? review,
  bool dark = false,
  Size size = const Size(1440, 900),
}) async {
  useDesktopWindow(tester, size: size);
  services.themeMode.value = dark ? ThemeMode.dark : ThemeMode.light;
  await pumpApp(
    tester,
    services,
    review: review,
    wrap: (app) => RepaintBoundary(key: _boundary, child: app),
  );
}

/// Writes the current frame to `build/screenshots/<name>.png`.
Future<void> saveScreenshot(WidgetTester tester, String name) async {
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
