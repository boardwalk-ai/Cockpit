import 'dart:convert';

import 'package:doc_oct/doc_oct.dart' as doc;
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/generation_models.dart';
import 'package:guided_generation/src/library/library_api.dart';

/// A Guided essay closed right after Generation: analysed, outlined, sources
/// found, title page filled in, essay written; not yet humanized or edited.
GuidedDraft _afterGeneration() => GuidedDraft(
      instructions: 'Write about the temples of Bagan.',
      documentId: 'a1',
      analysis: const Analysis(analysis: 'An informative essay.', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 'Pagan era', structure: '5 paragraphs'),
      outlines: const [
        OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples', description: 'Open.', bullets: ['Hook'], selected: true),
        OutlineCard(id: 'b', type: 'Body Paragraph', title: 'Kings and merit', description: 'Why they built.', selected: true),
        OutlineCard(id: 'x', type: 'Body Paragraph', title: 'Not chosen', selected: false),
      ],
      step: GuidedStep.preview,
      config: const GuidedConfig(
        citationStyle: 'MLA',
        sources: [
          GuidedSource({'url': 'https://whc.unesco.org/bagan', 'title': 'Bagan', 'author': 'UNESCO', 'publishedYear': '2019', 'publisher': 'WHC', 'fullContent': 'Temples', 'status': 'scraped'}),
          GuidedSource({'url': 'https://x.org', 'title': 'Other tab', 'manualSourceType': 'pdf', 'fullContent': 'x', 'status': 'scraped'}),
        ],
      ),
      format: const GuidedFormat(finalEssayTitle: 'Kings and Temples', studentName: 'Kaung Myat San', courseInfo: 'HIST 210', essayDate: 'November 22 2026'),
      essay: const GuidedEssay(essay: 'The temples rose (UNESCO).\n\nKings built them.', bibliography: 'UNESCO. "Bagan." WHC, 2019.', words: 1000),
      updatedAt: DateTime(2026, 11, 22),
    );

/// The state exactly as it lands in `documents.state` and is read back.
Map<String, dynamic> _stored(GuidedDraft d) => jsonDecode(jsonEncode(guidedState(d))) as Map<String, dynamic>;

void main() {
  group('Library metadata follows the essay through Guided Generation', () {
    test('each step shows on the shelf; finished once exported', () {
      final steps = <String>[];
      for (final s in GuidedStep.values) {
        final d = GuidedDraft(instructions: 'x', step: s, essay: s.index >= GuidedStep.preview.index ? const GuidedEssay(essay: 'E', bibliography: '', words: 1) : null, updatedAt: DateTime(2026));
        final p = draftProgress(d);
        steps.add(p.status == 'finished' ? 'finished' : p.step);
      }
      expect(steps, [
        'Step 1 of 9 · Instructions',
        'Step 2 of 9 · Outlines',
        'Step 3 of 9 · Configuration',
        'Step 4 of 9 · Format',
        'Step 5 of 9 · Generation',
        'Step 6 of 9 · Preview',
        'Step 7 of 9 · Humanizer',
        'Step 8 of 9 · Editor',
        'finished',
      ]);
    });

    test('closed after Generation: what is done and what is left, for any tool or agent', () {
      final p = _stored(_afterGeneration())['progress'] as Map<String, dynamic>;
      expect(p['tool'], 'guided');
      expect(p['step'], 'Step 6 of 9 · Preview');
      expect(p['done'], ['Instructions', 'Outlines', 'Configuration', 'Format', 'Generation']);
      expect(p['todo'], ['Preview', 'Humanizer', 'Editor', 'Export']);
      expect(p['hasEssay'], isTrue);
      expect(p['humanized'], isFalse);
      expect(p['sources'], 1);
      expect(p['outlines'], 2);
    });
  });

  group("Doc Oct finds what Guided Generation made", () {
    test('outlines, sources and the assignment analysis read with Doc Oct\'s own models', () {
      final s = _stored(_afterGeneration());
      final outlines = [for (final o in s['outlines'] as List) doc.OutlineData.fromJson(o as Map<String, dynamic>)];
      expect(outlines.map((o) => o.title), ['Four thousand temples', 'Kings and merit'], reason: 'the chosen sections, in order');
      expect(outlines.first.bullets, ['Hook']);
      final sources = [for (final x in s['sources'] as List) doc.Source.fromJson(x as Map<String, dynamic>)];
      expect(sources.single.title, 'Bagan', reason: 'the sources the essay was written from');
      expect(sources.single.author, 'UNESCO');
      final a = doc.HeinAnalysis.fromJson(s['assignmentAnalysis'] as Map<String, dynamic>);
      expect(a.essayTopic, 'The temples of Bagan');
      expect(s['onboardingTopic'], 'Write about the temples of Bagan.');
    });

    test('the title page, style and text open in Doc Oct\'s editor', () {
      final s = _stored(_afterGeneration());
      expect(s['style'], 'mla');
      expect(s['title'], 'Kings and Temples');
      expect(s['fields'], {
        'studentName': 'Kaung Myat San',
        'institutionName': '',
        'courseName': 'HIST 210',
        'instructorName': '',
        'date': 'November 22, 2026',
      });
      expect(s['body'], 'The temples rose (UNESCO).\nKings built them.');
      expect((s['delta'] as List).single['insert'], 'The temples rose (UNESCO).\nKings built them.\n');
      expect(s['bibliography'], 'UNESCO. "Bagan." WHC, 2019.');
    });

    test('edited in the Editor: its style and formatting are what Doc Oct gets', () {
      final d = _afterGeneration().copyWith(
        document: const GuidedDocument(style: 'Chicago', citationsStyle: 'Chicago', delta: [
          {'insert': 'Bold', 'attributes': {'bold': true}},
          {'insert': ' start.\n'},
        ]),
      );
      final s = _stored(d);
      expect(s['style'], 'chicago');
      expect((s['delta'] as List).first['attributes'], {'bold': true});
    });

    test('and back: edited in Doc Oct, it opens in Guided where it was, with the edits', () {
      final s = _stored(_afterGeneration());
      // Doc Oct writes its own keys over the top and keeps the rest.
      final fromDocOct = {
        ...s,
        'v': 2,
        'style': 'apa',
        'body': 'Edited in Doc Oct.',
        'delta': [
          {'insert': 'Edited in Doc Oct.\n'},
        ],
        'fields': {...(s['fields'] as Map), 'instructorName': 'Dr. Thant'},
      };
      final back = draftFromDocument('a1', LibraryEssay.fromJson({'id': 'a1'}), fromDocOct);
      expect(back.step, GuidedStep.preview, reason: 'Guided still knows its step');
      expect(back.outlines.where((o) => o.selected), hasLength(2));
      expect(back.analysis!.essayTopic, 'The temples of Bagan');
      expect(back.essay!.essay, 'Edited in Doc Oct.');
      expect(back.document!.style, 'APA');
      expect(back.format!.instructorName, 'Dr. Thant');
    });

    test('an essay born in Doc Oct keeps its analysis, outlines and sources in Guided', () {
      final docOct = {
        'v': 2,
        'style': 'harvard',
        'title': 'Teak and trade',
        'fields': {'studentName': 'Aung'},
        'body': 'Teak shaped the economy.',
        'onboardingTopic': 'Colonial forestry',
        'assignmentAnalysis': {'analysis': 'a', 'essayTopic': 'Teak', 'essayType': 'Analytical', 'scope': 's', 'structure': 'x'},
        'outlines': [
          {'type': 'Introduction', 'title': 'The forests', 'description': 'd', 'bullets': ['b']},
        ],
        'sources': [
          {'url': 'https://u', 'title': 'Forests', 'author': 'Bryant', 'publishedYear': '1997'},
        ],
      };
      final d = draftFromDocument('t1', LibraryEssay.fromJson({'id': 't1'}), docOct);
      expect(d.instructions, 'Colonial forestry');
      expect(d.analysis!.essayTopic, 'Teak');
      expect(d.chosen.single.title, 'The forests');
      expect(d.config!.sources.single.title, 'Forests');
      expect(d.config!.citationStyle, 'Harvard');
      expect(d.step, GuidedStep.editor);
    });
  });
}
