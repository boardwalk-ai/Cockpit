import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api/octo_notes_api.dart';
import 'session_providers.dart';

/// Where "open my … notes" goes: a notebook whose name matches, else the
/// lecture whose notes match best. Null when nothing does (or signed out).
final octoNoteFinderProvider = Provider<Future<String?> Function(String query)>((ref) {
  return (query) async {
    final api = ref.read(octoNotesApiProvider);
    if (api == null) return null;
    return findNote(api, query);
  };
});

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

Future<String?> findNote(OctoNotesApi api, String query) async {
  final q = _norm(query);
  if (q.isEmpty) return null;
  // A notebook by its name or code ("biology", "bio 101").
  for (final c in (await api.courses()).cast<Map<String, dynamic>>()) {
    final name = _norm(c['name'] as String? ?? ''), code = _norm(c['code'] as String? ?? '');
    if (name.isNotEmpty && (name == q || name.contains(q) || (code.isNotEmpty && code == q))) {
      return '/notes/notebook?course=${c['id']}';
    }
  }
  // A lecture by what's in it.
  final res = await api.searchNotes(query, limit: 3);
  final best = (res['items'] as List? ?? const []).cast<Map<String, dynamic>>().firstOrNull;
  final session = best?['sessionId'] as String?;
  return session == null ? null : '/notes/notebook?session=$session';
}
