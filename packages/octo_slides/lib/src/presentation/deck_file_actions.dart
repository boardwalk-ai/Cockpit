import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data/models.dart';
import '../theme/haptics.dart';

const _pptx = 'application/vnd.openxmlformats-officedocument.presentationml.presentation';

/// Saves the deck where the user picks (Android's save dialog, Downloads by
/// default) or hands it to the share sheet (Drive, Telegram, Slides…).
Future<void> deckFileAction(BuildContext context, DeckFile file, {required bool share}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (share) {
    await SharePlus.instance.share(ShareParams(files: [XFile.fromData(file.bytes, mimeType: _pptx, name: file.name)], fileNameOverrides: [file.name]));
    return;
  }
  final path = await FilePicker.platform.saveFile(dialogTitle: 'Save the deck', fileName: file.name, bytes: file.bytes, type: FileType.custom, allowedExtensions: const ['pptx']);
  if (path != null) {
    OsHaptics.success();
    messenger.showSnackBar(SnackBar(content: Text('Saved ${file.name}')));
  }
}
