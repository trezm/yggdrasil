import 'package:flutter_test/flutter_test.dart';
import 'package:yggdrasil/main.dart';

void main() {
  testWidgets('app starts', (tester) async {
    await tester.pumpWidget(const YggdrasilApp());
    expect(find.text('Yggdrasil'), findsOneWidget);
  });
}
