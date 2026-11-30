import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/main.dart';

void main() {
  testWidgets('ArthOrbApp renders brand identity cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const ArthOrbApp());
    expect(find.text('ArthOrb'), findsWidgets);
    expect(find.text('Radar'), findsOneWidget);
    expect(find.text('Positions'), findsOneWidget);
    expect(find.text('Journal'), findsOneWidget);
    expect(find.text('Engine'), findsOneWidget);
  });
}
