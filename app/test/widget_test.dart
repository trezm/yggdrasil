import 'package:flutter_test/flutter_test.dart';

import 'support/app_harness.dart';
import 'support/harness.dart';

void main() {
  testWidgets('the app starts on the home screen', (tester) async {
    useDesktopWindow(tester);
    await pumpApp(tester, fakeAppServices());
    await tester.pumpAndSettle();
    expect(find.text('Yggdrasil'), findsOneWidget);
    expect(find.text('Open pull request'), findsOneWidget);
    expect(find.text('Open local repository'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });
}
