import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_slides/octo_slides.dart';

String sse(List<Map<String, Object?>> events) => events.map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n').join();

void main() {
  test('events parse, and a reconnect does not repeat the history', () async {
    var connects = 0;
    final first = [
      {'type': 'turn_started', 'text': 'A deck'},
      {'type': 'thinking_progress', 'id': 't1', 'text': 'hmm'},
      {'type': 'ask_user', 'question': 'How many slides?', 'kind': 'slide_count', 'suggestions': ['5 slides']},
    ];
    final second = [
      ...first,
      {'type': 'answered', 'text': '5 slides'},
      {'type': 'complete', 'summary': 'Done'},
    ];
    final client = MockClient.streaming((req, _) async {
      connects++;
      expect(req.headers['Authorization'], 'Bearer tok');
      // the first connection drops after three events; the second replays all
      final body = sse(connects == 1 ? first : second);
      return http.StreamedResponse(Stream.value(utf8.encode(body)), 200);
    });
    final repo = ApiOctoSlidesRepository(baseUrl: 'http://api.test', idToken: () async => 'tok', client: client);
    final got = <RunEvent>[];
    final done = Completer<void>();
    final sub = repo.events('d1').listen((e) {
      got.add(e);
      if (e is Completed) done.complete();
    });
    await done.future.timeout(const Duration(seconds: 10));
    await sub.cancel();
    expect(got.map((e) => e.runtimeType), [TurnStarted, AskUser, Answered, Completed]);
    expect((got[1] as AskUser).kind, QuestionKind.slideCount);
    expect(connects, 2);
  });

  test('a refused request carries the server message', () async {
    final repo = ApiOctoSlidesRepository(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response(jsonEncode({'error': 'This deck is being designed on octopilotai.app right now.'}), 409)),
    );
    expect(
      () => repo.send('d1', 'shorter'),
      throwsA(isA<OctoSlidesApiException>().having((e) => e.body, 'body', contains('octopilotai.app')).having((e) => e.status, 'status', 409)),
    );
  });

  test('the deck list maps statuses', () async {
    final repo = ApiOctoSlidesRepository(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response(
            jsonEncode({
              'decks': [
                {'id': 'a', 'title': 'Compost', 'status': 'ready', 'slideCount': 6, 'themeName': 'Moss Ledger', 'updatedAt': '2026-11-18T00:00:00Z'},
                {'id': 'b', 'title': 'Trip', 'status': 'designing', 'progress': 'Being designed on octopilotai.app', 'busyOn': 'web', 'updatedAt': '2026-11-18T00:00:00Z'},
              ],
            }),
            200,
          )),
    );
    final decks = await repo.decks();
    expect(decks.map((d) => d.status), [DeckStatus.ready, DeckStatus.designing]);
    expect(decks[1].fromWeb, isTrue);
    expect(decks[0].themeName, 'Moss Ledger');
  });
}
