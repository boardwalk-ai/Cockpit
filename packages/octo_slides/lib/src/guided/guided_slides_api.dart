import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../octo_slides_api.dart';
import 'guided_slides_models.dart';

class GuidedSlidesException implements Exception {
  const GuidedSlidesException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The planner and the script writer (octopilot-rs, `/v1/guided/slides/*`).
class GuidedSlidesApi {
  GuidedSlidesApi({required this.base, this.idToken, http.Client? client}) : _http = client ?? http.Client();

  /// The Octopilot API, e.g. `https://…/api`.
  final String base;
  final IdToken? idToken;
  final http.Client _http;

  bool get available => base.trim().isNotEmpty;

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    if (!available) throw const GuidedSlidesException("Guided slides aren't available in this version of the app.");
    final token = await idToken?.call();
    if (token == null || token.isEmpty) throw const GuidedSlidesException('Sign in to plan slides.');
    final http.Response r;
    try {
      r = await _http
          .post(
            Uri.parse('${base.replaceAll(RegExp(r'/$'), '')}$path'),
            headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 110));
    } on TimeoutException {
      throw const GuidedSlidesException('That took too long. Try again.');
    } on Object {
      throw const GuidedSlidesException("Couldn't reach Octopilot. Check your connection and try again.");
    }
    Map<String, dynamic>? json;
    try {
      json = jsonDecode(r.body) as Map<String, dynamic>;
    } on Object {
      json = null;
    }
    if (r.statusCode >= 400 || json == null) {
      final said = json?['error'];
      throw GuidedSlidesException(said is String && said.isNotEmpty ? said : 'Something went wrong. Try again.');
    }
    return json;
  }

  /// A plan for the whole deck.
  Future<List<GuidedSlide>> planDeck({required String prompt, required int count}) async {
    final j = await _post('/v1/guided/slides/plan', {'prompt': prompt, 'mode': 'auto', 'count': count});
    return _slides(j);
  }

  /// One slide at [at] (a new one, or a rewrite), knowing the rest of [plan].
  Future<GuidedSlide> planSlide({required String prompt, required List<GuidedSlide> plan, required int at, String topic = ''}) async {
    final j = await _post('/v1/guided/slides/plan', {
      'prompt': prompt,
      'mode': 'single',
      'slides': [for (final s in plan) s.toPlan()],
      'at': at,
      'topic': topic,
    });
    final s = _slides(j);
    if (s.isEmpty) throw const GuidedSlidesException('No slide came back. Try again.');
    return s.first;
  }

  List<GuidedSlide> _slides(Map<String, dynamic> j) => [
        for (final s in (j['slides'] as List? ?? const []))
          GuidedSlide(
            title: (s as Map)['title'] as String? ?? '',
            content: s['content'] as String? ?? '',
            direction: s['direction'] as String? ?? 'Bullets',
          ),
      ];

  /// Scripts and transitions: every slide of [slides], or just [only].
  Future<List<({String script, String transition})>> scripts({
    required String prompt,
    required List<GuidedSlide> slides,
    required String tone,
    int? only,
    String length = '',
  }) async {
    final j = await _post('/v1/guided/slides/scripts', {
      'prompt': prompt,
      'slides': [for (final s in slides) s.toPlan()],
      'tone': tone,
      if (only != null) 'only': only,
      if (only != null) 'length': length,
      if (only != null) 'current': slides[only].script,
    });
    return [
      for (final s in (j['scripts'] as List? ?? const []))
        (script: (s as Map)['script'] as String? ?? '', transition: s['transition'] as String? ?? 'Fade'),
    ];
  }
}

/// The guided deck in progress, kept on the phone so it survives the app
/// closing (the deck itself lives on the server once it is being made).
class SlidesDraftStore {
  static const key = 'octoslides.guided.draft';

  Future<SlidesDraft?> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(key);
    if (raw == null) return null;
    try {
      return SlidesDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> save(SlidesDraft d) async => (await SharedPreferences.getInstance()).setString(key, jsonEncode(d.toJson()));

  Future<void> clear() async => (await SharedPreferences.getInstance()).remove(key);
}
