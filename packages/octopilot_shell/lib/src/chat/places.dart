import '../shell_models.dart';

/// Where a request to "open …" goes, worked out on the phone (no AI call):
/// a module by its name, Settings, or a search through the user's notes.
sealed class ShellPlace {
  const ShellPlace();
}

/// "Open OctoNotes", "take me to Study Studio".
class OpenModule extends ShellPlace {
  const OpenModule(this.module);
  final ShellModuleEntry module;
}

/// "Open settings".
class OpenPath extends ShellPlace {
  const OpenPath(this.path, this.label);
  final String path;
  final String label;
}

/// "Open my Krebs cycle notes": what to look for in the notes.
class FindNote extends ShellPlace {
  const FindNote(this.query);
  final String query;
}

const _verbs = [
  'take me to',
  'bring up',
  'go to',
  'show me',
  'open up',
  'open',
  'show',
  'launch',
  'start',
  'find',
];

const _fillers = {'the', 'my', 'up', 'please', 'app', 'a', 'an'};
const _noteWords = {'note', 'notes', 'notebook', 'notebooks', 'lecture', 'lectures', 'class'};
const _noteFillers = {'about', 'on', 'from', 'for', 'of', 'in', 'with', 'last', 'my', 'the'};

/// Other names people use for a module (by id).
const _aliases = {
  'octo_notes': ['octo notes', 'octonotes', 'octo note'],
  'study_studio': ['study studio', 'studio'],
  'ghostwriter': ['ghost writer', 'ghostwriter'],
  'the_deck': ['the deck', 'deck', 'saved files', 'my files', 'files'],
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r"[^a-z0-9\s']"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _key(String s) => _norm(s).replaceAll(' ', '');

/// The place [said] asks for, or null when it isn't a request to open
/// something (it then goes to the chat as usual). Only modules that are out
/// count.
ShellPlace? placeFor(String said, List<ShellModuleEntry> modules) {
  final text = _norm(said);
  String? rest;
  for (final v in _verbs) {
    if (text == v || text.startsWith('$v ')) {
      rest = text.substring(v.length).trim();
      break;
    }
  }
  if (rest == null || rest.isEmpty) return null;
  final words = rest.split(' ').where((w) => !_fillers.contains(w)).toList();
  if (words.isEmpty) return null;
  final target = words.join('');

  if (target == 'settings' || target == 'mysettings') return const OpenPath('/settings', 'Settings');

  for (final m in modules) {
    if (!m.available) continue;
    final names = [m.title, ...?_aliases[m.id]].map(_key);
    if (names.contains(target)) return OpenModule(m);
  }

  // "… notes" / "… lecture": a search through the notes for the rest.
  if (words.any(_noteWords.contains)) {
    final query = words.where((w) => !_noteWords.contains(w) && !_noteFillers.contains(w)).join(' ').trim();
    if (query.isNotEmpty) return FindNote(query);
  }
  return null;
}
