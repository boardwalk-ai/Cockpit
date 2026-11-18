import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models.dart';
import '../data/octo_slides_repository.dart';
import '../data/slide_themes.dart';
import '../octo_slides_api.dart';

/// One thing in the chat.
sealed class ChatEntry {
  ChatEntry(this.key, {required this.animate});

  final String key;

  /// False for what was already there when the chat opened (no entrance).
  final bool animate;
}

class UserEntry extends ChatEntry {
  UserEntry(super.key, this.text, {this.attachments = const [], required super.animate});
  final String text;
  final List<Attachment> attachments;
}

class DesignerEntry extends ChatEntry {
  DesignerEntry(super.key, this.text, {required super.animate});
  final String text;
}

class QuestionEntry extends ChatEntry {
  QuestionEntry(super.key, this.question, this.kind, this.suggestions, {required super.animate});
  final String question;
  final QuestionKind kind;
  final List<String> suggestions;

  /// The user's answer once given.
  String? answer;
}

enum StepStatus { running, done, failed }

class WorkStep {
  WorkStep(this.id, this.label);
  final String id;
  String label;
  StepStatus status = StepStatus.running;
}

/// One turn's work: its steps and the slides as they arrive.
class WorkEntry extends ChatEntry {
  WorkEntry(super.key, {required super.animate});

  final steps = <WorkStep>[];
  var outline = <String>[];
  var ready = <int>{};
  var version = 0;
  var done = false;
  var expanded = false;

  /// Slides the strip shows: the plan, or what has arrived.
  int get slideCount => outline.isNotEmpty ? outline.length : (ready.isEmpty ? 0 : ready.reduce((a, b) => a > b ? a : b));
}

class FileEntry extends ChatEntry {
  FileEntry(super.key, this.version, this.bytes, this.slideCount, {required super.animate});
  final int version;
  final int bytes;
  final int slideCount;
}

class NoticeEntry extends ChatEntry {
  NoticeEntry(super.key, this.text, {this.error = false, required super.animate});
  final String text;
  final bool error;
}

/// A deck's chat: sends what the user says, and turns the designer's events
/// into [entries].
class ChatController extends ChangeNotifier {
  ChatController(this.repository, {String? deckId}) {
    if (deckId != null) open(deckId);
  }

  final OctoSlidesRepository repository;

  String? deckId;
  String title = 'New deck';
  SlideTheme? theme;
  final entries = <ChatEntry>[];
  var running = false;
  var starting = false;
  QuestionEntry? openQuestion;

  /// The latest saved deck (version, size), once there is one.
  int? fileVersion;
  int fileBytes = 0;
  int slideCount = 0;

  StreamSubscription<RunEvent>? _sub;
  WorkEntry? _work;
  var _live = false;
  var _seq = 0;
  var _disposed = false;

  bool get isEmpty => deckId == null && entries.isEmpty;

  String _key(String kind) => '$kind-${_seq++}';

  Future<void> open(String id) async {
    deckId = id;
    _live = false;
    _listen(id);
    // what replays at once is history; what comes after is news
    Timer(const Duration(milliseconds: 250), () => _live = true);
    title = await repository.title(id);
    final name = await repository.themeName(id);
    if (name != null) theme = SlideTheme.byName(name);
    _notify();
  }

  void _listen(String id) {
    _sub?.cancel();
    _sub = repository.events(id).listen(_on, onError: (Object e) {
      entries.add(NoticeEntry(_key('n'), 'Could not load this deck. Check your connection and try again.', error: true, animate: true));
      _notify();
    });
  }

  /// The user's message: answers an open question, starts the deck, adds a
  /// note while the designer works, or asks for a change.
  Future<void> send(String text, {List<Attachment> attachments = const []}) async {
    final t = text.trim();
    if (t.isEmpty && attachments.isEmpty) return;
    final q = openQuestion;
    if (q != null) return answer(q, t);
    entries.add(UserEntry(_key('u'), t, attachments: attachments, animate: true));
    _live = true;
    _notify();
    final id = deckId;
    if (id == null) {
      starting = true;
      running = true;
      _notify();
      try {
        final newId = await repository.start(t, attachments);
        deckId = newId;
        title = await repository.title(newId);
        _listen(newId);
      } catch (_) {
        running = false;
        entries.add(NoticeEntry(_key('n'), 'Could not start the deck. Check your connection and try again.', error: true, animate: true));
      } finally {
        starting = false;
        _notify();
      }
      return;
    }
    await _try(() => repository.send(id, t));
  }

  /// Runs a request; a refusal (busy on the web, offline) becomes a notice.
  Future<void> _try(Future<void> Function() request) async {
    try {
      await request();
    } catch (e) {
      final text = e is OctoSlidesApiException ? e.body : 'Could not reach OctoSlides. Check your connection and try again.';
      entries.add(NoticeEntry(_key('n'), text, error: true, animate: true));
      _notify();
    }
  }

  Future<void> answer(QuestionEntry q, String text) async {
    if (q.answer != null || deckId == null) return;
    q.answer = text;
    if (q.kind == QuestionKind.colorTheme) theme = SlideTheme.byName(text) ?? theme;
    openQuestion = null;
    _notify();
    await _try(() => repository.answer(deckId!, text));
  }

  Future<void> stop() async {
    final id = deckId;
    if (id != null && running) await _try(() => repository.stop(id));
  }

  void toggleWork(WorkEntry w) {
    w.expanded = !w.expanded;
    _notify();
  }

  WorkEntry _ensureWork() {
    final current = _work;
    if (current != null) return current;
    final w = WorkEntry(_key('w'), animate: _live);
    entries.add(w);
    return _work = w;
  }

  void _on(RunEvent e) {
    switch (e) {
      case TurnStarted(:final text):
        running = true;
        _work = null;
        final last = entries.whereType<UserEntry>().lastOrNull;
        // the message the user just sent comes back as the turn's start
        if (last == null || last.text != text || entries.last is! UserEntry) {
          entries.add(UserEntry(_key('u'), text, animate: _live));
        }
      case StatusEvent():
        break;
      case ToolStarted(:final id, :final summary):
        _ensureWork().steps.add(WorkStep(id, summary));
      case ToolFinished(:final id, :final ok, :final summary):
        final step = _work?.steps.where((s) => s.id == id).lastOrNull;
        if (step != null) {
          step.status = ok ? StepStatus.done : StepStatus.failed;
          if (summary.isNotEmpty) step.label = summary;
        }
      case OutlineEvent(:final titles):
        _ensureWork().outline = titles;
      case SlidesRendered(:final slides, :final version):
        final w = _ensureWork();
        w.ready = slides.toSet();
        w.version = version;
        slideCount = slides.length > slideCount ? slides.length : slideCount;
      case AskUser(:final question, :final kind, :final suggestions):
        final q = QuestionEntry(_key('q'), question, kind, suggestions, animate: _live);
        entries.add(q);
        openQuestion = q;
        _work = null;
      case Answered(:final text):
        final q = entries.whereType<QuestionEntry>().where((q) => q.answer == null || q.answer == text).lastOrNull;
        if (q != null) {
          q.answer ??= text;
          if (q.kind == QuestionKind.colorTheme) theme = SlideTheme.byName(text) ?? theme;
        }
        if (openQuestion == q) openQuestion = null;
      case Steered(:final text):
        _ensureWork().steps.add(WorkStep(_key('s'), 'Folding in: $text')..status = StepStatus.done);
      case DeckReady(:final bytes, :final version):
        fileVersion = version;
        fileBytes = bytes;
      case Completed(:final summary):
        _endTurn();
        if (summary.isNotEmpty) entries.add(DesignerEntry(_key('d'), summary, animate: _live));
        if (fileVersion != null) {
          entries.add(FileEntry(_key('f'), fileVersion!, fileBytes, slideCount, animate: _live));
        }
      case Stopped(:final message):
        _endTurn();
        entries.add(NoticeEntry(_key('n'), message, animate: _live));
      case RunFailed(:final message):
        _endTurn();
        entries.add(NoticeEntry(_key('n'), message.isEmpty ? 'Something went wrong. Try again.' : message, error: true, animate: _live));
    }
    _notify();
  }

  void _endTurn() {
    running = false;
    openQuestion = null;
    final w = _work;
    if (w != null) {
      w.done = true;
      w.expanded = false;
      for (final s in w.steps) {
        if (s.status == StepStatus.running) s.status = StepStatus.done;
      }
    }
    _work = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }
}
