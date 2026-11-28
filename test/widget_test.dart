import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/main.dart';

void main() {
  testWidgets('Fulook app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const FulookApp());
    expect(find.byType(FulookApp), findsOneWidget);
  });
}
