import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'models.dart';
import 'octo_slides_repository.dart';
import 'slide_themes.dart';

/// A designer played on the phone: the same events the API sends, with no
/// server. For building the UI, demos and tests. [pace] scales every pause
/// (tests use [Duration.zero]-like tiny paces).
class DemoOctoSlidesRepository implements OctoSlidesRepository {
  DemoOctoSlidesRepository({this.pace = const Duration(milliseconds: 700)}) {
    _seed();
  }

  final Duration pace;
  final _decks = <String, _DemoDeck>{};
  var _next = 0;

  void _seed() {
    final now = DateTime.now();
    for (final (title, theme, count, ago, web) in [
      ('Uzbekistan travel guide', 'Tidal Ink', 8, const Duration(hours: 5), true),
      ('Q3 sales review', 'Solar Noir', 10, const Duration(days: 2), false),
    ]) {
      final d = _DemoDeck('demo-${_next++}', title, now.subtract(ago))
        ..theme = theme
        ..fromWeb = web
        ..slides = count
        ..ready = true;
      d.history.addAll([
        TurnStarted('A deck about ${title.toLowerCase()}'),
        const ToolStarted('p', 'outline_deck', 'Planning the deck'),
        ToolFinished('p', 'outline_deck', true, 'Planned $count slides'),
        OutlineEvent(_titles(title, count)),
        SlidesRendered([for (var i = 1; i <= count; i++) i], 1),
        DeckReady(2400000 + count * 180000, 1),
        Completed('Your deck is ready: $count slides in $theme.'),
      ]);
      _decks[d.id] = d;
    }
  }

  @override
  Future<List<DeckSummary>> decks() async => [
        for (final d in _decks.values.toList()..sort((a, b) => b.updated.compareTo(a.updated)))
          DeckSummary(
            id: d.id,
            title: d.title,
            status: d.failed
                ? DeckStatus.failed
                : d.question != null
                    ? DeckStatus.waiting
                    : d.ready && !d.running
                        ? DeckStatus.ready
                        : DeckStatus.designing,
            updatedAt: d.updated,
            slideCount: d.slides,
            themeName: d.theme,
            progress: d.progress,
            fromWeb: d.fromWeb,
          ),
      ];

  @override
  Future<String> start(String prompt, List<Attachment> files) async {
    final d = _DemoDeck('demo-${_next++}', _titleOf(prompt), DateTime.now());
    _decks[d.id] = d;
    unawaited(_firstTurn(d, prompt, files));
    return d.id;
  }

  @override
  Stream<RunEvent> events(String deckId) {
    final d = _decks[deckId];
    if (d == null) return Stream.error(StateError('No deck $deckId'));
    // history and the live subscription in one synchronous step, so no
    // event falls between them
    StreamSubscription<RunEvent>? sub;
    late final StreamController<RunEvent> out;
    out = StreamController<RunEvent>(
      onListen: () {
        for (final e in List.of(d.history)) {
          out.add(e);
        }
        sub = d.live.stream.listen(out.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<void> answer(String deckId, String text) async {
    final d = _decks[deckId]!;
    final q = d.question;
    if (q == null) return;
    d.question = null;
    q.complete(text);
  }

  @override
  Future<void> send(String deckId, String text) async {
    final d = _decks[deckId]!;
    if (d.running) {
      d.emit(Steered(text, true));
      return;
    }
    unawaited(_change(d, text));
  }

  @override
  Future<void> stop(String deckId) async {
    final d = _decks[deckId]!;
    if (!d.running) return;
    d.stopped = true;
    d.question?.complete('');
    d.question = null;
  }

  @override
  Future<DeckFile> file(String deckId) async {
    final d = _decks[deckId]!;
    return DeckFile(name: '${d.title}.pptx', bytes: utf8.encode('OctoSlides demo deck: ${d.title}'));
  }

  @override
  Future<String> title(String deckId) async => _decks[deckId]?.title ?? 'Deck';

  @override
  Future<String?> themeName(String deckId) async => _decks[deckId]?.theme;

  /// The demo has no renderer: the screens draw their sketches.
  @override
  Future<Uint8List?> slideImage(String deckId, int n) async => null;

  // ── the play ──

  Future<void> _wait([double k = 1]) => Future<void>.delayed(pace * k);

  Future<void> _step(_DemoDeck d, String id, String name, String doing, String done, [double k = 1]) async {
    d.emit(ToolStarted(id, name, doing));
    await _wait(k);
    d.emit(ToolFinished(id, name, true, done));
  }

  Future<void> _firstTurn(_DemoDeck d, String prompt, List<Attachment> files) async {
    d.running = true;
    d.emit(TurnStarted(prompt));
    await _wait(0.6);
    for (final f in files) {
      await _step(d, 'read-${f.name}', 'read_document', 'Reading ${f.name}', 'Read ${f.name}');
    }
    if (d.stopped) return _halt(d);

    d.emit(const AskUser('How many slides?', QuestionKind.slideCount, ['5 slides', '6 slides', '8 slides', '12 slides']));
    final count = int.tryParse(RegExp(r'\d+').firstMatch(await d.ask())?.group(0) ?? '') ?? 6;
    if (d.stopped) return _halt(d);
    d.slides = count.clamp(3, 20);

    d.emit(const AskUser('And the colours?', QuestionKind.colorTheme, []));
    final themeAnswer = await d.ask();
    if (d.stopped) return _halt(d);
    d.theme = SlideTheme.byName(themeAnswer)?.name ?? 'Moss Ledger';

    await _step(d, 'plan', 'outline_deck', 'Planning ${d.slides} slides', 'Planned ${d.slides} slides');
    final titles = _titles(d.title, d.slides);
    d.emit(OutlineEvent(titles));
    await _design(d, [for (var i = 1; i <= d.slides; i++) i], titles);
    if (d.stopped) return _halt(d);
    await _step(d, 'check', 'critique_slides', 'Checking every slide', 'Checked every slide', 1.2);
    _finish(d, 'Your deck is ready. I opened with the strongest number and ended on a clear ask.');
  }

  Future<void> _design(_DemoDeck d, List<int> which, List<String> titles) async {
    final done = <int>[for (var i = 1; i <= d.slides; i++) if (!which.contains(i) && d.ready) i];
    for (final n in which) {
      if (d.stopped) return;
      d.progress = 'Designing slide $n of ${d.slides}';
      await _step(d, 'slide-$n', 'design_slide', 'Designing slide $n: ${titles[n - 1]}', 'Designed slide $n', 1.3);
      done.add(n);
      d.version += 1;
      d.emit(SlidesRendered(List.of(done)..sort(), d.version));
    }
  }

  Future<void> _change(_DemoDeck d, String text) async {
    d.running = true;
    d.stopped = false;
    d.emit(TurnStarted(text));
    await _wait(0.6);
    final target = 1 + Random(text.hashCode).nextInt(d.slides);
    await _design(d, [target], _titles(d.title, d.slides));
    if (d.stopped) return _halt(d);
    _finish(d, 'Done. Slide $target is updated.');
  }

  void _finish(_DemoDeck d, String summary) {
    d.ready = true;
    d.running = false;
    d.progress = null;
    d.updated = DateTime.now();
    d.emit(DeckReady(2200000 + d.slides * 170000, d.version));
    d.emit(Completed(summary));
  }

  void _halt(_DemoDeck d) {
    d.running = false;
    d.stopped = false;
    d.progress = null;
    d.emit(const Stopped('Stopped. Send a message to carry on.'));
  }

  static String _titleOf(String prompt) {
    final words = prompt.replaceAll(RegExp(r'[^\w\s-]'), '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(5).toList();
    if (words.isEmpty) return 'New deck';
    final t = words.join(' ');
    return t[0].toUpperCase() + t.substring(1);
  }

  static List<String> _titles(String title, int n) {
    const middle = ['Why it matters', 'What we found', 'How it works', 'The numbers', 'What others do', 'Costs and savings', 'The plan', 'Risks', 'Timeline', 'Who is involved'];
    return [title, for (var i = 0; i < n - 2; i++) middle[i % middle.length], 'What we ask'];
  }
}

class _DemoDeck {
  _DemoDeck(this.id, this.title, this.updated);

  final String id;
  final String title;
  DateTime updated;
  final history = <RunEvent>[];
  final live = StreamController<RunEvent>.broadcast();
  Completer<String>? question;
  String? theme;
  String? progress;
  var slides = 6;
  var version = 0;
  var running = false;
  var ready = false;
  var stopped = false;
  var failed = false;
  var fromWeb = false;

  void emit(RunEvent e) {
    history.add(e);
    live.add(e);
  }

  Future<String> ask() {
    final c = Completer<String>();
    question = c;
    return c.future.then((answer) {
      if (answer.isNotEmpty) emit(Answered(answer));
      return answer;
    });
  }
}
