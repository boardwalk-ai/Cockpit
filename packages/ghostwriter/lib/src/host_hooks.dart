import 'package:flutter/material.dart';

import 'data/gw_api.dart';
import 'gw_auth.dart';
import 'mobile/mobile_ai_settings.dart';

/// What the host app borrows from GhostWriter until the shell has its own
/// API: the account behind the sign-in, and the AI settings sheet.
abstract final class GhostWriterHost {
  /// `{ id, name, email, photoUrl, plan, octoCredits }` from `/v1/me`.
  static Future<Map<String, dynamic>> me({GwAuth? auth}) =>
      GwApi(idToken: auth?.idToken).me();

  /// The main chat's answer to [question], given the turns before it
  /// (`{role: user|assistant, text}`, oldest first).
  static Future<String> askApp(
    String question, {
    required List<Map<String, String>> history,
    GwAuth? auth,
    String? model,
    String? effort,
    bool web = false,
    Map<String, String>? image,
  }) => GwApi(idToken: auth?.idToken).askOcto(
    question,
    scope: 'app',
    history: history,
    model: model,
    effort: effort,
    web: web,
    image: image,
  );

  /// The model and personality sheet (every app, or GhostWriter only).
  static Future<void> showAiSettings(BuildContext context, {GwAuth? auth}) =>
      showGwAiSettings(context, api: GwApi(idToken: auth?.idToken));

  // ── The Essay Library (the host's shelf of every tool's essays) ──────────

  /// The projects, newest first: `[{ id, title, status, wordCount, updatedAt, instruction }]`.
  static Future<List<Map<String, dynamic>>> projects({GwAuth? auth}) async {
    final j = await GwApi(idToken: auth?.idToken).projects();
    return [for (final p in (j['projects'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
  }

  /// A project's document: `{ rev, style, title, fields, body, delta, bibliography, sources }`.
  static Future<Map<String, dynamic>> document(String projectId, {GwAuth? auth}) =>
      GwApi(idToken: auth?.idToken).document(projectId);

  /// Makes project [id] (or brings it up to date) for an essay from another
  /// tool: [instruction] is the agent's brief, [document] its text and title
  /// page (`style, title, fields, body, delta, bibliography`).
  static Future<void> seed(
    String id, {
    required String title,
    required String instruction,
    required Map<String, dynamic> document,
    GwAuth? auth,
  }) async {
    final api = GwApi(idToken: auth?.idToken);
    await api.putProject(id, title: title, instruction: instruction);
    var rev = 0;
    try {
      final current = await api.document(id);
      rev = (current['rev'] as num?)?.toInt() ?? 0;
    } on GwApiException {
      // A new project's document starts at rev 0.
    }
    await api.saveDocument(id, {...document, 'baseRev': rev});
  }
}
