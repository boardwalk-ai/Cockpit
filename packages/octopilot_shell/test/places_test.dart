import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octopilot_shell/octopilot_shell.dart';
import 'package:octopilot_shell/src/chat/places.dart';

const _modules = [
  ShellModuleEntry(id: 'octo_notes', mode: ShellMode.create, title: 'OctoNotes', description: '', icon: Icons.notes, path: '/notes'),
  ShellModuleEntry(id: 'study_studio', mode: ShellMode.learn, title: 'Study Studio', description: '', icon: Icons.style, path: '/study'),
  ShellModuleEntry(id: 'the_deck', mode: ShellMode.organize, title: 'The Deck', description: '', icon: Icons.folder, path: '/deck'),
  ShellModuleEntry(id: 'calendar', mode: ShellMode.organize, title: 'Calendar', description: '', icon: Icons.event),
];

String? _module(String said) => switch (placeFor(said, _modules)) {
      OpenModule(:final module) => module.id,
      _ => null,
    };

void main() {
  test('a module opens by its name, however it is said', () {
    expect(_module('Open OctoNotes'), 'octo_notes');
    expect(_module('open octo notes please'), 'octo_notes');
    expect(_module('Take me to Study Studio.'), 'study_studio');
    expect(_module('show my saved files'), 'the_deck');
    expect(_module('go to the deck'), 'the_deck');
  });

  test('settings opens; modules not out yet do not', () {
    expect(placeFor('open settings', _modules), isA<OpenPath>());
    expect(placeFor('open calendar', _modules), isNull);
  });

  test('"open my … notes" looks for those notes', () {
    final p = placeFor('Open my Krebs cycle notes', _modules);
    expect(p, isA<FindNote>());
    expect((p! as FindNote).query, 'krebs cycle');
    expect((placeFor('find the lecture about photosynthesis', _modules)! as FindNote).query, 'photosynthesis');
  });

  test('anything else is for the chat', () {
    expect(placeFor('What is the Krebs cycle?', _modules), isNull);
    expect(placeFor('open', _modules), isNull);
    expect(placeFor('I want to open up about my exams', _modules), isNull);
  });
}
