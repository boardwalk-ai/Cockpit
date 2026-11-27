import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';

void main() {
  testWidgets('the app overrides the host in an inner scope', (tester) async {
    Object? got;
    final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(null));
    await tester.pumpWidget(ProviderScope(
      child: ProviderScope(
        overrides: [guidedHostProvider.overrideWithValue(host)],
        child: Consumer(builder: (_, ref, _) {
          try {
            got = ref.read(libraryApiProvider).base;
          } on Object catch (e) {
            got = e;
          }
          return const SizedBox();
        }),
      ),
    ));
    expect(got, 'https://api.test/api');
  });
}
