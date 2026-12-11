import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/theme/ygg_theme.dart';

/// Wraps [child] in a themed app with a scaffold.
Widget harness(Widget child, {bool dark = false}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: dark ? YggTheme.dark() : YggTheme.light(),
  home: Scaffold(body: child),
);

/// Sets a desktop-sized logical window with device pixel ratio 1.
void useDesktopWindow(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}
