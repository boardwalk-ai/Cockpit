import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'config_models.dart';
import 'generation_models.dart';

/// A file attached to the assignment: a photo, PDF, Word or text file.
@immutable
class GuidedFile {
  const GuidedFile({required this.name, required this.mime, required this.bytes});

  final String name;
  final String mime;
  final Uint8List bytes;

  bool get isImage => mime.startsWith('image/');

  Map<String, String> toJson() => {'name': name, 'mime': mime, 'data': base64Encode(bytes)};

  /// The type from the name, for pickers that don't say.
  static String mimeOf(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.docx')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    if (n.endsWith('.txt')) return 'text/plain';
    if (n.endsWith('.md')) return 'text/markdown';
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }
}

/// Hein's reading of the assignment (the web's `/api/hein/analyze` shape).
@immutable
class Analysis {
  const Analysis({
    required this.analysis,
    required this.essayTopic,
    required this.essayType,
    required this.scope,
    required this.structure,
  });

  factory Analysis.fromJson(Map<String, dynamic> j) => Analysis(
        analysis: j['analysis'] as String? ?? '',
        essayTopic: j['essayTopic'] as String? ?? '',
        essayType: j['essayType'] as String? ?? '',
        scope: j['scope'] as String? ?? '',
        structure: j['structure'] as String? ?? '',
      );

  final String analysis;
  final String essayTopic;
  final String essayType;
  final String scope;
  final String structure;

  Map<String, dynamic> toJson() => {
        'analysis': analysis,
        'essayTopic': essayTopic,
        'essayType': essayType,
        'scope': scope,
        'structure': structure,
      };
}

/// One rubric line.
@immutable
class Criterion {
  const Criterion({required this.name, required this.description, this.points});

  factory Criterion.fromJson(Map<String, dynamic> j) => Criterion(
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        points: (j['points'] as num?)?.toDouble(),
      );

  final String name;
  final String description;
  final double? points;

  Map<String, dynamic> toJson() => {'name': name, 'description': description, 'points': ?points};
}

/// Outline sections, in the order an essay has them.
const outlineTypes = ['Introduction', 'Body Paragraph', 'Conclusion'];

/// One section of the outline (Lily's, or the student's edit of it).
@immutable
class OutlineCard {
  const OutlineCard({
    required this.id,
    required this.type,
    required this.title,
    this.description = '',
    this.bullets = const [],
    this.selected = false,
    this.hidden = false,
    this.isNew = false,
  });

  factory OutlineCard.fromJson(Map<String, dynamic> j) => OutlineCard(
        id: j['id'] as String? ?? '',
        type: outlineTypes.contains(j['type']) ? j['type'] as String : 'Body Paragraph',
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        bullets: [for (final b in (j['bullets'] as List? ?? const [])) b as String],
        selected: j['selected'] as bool? ?? false,
        hidden: j['hidden'] as bool? ?? false,
        isNew: j['isNew'] as bool? ?? false,
      );

  final String id;
  final String type;
  final String title;
  final String description;
  final List<String> bullets;
  final bool selected;
  final bool hidden;
  final bool isNew;

  int get rank => outlineTypes.indexOf(type);

  OutlineCard copyWith({String? title, String? description, bool? selected, bool? hidden, bool? isNew}) => OutlineCard(
        id: id,
        type: type,
        title: title ?? this.title,
        description: description ?? this.description,
        bullets: bullets,
        selected: selected ?? this.selected,
        hidden: hidden ?? this.hidden,
        isNew: isNew ?? this.isNew,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'description': description,
        'bullets': bullets,
        'selected': selected,
        'hidden': hidden,
        'isNew': isNew,
      };
}

/// Introduction first, Conclusion last; the order within a type stays.
List<OutlineCard> sortOutlines(List<OutlineCard> cards) {
  final indexed = cards.indexed.toList()
    ..sort((a, b) {
      final byType = a.$2.rank.compareTo(b.$2.rank);
      return byType != 0 ? byType : a.$1.compareTo(b.$1);
    });
  return [for (final (_, c) in indexed) c];
}

/// [all] with [shown]`[from]` moved to [to] (its place once taken out of
/// [shown], which is [all] filtered). Null when that would put it among
/// another type's sections: a card stays with its own type, as on the web.
List<OutlineCard>? moveOutline(List<OutlineCard> all, List<OutlineCard> shown, int from, int to) {
  final moving = shown[from];
  final rest = List.of(shown)..removeAt(from);
  final before = to < rest.length ? rest[to] : null;
  final after = to > 0 ? rest[to - 1] : null;
  if (before?.type != moving.type && after?.type != moving.type) return null;
  final out = List.of(all)..removeWhere((c) => c.id == moving.id);
  if (before != null && before.type == moving.type) {
    out.insert(out.indexWhere((c) => c.id == before.id), moving);
  } else {
    out.insert(out.indexWhere((c) => c.id == after!.id) + 1, moving);
  }
  return out;
}

/// Where the essay is.
enum GuidedStep { instructions, outlines, configuration, format, generation, preview, humanizer, editor, export }

/// Step 4: the title page and header details (the web's Organizer fields).
@immutable
class GuidedFormat {
  const GuidedFormat({
    this.finalEssayTitle = '',
    this.studentName = '',
    this.instructorName = '',
    this.institutionName = '',
    this.courseInfo = '',
    this.subjectCode = '',
    this.essayDate = '',
  });

  factory GuidedFormat.fromJson(Map<String, dynamic> j) => GuidedFormat(
        finalEssayTitle: j['finalEssayTitle'] as String? ?? '',
        studentName: j['studentName'] as String? ?? '',
        instructorName: j['instructorName'] as String? ?? '',
        institutionName: j['institutionName'] as String? ?? '',
        courseInfo: j['courseInfo'] as String? ?? '',
        subjectCode: j['subjectCode'] as String? ?? '',
        essayDate: j['essayDate'] as String? ?? '',
      );

  final String finalEssayTitle, studentName, instructorName, institutionName, courseInfo, subjectCode;

  /// "November 22 2026", the way the web stores it.
  final String essayDate;

  Map<String, dynamic> toJson() => {
        'finalEssayTitle': finalEssayTitle,
        'studentName': studentName,
        'instructorName': instructorName,
        'institutionName': institutionName,
        'courseInfo': courseInfo,
        'subjectCode': subjectCode,
        'essayDate': essayDate,
      };
}

/// The essay being made: what the student gave, and what's been worked out.
/// Files themselves aren't kept, only their names.
@immutable
class GuidedDraft {
  const GuidedDraft({
    required this.instructions,
    this.fileNames = const [],
    this.rubricName,
    this.rubric = const [],
    this.imperfect = false,
    this.analysis,
    this.outlines = const [],
    this.step = GuidedStep.instructions,
    this.config,
    this.format,
    this.essay,
    this.grade,
    this.document,
    this.documentId,
    required this.updatedAt,
  });

  factory GuidedDraft.fromJson(Map<String, dynamic> j) => GuidedDraft(
        instructions: j['instructions'] as String? ?? '',
        fileNames: [for (final n in (j['fileNames'] as List? ?? const [])) n as String],
        rubricName: j['rubricName'] as String?,
        rubric: [for (final c in (j['rubric'] as List? ?? const [])) Criterion.fromJson(c as Map<String, dynamic>)],
        imperfect: j['imperfect'] as bool? ?? false,
        analysis: j['analysis'] == null ? null : Analysis.fromJson(j['analysis'] as Map<String, dynamic>),
        outlines: [for (final c in (j['outlines'] as List? ?? const [])) OutlineCard.fromJson(c as Map<String, dynamic>)],
        step: GuidedStep.values.where((s) => s.name == j['step']).firstOrNull ?? GuidedStep.instructions,
        config: j['config'] == null ? null : GuidedConfig.fromJson(j['config'] as Map<String, dynamic>),
        format: j['format'] == null ? null : GuidedFormat.fromJson(j['format'] as Map<String, dynamic>),
        essay: j['essay'] == null ? null : GuidedEssay.fromJson(j['essay'] as Map<String, dynamic>),
        grade: j['grade'] == null ? null : RubricGrade.fromJson(j['grade'] as Map<String, dynamic>),
        document: j['document'] == null ? null : GuidedDocument.fromJson(j['document'] as Map<String, dynamic>),
        documentId: j['documentId'] as String?,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '') ?? DateTime.now(),
      );

  final String instructions;
  final List<String> fileNames;
  final String? rubricName;
  final List<Criterion> rubric;
  final bool imperfect;
  final Analysis? analysis;
  final List<OutlineCard> outlines;
  final GuidedStep step;

  /// Step 3's settings and sources; null until the student gets there.
  final GuidedConfig? config;

  /// Step 4's title page details; null until the student gets there.
  final GuidedFormat? format;

  /// Step 5's essay; null until Lucas has written it.
  final GuidedEssay? essay;

  /// Step 6's rubric grade of [essay]; null until graded.
  final RubricGrade? grade;

  /// Step 8's edited document; null until the Editor opens.
  final GuidedDocument? document;

  /// Its row in the Essay Library (shared `documents`); null for a draft
  /// from before the Library.
  final String? documentId;
  final DateTime updatedAt;

  /// The sections picked for the essay, in order.
  List<OutlineCard> get chosen => [for (final c in outlines) if (c.selected && !c.hidden) c];

  GuidedDraft copyWith({Analysis? analysis, List<OutlineCard>? outlines, GuidedStep? step, GuidedConfig? config, GuidedFormat? format, GuidedEssay? essay, RubricGrade? grade, bool clearGrade = false, GuidedDocument? document, bool clearDocument = false, String? documentId}) => GuidedDraft(
        instructions: instructions,
        fileNames: fileNames,
        rubricName: rubricName,
        rubric: rubric,
        imperfect: imperfect,
        analysis: analysis ?? this.analysis,
        outlines: outlines ?? this.outlines,
        step: step ?? this.step,
        config: config ?? this.config,
        format: format ?? this.format,
        essay: essay ?? this.essay,
        grade: clearGrade ? null : grade ?? this.grade,
        document: clearDocument ? null : document ?? this.document,
        documentId: documentId ?? this.documentId,
        updatedAt: DateTime.now(),
      );

  /// What the Continue pill calls it.
  String get title {
    final topic = analysis?.essayTopic.trim() ?? '';
    if (topic.isNotEmpty) return topic;
    final first = instructions.trim().split('\n').first.trim();
    if (first.isNotEmpty) return first.length > 40 ? '${first.substring(0, 40)}…' : first;
    return fileNames.isEmpty ? 'Your essay' : fileNames.first;
  }

  Map<String, dynamic> toJson() => {
        'instructions': instructions,
        'fileNames': fileNames,
        'rubricName': ?rubricName,
        'rubric': [for (final c in rubric) c.toJson()],
        'imperfect': imperfect,
        'analysis': analysis?.toJson(),
        'outlines': [for (final c in outlines) c.toJson()],
        'step': step.name,
        'config': config?.toJson(),
        'format': format?.toJson(),
        'essay': essay?.toJson(),
        'grade': grade?.toJson(),
        'document': document?.toJson(),
        'documentId': ?documentId,
        'updatedAt': updatedAt.toIso8601String(),
      };
}
