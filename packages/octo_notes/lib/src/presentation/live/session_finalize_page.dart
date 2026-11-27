import 'package:flutter/material.dart';

import '../../theme/octo_notes_theme.dart';
import 'phone_finalize.dart';

/// Finalize a real lecture. [sessionId] is the session the server has.
class SessionFinalizePage extends StatelessWidget {
  const SessionFinalizePage({super.key, this.sessionId});

  final String? sessionId;

  @override
  Widget build(BuildContext context) {
    return OctoNotesTheme.wrap(
      context: context,
      child: PhoneFinalize(sessionId: sessionId),
    );
  }
}
