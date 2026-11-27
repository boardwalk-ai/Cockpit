import 'package:flutter/foundation.dart';

import 'guided_slides_api.dart';
import 'guided_slides_models.dart';

/// The guided deck: the draft, what's being asked of the planner, and every
/// change saved to the phone as it happens.
class GuidedSlidesController extends ChangeNotifier {
  GuidedSlidesController({required this.api, SlidesDraftStore? store}) : store = store ?? SlidesDraftStore();

  final GuidedSlidesApi api;
  final SlidesDraftStore store;

  var draft = const SlidesDraft();
  var loaded = false;

  /// What the whole page waits on: 'plan', 'add', 'scripts'. Null when idle.
  String? busy;

  /// Slides the planner is redoing one at a time.
  final busySlides = <String>{};

  var _disposed = false;

  Future<void> load() async {
    final saved = await store.load();
    if (saved != null) draft = saved;
    loaded = true;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _set(SlidesDraft d) {
    draft = d;
    _changed();
    store.save(d);
  }

  Future<T> _run<T>(String what, Future<T> Function() job) async {
    busy = what;
    _changed();
    try {
      return await job();
    } finally {
      busy = null;
      _changed();
    }
  }

  void edit(SlidesDraft d) => _set(d);

  void go(SlidesStep step) => _set(draft.copyWith(step: step));

  /// One step back (from the start, nothing: the page closes).
  bool back() {
    final i = draft.step.index;
    if (i == 0) return false;
    // a deck that is being made stays where it is; going back plans a new one
    _set(draft.copyWith(step: SlidesStep.values[i - 1], clearDeck: draft.step == SlidesStep.generation));
    return true;
  }

  /// From the request to the plan: the planner plans the deck (full), or the
  /// user starts with an empty plan (slide by slide).
  Future<void> plan() async {
    if (draft.prompt.trim().isEmpty) throw const GuidedSlidesException('Say what the presentation is about.');
    if (draft.mode == DeckMode.slideBySlide) {
      _set(draft.copyWith(step: SlidesStep.plan));
      return;
    }
    final slides = await _run('plan', () => api.planDeck(prompt: draft.prompt, count: draft.count));
    if (slides.isEmpty) throw const GuidedSlidesException('No plan came back. Try again.');
    _set(draft.copyWith(slides: slides, step: SlidesStep.plan));
  }

  /// A fresh plan for the whole deck.
  Future<void> replan() async {
    final n = draft.shown.isEmpty ? draft.count : draft.shown.length;
    final slides = await _run('plan', () => api.planDeck(prompt: draft.prompt, count: n.clamp(3, maxSlides)));
    if (slides.isEmpty) throw const GuidedSlidesException('No plan came back. Try again.');
    _set(draft.copyWith(slides: slides, count: slides.length));
  }

  /// A new slide at the end, about [topic] if the user said.
  Future<void> addSlide([String topic = '']) async {
    if (draft.slides.length >= maxSlides) throw const GuidedSlidesException('A deck can have up to $maxSlides slides.');
    final s = await _run('add', () => api.planSlide(prompt: draft.prompt, plan: draft.slides, at: draft.slides.length, topic: topic));
    _set(draft.copyWith(slides: [...draft.slides, s]));
  }

  /// The planner redoes one slide, in place.
  Future<void> rewriteSlide(String id) async {
    final i = draft.slides.indexWhere((s) => s.id == id);
    if (i < 0) return;
    busySlides.add(id);
    _changed();
    try {
      final s = await api.planSlide(prompt: draft.prompt, plan: draft.slides, at: i, topic: draft.slides[i].title);
      _replace(id, (old) => old.copyWith(title: s.title, content: s.content, direction: s.direction));
    } finally {
      busySlides.remove(id);
      _changed();
    }
  }

  void _replace(String id, GuidedSlide Function(GuidedSlide) f) =>
      _set(draft.copyWith(slides: [for (final s in draft.slides) s.id == id ? f(s) : s]));

  void updateSlide(String id, GuidedSlide Function(GuidedSlide) f) => _replace(id, f);

  void toggleHidden(String id) => _replace(id, (s) => s.copyWith(hidden: !s.hidden));

  void removeSlide(String id) => _set(draft.copyWith(slides: [for (final s in draft.slides) if (s.id != id) s]));

  /// Moves the slide at [from] to [to] (the index once it's taken out).
  void reorder(int from, int to) {
    final list = [...draft.slides];
    list.insert(to, list.removeAt(from));
    _set(draft.copyWith(slides: list));
  }

  /// From the plan to the script: a script and a transition for every slide
  /// in the deck (hidden ones keep what they had).
  Future<void> writeScripts({bool advance = true}) async {
    final shown = draft.shown;
    if (shown.isEmpty) throw const GuidedSlidesException('Add a slide first.');
    if (shown.any((s) => s.title.trim().isEmpty)) throw const GuidedSlidesException('Give every slide a title first.');
    final out = await _run('scripts', () => api.scripts(prompt: draft.prompt, slides: shown, tone: draft.tone));
    final byId = {for (var i = 0; i < shown.length && i < out.length; i++) shown[i].id: out[i]};
    _set(draft.copyWith(
      slides: [
        for (final s in draft.slides)
          if (byId[s.id] case final w?) s.copyWith(script: w.script, transition: w.transition) else s,
      ],
      step: advance ? SlidesStep.scripts : null,
    ));
  }

  /// One slide's script again: a fresh take, 'shorter' or 'longer'.
  Future<void> rewriteScript(String id, {String length = ''}) async {
    final shown = draft.shown;
    final i = shown.indexWhere((s) => s.id == id);
    if (i < 0) return;
    busySlides.add(id);
    _changed();
    try {
      final out = await api.scripts(prompt: draft.prompt, slides: shown, tone: draft.tone, only: i, length: length);
      if (out.isNotEmpty) _replace(id, (s) => s.copyWith(script: out.first.script));
    } finally {
      busySlides.remove(id);
      _changed();
    }
  }

  void transitionForAll(String t) => _set(draft.copyWith(slides: [for (final s in draft.slides) s.copyWith(transition: t)]));

  /// OctoSlides takes requests of up to 20,000 characters.
  static const maxRequest = 19500;

  /// From the script to making the deck.
  void make() {
    final shown = draft.shown;
    if (shown.isEmpty) throw const GuidedSlidesException('Add a slide first.');
    if (shown.any((s) => s.script.trim().isEmpty)) throw const GuidedSlidesException('Every slide needs a script. Write the missing ones first.');
    if (deckRequest(draft).length > maxRequest) {
      throw const GuidedSlidesException('The scripts are too long for one deck. Shorten a few, or hide a slide.');
    }
    _set(draft.copyWith(step: SlidesStep.generation, clearDeck: true));
  }

  /// The deck OctoSlides started for this plan.
  void madeDeck(String id) => _set(draft.copyWith(deckId: id));

  /// Done with this deck: the next guided deck starts fresh.
  Future<void> startOver() async {
    draft = const SlidesDraft();
    _changed();
    await store.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
