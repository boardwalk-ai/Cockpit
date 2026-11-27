import 'package:flutter/material.dart';

import 'phone_final_notes.dart';

/// Final notes. The document is the one the server stored for [finalNotesId].
class FinalNotesPage extends StatelessWidget {
  const FinalNotesPage({super.key, this.finalNotesId});

  final String? finalNotesId;

  @override
  Widget build(BuildContext context) => PhoneFinalNotes(finalNotesId: finalNotesId);
}
