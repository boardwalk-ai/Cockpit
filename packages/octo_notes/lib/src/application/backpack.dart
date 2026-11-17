import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_providers.dart';
import 'session_providers.dart';

/// Backpack (Organize): the student's subjects with their chapters and
/// files, weekly class times and assignments. Server data only.

Color _hex(String? v, Color fallback) {
  final h = v?.replaceFirst('#', '');
  final n = h == null || h.length != 6 ? null : int.tryParse(h, radix: 16);
  return n == null ? fallback : Color(0xFF000000 | n);
}

@immutable
class BackpackSubject {
  const BackpackSubject({
    required this.id,
    required this.name,
    this.instructor,
    required this.color,
    this.chapters = 0,
    this.files = 0,
  });

  factory BackpackSubject.fromJson(Map<String, dynamic> j) => BackpackSubject(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Subject',
        instructor: j['instructor'] as String?,
        color: _hex(j['color'] as String?, const Color(0xFFE11D2E)),
        chapters: (j['chapters'] as num?)?.toInt() ?? 0,
        files: (j['files'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String name;
  final String? instructor;
  final Color color;
  final int chapters;
  final int files;
}

@immutable
class BackpackChapter {
  const BackpackChapter({required this.id, required this.name, this.description, this.position = 0});

  factory BackpackChapter.fromJson(Map<String, dynamic> j) => BackpackChapter(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Chapter',
        description: j['description'] as String?,
        position: (j['position'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String name;
  final String? description;
  final int position;
}

@immutable
class BackpackFile {
  const BackpackFile({
    required this.id,
    required this.chapterId,
    required this.filename,
    required this.mime,
    this.bytes = 0,
    required this.createdAt,
  });

  factory BackpackFile.fromJson(Map<String, dynamic> j) => BackpackFile(
        id: j['id'] as String,
        chapterId: j['chapterId'] as String,
        filename: j['filename'] as String? ?? 'File',
        mime: j['mime'] as String? ?? '',
        bytes: (j['bytes'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
      );

  final String id;
  final String chapterId;
  final String filename;
  final String mime;
  final int bytes;
  final DateTime createdAt;

  IconData get icon {
    final n = filename.toLowerCase();
    if (mime == 'application/pdf') return Icons.picture_as_pdf_rounded;
    if (n.endsWith('.pptx')) return Icons.slideshow_rounded;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime.startsWith('audio/')) return Icons.audiotrack_rounded;
    return Icons.description_outlined;
  }
}

/// A weekly class: [days] 1 (Monday) … 7 (Sunday), times in minutes.
@immutable
class BackpackClass {
  const BackpackClass({required this.id, required this.subjectId, required this.days, required this.startMin, required this.endMin});

  factory BackpackClass.fromJson(Map<String, dynamic> j) => BackpackClass(
        id: j['id'] as String,
        subjectId: j['subjectId'] as String,
        days: [for (final d in (j['days'] as List? ?? const [])) (d as num).toInt()],
        startMin: (j['startMin'] as num).toInt(),
        endMin: (j['endMin'] as num).toInt(),
      );

  final String id;
  final String subjectId;
  final List<int> days;
  final int startMin;
  final int endMin;
}

@immutable
class BackpackAssignment {
  const BackpackAssignment({required this.id, required this.subjectId, required this.description, required this.dueAt});

  factory BackpackAssignment.fromJson(Map<String, dynamic> j) => BackpackAssignment(
        id: j['id'] as String,
        subjectId: j['subjectId'] as String,
        description: j['description'] as String? ?? '',
        dueAt: DateTime.parse(j['dueAt'] as String).toLocal(),
      );

  final String id;
  final String subjectId;
  final String description;
  final DateTime dueAt;
}

@immutable
class BackpackHome {
  const BackpackHome({required this.subjects, required this.classes, required this.assignments});

  factory BackpackHome.fromJson(Map<String, dynamic> j) => BackpackHome(
        subjects: [for (final s in (j['subjects'] as List? ?? const [])) BackpackSubject.fromJson(s as Map<String, dynamic>)],
        classes: [for (final c in (j['classes'] as List? ?? const [])) BackpackClass.fromJson(c as Map<String, dynamic>)],
        assignments: [
          for (final a in (j['assignments'] as List? ?? const [])) BackpackAssignment.fromJson(a as Map<String, dynamic>),
        ],
      );

  final List<BackpackSubject> subjects;
  final List<BackpackClass> classes;
  final List<BackpackAssignment> assignments;

  BackpackSubject? subject(String id) => subjects.where((s) => s.id == id).firstOrNull;

  /// The classes on [day] (1 = Monday), earliest first.
  List<BackpackClass> classesOn(int day) => [...classes.where((c) => c.days.contains(day))]
    ..sort((a, b) => a.startMin.compareTo(b.startMin));

  /// Open assignments due on [day]'s date.
  List<BackpackAssignment> dueOn(DateTime day) => [
        for (final a in assignments)
          if (a.dueAt.year == day.year && a.dueAt.month == day.month && a.dueAt.day == day.day) a,
      ];
}

@immutable
class BackpackSubjectPage {
  const BackpackSubjectPage({required this.subject, required this.chapters, required this.files});

  factory BackpackSubjectPage.fromJson(Map<String, dynamic> j) => BackpackSubjectPage(
        subject: BackpackSubject.fromJson(j['subject'] as Map<String, dynamic>),
        chapters: [for (final c in (j['chapters'] as List? ?? const [])) BackpackChapter.fromJson(c as Map<String, dynamic>)],
        files: [for (final f in (j['files'] as List? ?? const [])) BackpackFile.fromJson(f as Map<String, dynamic>)],
      );

  final BackpackSubject subject;
  final List<BackpackChapter> chapters;
  final List<BackpackFile> files;
}

/// Signed out (or no server): null, and the page says so.
final backpackProvider = FutureProvider.autoDispose<BackpackHome?>((ref) async {
  ref.watch(notesAuthStateProvider);
  final api = ref.watch(octoNotesApiProvider);
  if (api == null) return null;
  return BackpackHome.fromJson(await api.backpack());
});

final backpackSubjectProvider = FutureProvider.autoDispose.family<BackpackSubjectPage?, String>((ref, id) async {
  final api = ref.watch(octoNotesApiProvider);
  if (api == null) return null;
  return BackpackSubjectPage.fromJson(await api.subject(id));
});

/// "2:30 PM".
String clockOf(int minutes) {
  final h = minutes ~/ 60 % 24, m = minutes % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

/// 2400000 → "2.3 MB".
String sizeOf(int bytes) =>
    bytes >= 1 << 20 ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';
