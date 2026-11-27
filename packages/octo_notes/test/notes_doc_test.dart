import 'package:flutter_test/flutter_test.dart';
import 'package:octo_notes/src/domain/notes_doc.dart';

void main() {
  test('typing inside a styled word keeps the style on the new letters', () {
    final moved = shiftMarks(
      [const TextMark(0, 3, styles: {MarkStyle.bold})],
      'ATP',
      'ATXP',
    );
    expect(moved, [const TextMark(0, 4, styles: {MarkStyle.bold})]);
  });

  test('a note round-trips text, marks, and a block this app does not know', () {
    final doc = NotesDoc.fromJson({
      'id': 'n1',
      'title': 'Glycolysis',
      'revision': 3,
      'content': {
        'blocks': [
          {
            'id': 'b1',
            'type': 'paragraph',
            'text': 'ATP',
            'marks': [
              {'start': 0, 'end': 3, 'bold': true},
            ],
          },
          {'id': 'b2', 'type': 'futureWidget', 'extra': 1},
        ],
      },
    });
    final again = NotesDoc.fromJson({
      'id': doc.id,
      'title': doc.title,
      'revision': doc.revision,
      'content': doc.contentJson(),
    });
    expect(again.blocks.first.marks.single, const TextMark(0, 3, styles: {MarkStyle.bold}));
    expect(again.blocks.last.type, 'futureWidget');
    expect(again.blocks.last.raw['extra'], 1);
  });
}
