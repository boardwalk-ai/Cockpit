import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/models.dart';
import '../theme/haptics.dart';
import 'motion.dart';

/// What the designer can build from. Returns what the user picked (empty
/// when they backed out).
Future<List<Attachment>> showAttachSheet(BuildContext context) async {
  final choice = await showModalBottomSheet<_Source>(context: context, builder: (_) => const _AttachSheet());
  if (choice == null) return const [];
  try {
    switch (choice) {
      case _Source.file:
        final r = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf', 'doc', 'docx', 'ppt', 'pptx', 'txt', 'md'],
          withData: true,
        );
        final f = r?.files.singleOrNull;
        return f == null ? const [] : [Attachment(name: f.name, kind: AttachmentKind.document, bytes: f.bytes, path: f.path)];
      case _Source.notesPhoto:
        final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85);
        return x == null ? const [] : [Attachment(name: 'Notes photo.jpg', kind: AttachmentKind.notesPhoto, bytes: await x.readAsBytes(), path: x.path)];
      case _Source.pictures:
        final xs = await ImagePicker().pickMultiImage(imageQuality: 85, limit: 8);
        return [for (final x in xs) Attachment(name: x.name, kind: AttachmentKind.picture, bytes: await x.readAsBytes(), path: x.path)];
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open that. Check the app may use your files and camera.')));
    }
    return const [];
  }
}

enum _Source { file, notesPhoto, pictures }

class _AttachSheet extends StatelessWidget {
  const _AttachSheet();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    Widget row(int i, IconData icon, String title, String hint, _Source? source) => Enter(
          delay: Duration(milliseconds: 35 * i),
          rise: 10,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            enabled: source != null,
            onTap: source == null
                ? null
                : () {
                    OsHaptics.select();
                    Navigator.pop(context, source);
                  },
            leading: CircleAvatar(
              backgroundColor: source == null ? c.surfaceContainerHighest : c.primaryContainer,
              foregroundColor: source == null ? c.onSurfaceVariant : c.onPrimaryContainer,
              child: Icon(icon),
            ),
            title: Text(title),
            subtitle: Text(hint),
            trailing: source == null
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                    child: Text('Soon', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant)),
                  )
                : null,
          ),
        );
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text('Build from', style: t.titleMedium)),
        row(0, Icons.description_outlined, 'A file', 'PDF, Word, PowerPoint, text', _Source.file),
        row(1, Icons.document_scanner_outlined, 'Photo of notes', 'Whiteboard, notebook, handout', _Source.notesPhoto),
        row(2, Icons.image_outlined, 'Pictures to use', 'Your own photos in the slides', _Source.pictures),
        row(3, Icons.sticky_note_2_outlined, 'OctoNotes', 'A notebook you wrote in the app', null),
        row(4, Icons.folder_copy_outlined, 'The Deck', 'Your saved files', null),
        const SizedBox(height: 12),
      ]),
    );
  }
}
