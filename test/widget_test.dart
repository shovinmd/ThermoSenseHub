import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thermo/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ThermoSenseHub shows intro then dashboard', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    await tester.pumpWidget(const ThermoSenseHubApp());
    await tester.pump();

    expect(find.byType(ThermoIntroScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 9000));

    expect(find.text('Connect to Device'), findsOneWidget);
    expect(find.byType(HeroHeader), findsOneWidget);
  });
}
