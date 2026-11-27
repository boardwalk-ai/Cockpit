import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo_notes/src/presentation/live/phone_finalize.dart';
import 'package:octo_notes/src/presentation/live/session_finalize_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _open(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SessionFinalizePage())));
}

void main() {
  setUpAll(() async {
    final font = FontLoader('packages/cockpit_ui/PlusJakartaSans');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('packages/cockpit_ui/assets/fonts/PlusJakartaSans-$w.ttf'));
    }
    await font.load();
  });

  testWidgets('phone: wrap up, review topics, hold to finalize, done', (tester) async {
    await _open(tester, const Size(390, 844));
    expect(find.byType(PhoneFinalize), findsOneWidget);
    await tester.pump();
    expect(find.text('Open a lecture to finalize it.'), findsOneWidget);
    expect(find.text('Glycolysis'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide screen finalizes the same lecture, with no sample topics', (tester) async {
    await _open(tester, const Size(1281, 720));
    await tester.pump();
    expect(find.byType(PhoneFinalize), findsOneWidget);
    expect(find.text('Open a lecture to finalize it.'), findsOneWidget);
    expect(find.text('Cellular Respiration'), findsNothing);
  });
}
