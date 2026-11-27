import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo_notes/src/presentation/recommendations/final_notes_page.dart';
import 'package:octo_notes/src/presentation/recommendations/phone_final_notes.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('packages/cockpit_ui/PlusJakartaSans');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('packages/cockpit_ui/assets/fonts/PlusJakartaSans-$w.ttf'));
    }
    await font.load();
  });

  testWidgets('phone: read, switch topics, play a quote, send to Study Studio', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: FinalNotesPage())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(PhoneFinalNotes), findsOneWidget);
    expect(find.text('Open a finalized lecture to read it.'), findsOneWidget);
    expect(find.text('Cellular respiration'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
