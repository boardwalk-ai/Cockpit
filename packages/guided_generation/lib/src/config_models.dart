import 'package:flutter/foundation.dart';

/// Step 3 (Configuration), in OctopilotWeb's own shapes: a source is the
/// web's `SourceData`, key for key, so the same JSON can sit in the shared
/// database for both.

const wordCounts = [500, 750, 1000, 1500, 2000];
const wordCountMax = 2000;

/// The web's `CreditService.creditsFromWords`: a credit per ten words.
int creditsFromWords(int words) => words <= 0 ? 0 : (words / 10).round().clamp(1, 1 << 31);

const citationStyles = [
  ('None', 'No citation format'),
  ('APA', 'American Psychological Association'),
  ('MLA', 'Modern Language Association'),
  ('Chicago', 'Chicago Manual of Style'),
  ('Harvard', 'Harvard Referencing System'),
  ('IEEE', 'Institute of Electrical Engineers'),
];

const toneOptions = ['Formal Academic', 'Analytical', 'Critical', 'Persuasive', 'Technical', 'Objective', 'Professional'];

/// The web's three source tabs, by their web names.
const sourceTabs = ['Octopilot Search', 'Use My Source', 'Fieldwork Mode'];

/// One source, the web's `SourceData`.
@immutable
class GuidedSource {
  const GuidedSource(this.json);

  factory GuidedSource.empty() => const GuidedSource({'url': '', 'status': 'empty'});

  final Map<String, dynamic> json;

  String get url => json['url'] as String? ?? '';
  String get status => json['status'] as String? ?? 'empty';
  String? get title => _s('title');
  String? get author => _s('author');
  String? get publishedYear => _s('publishedYear');
  String? get publisher => _s('publisher');
  String get fullContent => json['fullContent'] as String? ?? '';

  /// pdf, image, fieldwork; null for a link (search or typed).
  String? get kind => json['manualSourceType'] as String?;
  int? get outlineMatchIndex => (json['outlineMatchIndex'] as num?)?.toInt();
  String? get outlineMatchTitle => _s('outlineMatchTitle');
  Map<String, dynamic>? get pdfMeta => json['pdfMeta'] as Map<String, dynamic>?;
  Map<String, dynamic>? get imageMeta => json['imageMeta'] as Map<String, dynamic>?;
  Map<String, dynamic>? get fieldworkMeta => json['fieldworkMeta'] as Map<String, dynamic>?;

  bool get isLink => kind == null || kind == 'url';
  bool get isFilled => url.trim().isNotEmpty;

  String? _s(String k) {
    final v = json[k];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  GuidedSource copyWith(Map<String, dynamic> changes) => GuidedSource({...json, ...changes});

  /// The web's tab counts.
  static int countFor(String tab, List<GuidedSource> all) => switch (tab) {
        'Octopilot Search' => all.where((s) => s.isLink && s.isFilled).length,
        'Use My Source' => all.where((s) => s.kind == 'pdf' || s.kind == 'image').length,
        _ => all.where((s) => s.kind == 'fieldwork').length,
      };
}

/// The settings of step 3, as the web's organizer keeps them.
@immutable
class GuidedConfig {
  const GuidedConfig({
    this.wordCount = 1000,
    this.custom = false,
    this.citationStyle = 'APA',
    this.tone = 'Formal Academic',
    this.sourcesTab = 'Octopilot Search',
    this.aiSearchKeywords = '',
    this.sources = const [],
    this.specifyKeywords = false,
    this.keywords = '',
    this.chargedSourceCounts = const {},
    this.selectedSourceCount = 0,
  });

  factory GuidedConfig.fromJson(Map<String, dynamic> j) => GuidedConfig(
        wordCount: (j['wordCount'] as num?)?.toInt() ?? 1000,
        custom: j['custom'] as bool? ?? false,
        citationStyle: j['citationStyle'] as String? ?? 'APA',
        tone: j['tone'] as String? ?? 'Formal Academic',
        sourcesTab: sourceTabs.contains(j['sourcesTab']) ? j['sourcesTab'] as String : 'Octopilot Search',
        aiSearchKeywords: j['aiSearchKeywords'] as String? ?? '',
        sources: [for (final s in (j['manualSources'] as List? ?? const [])) GuidedSource(Map<String, dynamic>.from(s as Map))],
        specifyKeywords: j['specifyKeywords'] as bool? ?? false,
        keywords: j['keywords'] as String? ?? '',
        chargedSourceCounts: {
          for (final e in ((j['chargedSourceCounts'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toInt(),
        },
        selectedSourceCount: (j['selectedSourceCount'] as num?)?.toInt() ?? 0,
      );

  final int wordCount;

  /// The student typed the word count.
  final bool custom;
  final String citationStyle;
  final String tone;
  final String sourcesTab;
  final String aiSearchKeywords;
  final List<GuidedSource> sources;
  final bool specifyKeywords;
  final String keywords;

  /// Per tab, how many sources were already paid for (the web's rule: only
  /// new ones cost).
  final Map<String, int> chargedSourceCounts;
  final int selectedSourceCount;

  GuidedConfig copyWith({
    int? wordCount,
    bool? custom,
    String? citationStyle,
    String? tone,
    String? sourcesTab,
    String? aiSearchKeywords,
    List<GuidedSource>? sources,
    bool? specifyKeywords,
    String? keywords,
    Map<String, int>? chargedSourceCounts,
    int? selectedSourceCount,
  }) =>
      GuidedConfig(
        wordCount: wordCount ?? this.wordCount,
        custom: custom ?? this.custom,
        citationStyle: citationStyle ?? this.citationStyle,
        tone: tone ?? this.tone,
        sourcesTab: sourcesTab ?? this.sourcesTab,
        aiSearchKeywords: aiSearchKeywords ?? this.aiSearchKeywords,
        sources: sources ?? this.sources,
        specifyKeywords: specifyKeywords ?? this.specifyKeywords,
        keywords: keywords ?? this.keywords,
        chargedSourceCounts: chargedSourceCounts ?? this.chargedSourceCounts,
        selectedSourceCount: selectedSourceCount ?? this.selectedSourceCount,
      );

  Map<String, dynamic> toJson() => {
        'wordCount': wordCount,
        'custom': custom,
        'citationStyle': citationStyle,
        'tone': tone,
        'sourcesTab': sourcesTab,
        'aiSearchKeywords': aiSearchKeywords,
        'manualSources': [for (final s in sources) s.json],
        'specifyKeywords': specifyKeywords,
        'keywords': specifyKeywords ? keywords : '',
        'chargedSourceCounts': chargedSourceCounts,
        'selectedSourceCount': selectedSourceCount,
      };
}

// ── The web's citation templates (CitationTemplateService) ────────────────

String _year(GuidedSource s) => RegExp(r'\d{4}').firstMatch(s.publishedYear ?? '')?.group(0) ?? 'n.d.';

String _surname(String? author) {
  final src = (author ?? '').trim();
  if (src.isEmpty) return 'Unknown';
  final first = src.split(RegExp(r';| and |&|,', caseSensitive: false)).map((p) => p.trim()).firstWhere((p) => p.isNotEmpty, orElse: () => 'Unknown');
  if (first.contains(',')) return first.split(',').first.trim().isEmpty ? 'Unknown' : first.split(',').first.trim();
  final tokens = first.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  return tokens.isEmpty ? 'Unknown' : tokens.last;
}

/// A reference line in [style], the web's fallback when Spoonie can't.
String formatReference(String style, GuidedSource s, int index) {
  final mode = style.trim().toLowerCase();
  final author = s.author ?? 'Unknown';
  final surname = _surname(s.author);
  final year = _year(s);
  final title = s.title ?? 'Untitled Source';
  final publisher = s.publisher ?? 'Unknown Publisher';
  final url = s.url.trim();
  return switch (mode) {
    'none' => '$author. $title.${url.isNotEmpty ? ' $url' : ''}'.trim(),
    'ieee' => '[$index] $author, "$title," $publisher, $year.${url.isNotEmpty ? ' [Online]. Available: $url' : ''}'.trim(),
    'mla' || 'chicago' => '$author. "$title." $publisher, $year.${url.isNotEmpty ? ' $url.' : ''}'.trim(),
    'harvard' || 'havard' => '$surname, $year. $title. $publisher.${url.isNotEmpty ? ' Available at: $url' : ''}'.trim(),
    _ => '$surname. ($year). $title. $publisher.${url.isNotEmpty ? ' $url' : ''}'.trim(),
  };
}

// ── Fieldwork (the web's FIELDWORK_TYPE_OPTIONS) ──────────────────────────

@immutable
class FieldworkType {
  const FieldworkType(this.id, this.label, this.desc, this.fields);
  final String id;
  final String label;
  final String desc;

  /// (key, label, placeholder)
  final List<(String, String, String)> fields;
}

const fieldworkTypes = [
  FieldworkType('survey', 'Survey', 'Google Forms, questionnaires, structured polls', [
    ('toolUsed', 'Survey Tool', 'Google Forms, paper form, Typeform...'),
    ('sampleSize', 'Sample Size', 'e.g. 42 respondents'),
    ('audience', 'Target Audience', 'Who completed the survey?'),
  ]),
  FieldworkType('interview', 'Interview', 'In-person, phone, or email conversations', [
    ('interviewee', 'Interviewee', 'Name or role of interviewee'),
    ('interviewMode', 'Interview Mode', 'In person, Zoom, phone...'),
    ('interviewContext', 'Interview Context', 'Why this person was interviewed'),
  ]),
  FieldworkType('observation', 'Observation', 'Watching actions in real contexts', [
    ('observedSubject', 'Observed Subject', 'Who or what did you observe?'),
    ('observationSetting', 'Observation Setting', 'Classroom, street market, lab...'),
    ('observationDuration', 'Observation Duration', 'e.g. 2 hours'),
  ]),
  FieldworkType('lab_experiment', 'Lab Experiment', 'Scientific testing with variables', [
    ('variables', 'Variables', 'Independent and dependent variables'),
    ('materials', 'Materials / Equipment', 'Tools, software, or materials used'),
    ('toolUsed', 'Protocol / Tool', 'Experiment protocol or measuring tool'),
  ]),
  FieldworkType('case_study', 'Case Study', 'Deep dive into one subject', [
    ('caseSubject', 'Case Subject', 'Person, company, event, or issue'),
    ('caseOrganization', 'Organization / Context', 'Institution or context'),
    ('audience', 'Study Scope', 'Scope or boundary of the case'),
  ]),
  FieldworkType('content_analysis', 'Content Analysis', 'Study of media, ads, or documents', [
    ('contentType', 'Content Type', 'Ads, tweets, newspaper articles...'),
    ('contentCorpus', 'Corpus / Dataset', 'What set of materials was analyzed?'),
    ('toolUsed', 'Coding Method', 'Coding framework or method'),
  ]),
  FieldworkType('action_research', 'Action Research', 'Plan → Act → Observe → Reflect cycles', [
    ('actionCycle', 'Action Cycle', 'Cycle or phase completed'),
    ('intervention', 'Intervention', 'What action was introduced?'),
    ('siteName', 'Site / Setting', 'School, team, workshop...'),
  ]),
  FieldworkType('fieldwork_project', 'Fieldwork Project', 'Community engagement + data collection', [
    ('siteName', 'Site Name', 'Field site, village, district...'),
    ('communityPartner', 'Community Partner', 'Partner organization or group'),
    ('toolUsed', 'Collection Method', 'Notes, recordings, mapping...'),
  ]),
  FieldworkType('creative_based_research', 'Creative-Based Research', 'Films, scripts, or design with reflection', [
    ('creativeMedium', 'Creative Medium', 'Film, storyboard, prototype...'),
    ('artifactTitle', 'Artifact / Output', 'Title of the creative output'),
    ('audience', 'Reflection Focus', 'What insight did the creative work explore?'),
  ]),
];

FieldworkType fieldworkTypeOf(String? id) => fieldworkTypes.firstWhere((t) => t.id == id, orElse: () => fieldworkTypes.first);

/// The web's fallback when Spoonie can't write a fieldwork citation.
String fallbackFieldworkCitation({
  required FieldworkType type,
  required String title,
  required String date,
  required String researcher,
  required String location,
}) {
  final year = DateTime.tryParse(date)?.year.toString() ?? 'n.d.';
  final author = researcher.trim().isEmpty ? 'Unknown Researcher' : researcher.trim();
  final t = title.trim().isEmpty ? '${type.label} Notes' : title.trim();
  return '$author. ($year). $t [${type.label}]. ${location.trim().isEmpty ? 'Unpublished fieldwork notes' : location.trim()}.';
}
