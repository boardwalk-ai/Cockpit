import 'dart:convert';
import 'dart:typed_data';

import 'package:doc_oct/doc_oct.dart' as doc;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/export_page.dart';
import 'package:guided_generation/src/generation_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show settle, still;

/// Files handed out, without the system dialogs.
class _FakeExport extends ExportService {
  bool pdfFails = false;
  bool saveCancelled = false;
  final saved = <(String, Uint8List)>[];
  final shared = <(String, String)>[];
  doc.EssayInput? input;
  doc.FormatStyle? style;

  @override
  Future<Uint8List> pdf(doc.EssayInput input, doc.FormatStyle style) async {
    if (pdfFails) throw StateError('no fonts');
    this.input = input;
    this.style = style;
    return Uint8List.fromList(latin1.encode('%PDF-1.4 /Type /Pages /Type /Page /Type /Page /Type /Page'));
  }

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    if (saveCancelled) return false;
    saved.add((name, bytes));
    return true;
  }

  @override
  Future<void> share(String name, Uint8List bytes, String mime) async => shared.add((name, mime));
}

GuidedDraft _draft({String style = 'APA'}) => GuidedDraft(
      instructions: 'Bagan',
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Temples', selected: true)],
      step: GuidedStep.export,
      config: const GuidedConfig(citationStyle: 'APA'),
      format: const GuidedFormat(
        finalEssayTitle: 'Kings and Temples',
        studentName: 'Kaung Myat San',
        courseInfo: 'HIST 210',
        subjectCode: 'ENG101',
        essayDate: 'November 22 2026',
      ),
      essay: const GuidedEssay(essay: 'Plain.', bibliography: 'UNESCO. (2019). Bagan.', words: 1000),
      document: GuidedDocument(style: style, citationsStyle: 'APA', delta: const [
        {'insert': 'The temples '},
        {'insert': 'rose', 'attributes': {'bold': true}},
        {'insert': ' (UNESCO, 2019).\nKings built them.\n'},
      ]),
      updatedAt: DateTime(2026, 11, 22),
    );

Future<_FakeExport> _pump(WidgetTester tester, {GuidedDraft? draft, _FakeExport? files}) async {
  tester.view.physicalSize = const Size(430, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode((draft ?? _draft()).toJson())});
  final f = files ?? _FakeExport();
  final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(const GuidedAccount(name: 'Ada', credits: 940)));
  await tester.pumpWidget(ProviderScope(
    overrides: [guidedHostProvider.overrideWithValue(host), exportServiceProvider.overrideWithValue(f)],
    child: still(const GuidedExportPage()),
  ));
  await settle(tester);
  return f;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await settle(tester);
}

void main() {
  test("the editor's text becomes formatted PDF paragraphs", () {
    final p = pdfParagraphs(const [
      {'insert': 'One '},
      {'insert': 'bold', 'attributes': {'bold': true, 'italic': true}},
      {'insert': ' line.\n'},
      {'insert': 'Item'},
      {'insert': '\n', 'attributes': {'list': 'bullet'}},
      {'insert': 'Deeper'},
      {'insert': '\n', 'attributes': {'indent': 2}},
      {'insert': '   \n'},
    ]);
    expect(p.map((e) => e.text), ['One bold line.', 'Item', 'Deeper']);
    expect(p[0].runs[1].bold && p[0].runs[1].italic, isTrue);
    expect(p[1].list, 'bullet');
    expect(p[2].indent, 2);
    expect(exportFileName('Kings and Temples!', 'pdf'), 'kings-and-temples.pdf');
    expect(exportFileName('  ', 'txt'), 'octopilot-export.txt');
    expect(pdfPageCount(Uint8List.fromList(latin1.encode('/Type /Pages /Type /Page /Type/Page'))), 2);
  });

  test('the text file carries the heading, body and references', () {
    final d = ExportDocument(_draft(style: 'MLA'));
    expect(d.course, 'HIST 210 (ENG101)');
    expect(d.text, contains('Kings and Temples\nKaung Myat San\nHIST 210 (ENG101)\nNovember 22, 2026'));
    expect(d.text, contains('The temples rose (UNESCO, 2019).\n\nKings built them.'));
    expect(d.text, contains('Works Cited\n\nUNESCO. (2019). Bagan.'));
    expect(d.pdfInput.richBody!.first.runs[1].bold, isTrue);
  });

  testWidgets('the pages, ready; Save PDF hands over the file, then the finale', (tester) async {
    final files = await _pump(tester);
    expect(find.text('Step 9 of 9'), findsOneWidget);
    expect(find.text('Ready to submit'), findsOneWidget);
    expect(find.text('Kings and Temples'), findsWidgets);
    expect(find.text('APA · 3 pages · 8 words'), findsOneWidget);
    expect(files.style, doc.FormatStyle.apa);
    expect(files.input!.references, ['UNESCO. (2019). Bagan.']);

    await _tap(tester, find.bySemanticsLabel('Save PDF'));
    expect(files.saved.single.$1, 'kings-and-temples.pdf');
    expect(find.text('Your essay leaves here,'), findsOneWidget);
    expect(find.text('kings-and-temples.pdf saved'), findsOneWidget);

    await _tap(tester, find.text('Back to my essay'));
    expect(find.text('Ready to submit'), findsOneWidget);
  });

  testWidgets('a text file, and sharing', (tester) async {
    final files = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Text'));
    await _tap(tester, find.bySemanticsLabel('Save text file'));
    expect(files.saved.single.$1, 'kings-and-temples.txt');
    expect(utf8.decode(files.saved.single.$2), contains('Kings built them.'));

    await _tap(tester, find.text('Back to my essay'));
    await _tap(tester, find.bySemanticsLabel('PDF'));
    await _tap(tester, find.byTooltip('Share'));
    expect(files.shared.single, ('kings-and-temples.pdf', 'application/pdf'));
  });

  testWidgets('closing the save dialog keeps you here', (tester) async {
    final files = await _pump(tester, files: _FakeExport()..saveCancelled = true);
    await _tap(tester, find.bySemanticsLabel('Save PDF'));
    expect(files.saved, isEmpty);
    expect(find.text('Your essay leaves here,'), findsNothing);
  });

  testWidgets("a PDF that can't be made says so", (tester) async {
    await _pump(tester, files: _FakeExport()..pdfFails = true);
    expect(find.text("Your PDF couldn't be made just now. Try again."), findsOneWidget);
  });

  testWidgets('starting a new essay clears the draft', (tester) async {
    await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Save PDF'));
    await _tap(tester, find.bySemanticsLabel('Start a new essay'));
    expect(find.text('Start a new essay?'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Start a new essay').last);
    expect(await DraftStore().load(), isNull);
  });
}
