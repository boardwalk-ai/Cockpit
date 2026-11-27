import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'config_models.dart';
import 'models.dart';

/// What the generate stream says, in order.
sealed class GenerationEvent {
  const GenerationEvent();
}

/// Zuly is reading source [index] of [total].
class ReadingSource extends GenerationEvent {
  const ReadingSource(this.index, this.total);
  final int index, total;
}

/// Zuly's summary of source [index]; null when it couldn't be read.
class SourceRead extends GenerationEvent {
  const SourceRead(this.index, this.content);
  final int index;
  final String? content;
}

/// More of the essay, as Lucas writes it.
class EssayText extends GenerationEvent {
  const EssayText(this.text);
  final String text;
}

/// The essay and its bibliography, finished.
class EssayDone extends GenerationEvent {
  const EssayDone(this.essay, this.bibliography, {this.charged = false, this.chargeKey});
  final String essay, bibliography;

  /// A server job took the word credits and saved the essay to the Library.
  final bool charged;

  /// The job's charge, for the app to take if the job couldn't.
  final String? chargeKey;
}

/// Step 5's result.
@immutable
class GuidedEssay {
  const GuidedEssay({
    required this.essay,
    required this.bibliography,
    required this.words,
    this.humanized = false,
    this.humanizeBeforeWordCount,
    this.humanizeAfterWordCount,
  });

  factory GuidedEssay.fromJson(Map<String, dynamic> j) => GuidedEssay(
        essay: j['generatedEssay'] as String? ?? '',
        bibliography: j['generatedBibliography'] as String? ?? '',
        words: (j['words'] as num?)?.toInt() ?? 0,
        humanized: j['isHumanized'] as bool? ?? false,
        humanizeBeforeWordCount: (j['humanizeBeforeWordCount'] as num?)?.toInt(),
        humanizeAfterWordCount: (j['humanizeAfterWordCount'] as num?)?.toInt(),
      );

  final String essay, bibliography;

  /// The length asked for (what was charged).
  final int words;

  /// Step 7: the text has been through the humanizer (the web's
  /// `isHumanized`), and its length before and after.
  final bool humanized;
  final int? humanizeBeforeWordCount, humanizeAfterWordCount;

  /// The student's edit of the text (the web's "Save Changes").
  GuidedEssay withText(String text) => GuidedEssay(
        essay: text,
        bibliography: bibliography,
        words: words,
        humanized: humanized,
        humanizeBeforeWordCount: humanizeBeforeWordCount,
        humanizeAfterWordCount: humanizeAfterWordCount,
      );

  /// The humanizer's rewrite of [before].
  GuidedEssay humanizedFrom(String before, String after) => GuidedEssay(
        essay: after,
        bibliography: bibliography,
        words: words,
        humanized: true,
        humanizeBeforeWordCount: countWords(before),
        humanizeAfterWordCount: countWords(after),
      );

  Map<String, dynamic> toJson() => {
        'generatedEssay': essay,
        'generatedBibliography': bibliography,
        'words': words,
        'isHumanized': humanized,
        'humanizeBeforeWordCount': ?humanizeBeforeWordCount,
        'humanizeAfterWordCount': ?humanizeAfterWordCount,
      };
}

/// StealthGPT's settings (the web's `stealthParams`, with its defaults).
@immutable
class StealthSettings {
  const StealthSettings({this.educationLevel = 'Standard', this.strength = 'Medium', this.detector = 'GPTZero', this.rephrase = false});

  static const educationLevels = ['Standard', 'High School', 'College', 'PHD'];
  static const strengths = ['Low', 'Medium', 'High'];
  static const detectors = ['Turnitin', 'GPTZero'];

  final String educationLevel, strength, detector;
  final bool rephrase;

  StealthSettings copyWith({String? educationLevel, String? strength, String? detector, bool? rephrase}) => StealthSettings(
        educationLevel: educationLevel ?? this.educationLevel,
        strength: strength ?? this.strength,
        detector: detector ?? this.detector,
        rephrase: rephrase ?? this.rephrase,
      );
}

/// The web's `CreditService.estimateCharge` (the server's pricing.py):
/// OctoCredits for an action, at least 100, in hundreds.
int octoCharge({int wordsGenerated = 0, int wordsHumanized = 0, int sources = 0}) {
  final dollars = (wordsGenerated < 0 ? 0 : wordsGenerated) / 30000 +
      (wordsHumanized < 0 ? 0 : wordsHumanized) / 3000 +
      (sources < 0 ? 0 : sources) / 50;
  final raw = dollars * 100;
  final rounded = (raw / 100).ceil() * 100;
  return rounded < 100 ? 100 : rounded;
}

/// Words in [text], the web's way.
int countWords(String text) => text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

/// The sources the essay is written from: the chosen tab's, read in full.
List<GuidedSource> sourcesForWriting(GuidedConfig c) {
  bool inTab(GuidedSource s) => switch (c.sourcesTab) {
        'Octopilot Search' => s.isLink,
        'Use My Source' => s.kind == 'pdf' || s.kind == 'image',
        _ => s.kind == 'fieldwork',
      };
  return [for (final s in c.sources) if (inTab(s) && s.status == 'scraped' && (s.fullContent.trim().isNotEmpty || s.kind == 'fieldwork')) s];
}

/// What Zuly reads for [s]: the web's `ZulyService.buildCompactionInput`.
({String kind, String title, String content}) compactionInput(GuidedSource s) {
  String v(Object? x) => x is String && x.trim().isNotEmpty ? x : '';
  String or(String a, String fallback) => a.isEmpty ? fallback : a;
  final title = s.title ?? '';
  if (s.kind == 'pdf') {
    final m = s.pdfMeta ?? const {};
    final start = (m['startPage'] as num?)?.toInt();
    final end = (m['endPage'] as num?)?.toInt();
    final pages = [for (final p in (m['pages'] as List? ?? const [])) '$p'];
    final range = m.isEmpty ? 'Unknown' : '${start ?? ''}-${end ?? ''}';
    final from = ((start ?? 1) - 1).clamp(0, pages.length);
    final to = (end ?? pages.length).clamp(from, pages.length);
    final text = pages.isEmpty ? s.fullContent : pages.sublist(from, to).join('\n\n');
    final docTitle = or(v(m['documentTitle']), or(title, 'PDF Source'));
    return (
      kind: 'pdf',
      title: docTitle,
      content: [
        'Source Type: PDF excerpt',
        'Document Title: ${or(v(m['documentTitle']), or(title, 'Unknown'))}',
        'Author(s): ${s.author ?? 'Unknown'}',
        'Publication Year: ${or(v(m['publicationYear']), s.publishedYear ?? 'Unknown')}',
        'Publisher / Journal: ${or(v(m['journalName']), or(v(m['publisher']), s.publisher ?? 'Unknown'))}',
        'Selected Pages: $range',
        'Selected Text:',
        text.isEmpty ? s.fullContent : text,
      ].join('\n'),
    );
  }
  if (s.kind == 'image') {
    final m = s.imageMeta ?? const {};
    final label = or(v(m['sourceLabel']), or(title, 'Image OCR Source'));
    return (
      kind: 'image',
      title: label,
      content: [
        'Source Type: Image OCR source',
        'Source Label: ${or(v(m['sourceLabel']), or(title, 'Unknown'))}',
        'Citation Type: ${or(v(m['citationKind']), 'Unknown')}',
        'Image Count: ${(m['imageCount'] as num?)?.toInt() ?? 0}',
        'Author / Contributor: ${s.author ?? 'Unknown'}',
        'Publication Year: ${s.publishedYear ?? 'Unknown'}',
        'Confirmed OCR Text:',
        or(v(m['finalSnippet']), s.fullContent),
      ].join('\n'),
    );
  }
  final f = s.fieldworkMeta;
  if (s.kind == 'fieldwork' && f != null) {
    final custom = [
      for (final e in ((f['customFields'] as Map?) ?? const {}).entries)
        if ('${e.value ?? ''}'.trim().isNotEmpty) '${e.key}: ${e.value}',
    ];
    return (
      kind: 'fieldwork',
      title: or(v(f['title']), or(title, 'Fieldwork Entry')),
      content: [
        'Source Type: Primary fieldwork entry',
        'Research Type: ${or(v(f['researchType']), 'Unknown')}',
        'Title / Topic: ${or(v(f['title']), or(title, 'Unknown'))}',
        'Date Conducted: ${or(v(f['dateConducted']), s.publishedYear ?? 'Unknown')}',
        'Researcher / Recorder: ${or(v(f['researcherName']), s.author ?? 'Unknown')}',
        'Location: ${or(v(f['location']), 'Unknown')}',
        'Participants / Subjects: ${or(v(f['participants']), 'Unknown')}',
        ...custom,
        'Method Summary:',
        v(f['methodSummary']),
        'Key Findings:',
        v(f['keyFindings']),
        'Notes:',
        v(f['notes']),
      ].join('\n'),
    );
  }
  final link = s.kind == null || s.kind == 'url';
  return (
    kind: link ? 'search' : 'manual',
    title: or(title, 'Source'),
    content: [s.kind != null ? 'Source Type: ${s.kind}' : 'Source Type: Search / web source', s.fullContent].join('\n\n'),
  );
}

/// The generate request: the web's `organizerState`, as Lucas reads it.
Map<String, dynamic> generationRequest(GuidedDraft d) {
  final c = d.config ?? const GuidedConfig();
  final a = d.analysis;
  return {
    'wordCount': c.wordCount,
    'essayTopic': a?.essayTopic ?? '',
    'essayType': a?.essayType ?? '',
    'tone': c.tone,
    'citationStyle': c.citationStyle,
    'keywords': c.specifyKeywords ? c.keywords : '',
    'outlines': [for (final o in d.chosen) {'type': o.type, 'title': o.title, 'description': o.description}],
    'rubric': [for (final r in d.rubric) {'name': r.name, 'points': ?r.points, 'description': r.description}],
    'sources': [
      for (final s in sourcesForWriting(c))
        () {
          final input = compactionInput(s);
          final done = s.json['compactedContent'];
          return {
            'kind': input.kind,
            'title': s.title ?? input.title,
            'publisher': s.publisher ?? '',
            'author': s.author ?? '',
            'publishedYear': s.publishedYear ?? '',
            'content': input.content,
            if (done is String && done.trim().isNotEmpty) 'compacted': done,
          };
        }(),
    ],
  };
}

// ── Step 6: the rubric grade ─────────────────────────────────────────────

@immutable
class CriterionGrade {
  const CriterionGrade({required this.name, required this.score, this.maxPoints, this.feedback = ''});

  factory CriterionGrade.fromJson(Map<String, dynamic> j) => CriterionGrade(
        name: j['name'] as String? ?? '',
        score: (j['score'] as num?)?.toDouble() ?? 0,
        maxPoints: (j['maxPoints'] as num?)?.toDouble(),
        feedback: j['feedback'] as String? ?? '',
      );

  final String name;
  final double score;
  final double? maxPoints;
  final String feedback;

  /// The web's: out of ten when the rubric gave no points.
  double get max => maxPoints ?? 10;
  int get percent => max <= 0 ? 0 : (score / max * 100).round();

  Map<String, dynamic> toJson() => {'name': name, 'score': score, 'maxPoints': maxPoints, 'feedback': feedback};
}

/// The web's `RubricGradingResult`.
@immutable
class RubricGrade {
  const RubricGrade({required this.criteria, required this.overallPercentage, required this.summary});

  factory RubricGrade.fromJson(Map<String, dynamic> j) => RubricGrade(
        criteria: [for (final c in (j['criteria'] as List? ?? const [])) CriterionGrade.fromJson(c as Map<String, dynamic>)],
        overallPercentage: (j['overallPercentage'] as num?)?.round() ?? 0,
        summary: j['summary'] as String? ?? '',
      );

  final List<CriterionGrade> criteria;
  final int overallPercentage;
  final String summary;

  Map<String, dynamic> toJson() => {
        'criteria': [for (final c in criteria) c.toJson()],
        'overallPercentage': overallPercentage,
        'summary': summary,
      };
}

/// The web's `scoreGrade`.
String letterGrade(int pct) => switch (pct) {
      >= 97 => 'A+',
      >= 93 => 'A',
      >= 90 => 'A−',
      >= 87 => 'B+',
      >= 83 => 'B',
      >= 80 => 'B−',
      >= 77 => 'C+',
      >= 73 => 'C',
      >= 70 => 'C−',
      >= 60 => 'D',
      _ => 'F',
    };

/// The web's `scoreColor`.
Color scoreColor(int pct) => switch (pct) {
      >= 85 => const Color(0xFF22C55E),
      >= 70 => const Color(0xFFEAB308),
      >= 50 => const Color(0xFFF97316),
      _ => const Color(0xFFEF4444),
    };

/// The web's keyword list: comma separated, trimmed.
List<String> keywordList(String keywords) => [for (final k in keywords.split(',')) if (k.trim().isNotEmpty) k.trim()];

// ── Step 8: the edited document ──────────────────────────────────────────

const _lf = '\n';
const _crlf = '\r\n';
final _blankLines = RegExp(r'\n(?:[ \t]*\n)+');

/// The citation styles the Editor can lay the essay out in (Doc Oct's).
const editorStyles = ['APA', 'MLA', 'Chicago', 'Harvard', 'IEEE'];

/// Step 8's document: the layout style, the style the in-text citations are
/// written in, and the body as Quill delta ops (with the student's bold,
/// italics and lists).
@immutable
class GuidedDocument {
  const GuidedDocument({required this.style, required this.citationsStyle, required this.delta});

  factory GuidedDocument.fromJson(Map<String, dynamic> j) => GuidedDocument(
        style: j['style'] as String? ?? 'APA',
        citationsStyle: j['citationsStyle'] as String? ?? 'APA',
        delta: [for (final op in (j['delta'] as List? ?? const [])) Map<String, dynamic>.from(op as Map)],
      );

  /// The first document for [essay] in [citationStyle] ('None' lays out as APA
  /// and has no citations to change).
  factory GuidedDocument.start(String essay, String citationStyle) {
    // Paragraphs are lines on the paper (its spacing does the rest).
    final body = essay.replaceAll(_crlf, _lf).replaceAll(_blankLines, _lf).trim();
    return GuidedDocument(
      style: editorStyles.contains(citationStyle) ? citationStyle : 'APA',
      citationsStyle: citationStyle,
      delta: [
        {'insert': '$body$_lf'},
      ],
    );
  }

  final String style;
  final String citationsStyle;
  final List<Map<String, dynamic>> delta;

  /// Citations in the text are in another style than the layout.
  bool get citationsBehind => citationsStyle != 'None' && citationsStyle != style;

  GuidedDocument copyWith({String? style, String? citationsStyle, List<Map<String, dynamic>>? delta}) => GuidedDocument(
        style: style ?? this.style,
        citationsStyle: citationsStyle ?? this.citationsStyle,
        delta: delta ?? this.delta,
      );

  Map<String, dynamic> toJson() => {'style': style, 'citationsStyle': citationsStyle, 'delta': delta};
}

/// The references for [style]: Lucas's own list when the layout is the style
/// he wrote in, otherwise the sources formatted in [style] (alphabetical,
/// numbered in order for IEEE).
List<String> referenceEntries({required String style, required String writtenStyle, required String bibliography, required List<GuidedSource> sources}) {
  if (style == writtenStyle || sources.isEmpty) {
    return [for (final l in bibliography.split(_lf)) if (l.trim().isNotEmpty) l.trim()];
  }
  final ordered = [...sources];
  if (style != 'IEEE') {
    String key(GuidedSource s) => (s.author ?? s.title ?? '').toLowerCase();
    ordered.sort((a, b) => key(a).compareTo(key(b)));
  }
  return [for (final (i, s) in ordered.indexed) formatReference(style, s, i + 1)];
}
