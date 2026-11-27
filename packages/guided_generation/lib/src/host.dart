import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The signed-in student, as Guided Generation shows them.
@immutable
class GuidedAccount {
  const GuidedAccount({required this.name, this.credits, this.plan});

  final String name;
  final int? credits;
  final String? plan;

  /// The web's rule: a Pro or Premium plan that isn't a guest one.
  bool get isPro {
    final p = plan ?? '';
    return RegExp('pro|premium', caseSensitive: false).hasMatch(p) &&
        !RegExp('guest', caseSensitive: false).hasMatch(p);
  }

  String get firstName => name.trim().split(RegExp(r'\s+')).first;
}

/// What the app gives Guided Generation: where its API is, the sign-in, the
/// app's menu, and the account.
class GuidedHost {
  const GuidedHost({
    required this.apiBase,
    required this.idToken,
    required this.account,
    this.menu,
  });

  /// octopilot-rs, e.g. `https://octopilotai.app/api` (routes are `/v1/…`).
  final String apiBase;
  final Future<String?> Function() idToken;
  final ValueListenable<GuidedAccount?> account;

  /// The app's sidebar, opened by the menu button.
  final WidgetBuilder? menu;
}

/// The app overrides this.
final guidedHostProvider = Provider<GuidedHost>(
  (ref) => throw UnimplementedError('Override guidedHostProvider in the app.'),
  dependencies: const [],
);
