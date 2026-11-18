import 'dart:typed_data';

/// What the designer's run reports, one event at a time. Mirrors the events
/// of OctoSlides on the web, so the API and the demo speak the same language.
sealed class RunEvent {
  const RunEvent();

  /// An event from the API's JSON (`type` plus fields). Unknown types are
  /// null, so a newer server never breaks an older app.
  static RunEvent? fromJson(Map<String, dynamic> j) {
    String s(String k) => (j[k] ?? '').toString();
    switch (j['type']) {
      case 'turn_started':
        return TurnStarted(s('text'));
      case 'status':
        return StatusEvent(s('text'));
      case 'tool_started':
        return ToolStarted(s('id'), s('name'), s('summary'));
      case 'tool_finished':
        return ToolFinished(s('id'), s('name'), j['ok'] == true, s('summary'));
      case 'outline':
        return OutlineEvent([for (final x in (j['slides'] as List? ?? [])) (x as Map)['title'].toString()]);
      case 'slides_rendered':
        return SlidesRendered([for (final n in (j['slides'] as List? ?? [])) (n as num).toInt()], (j['version'] as num?)?.toInt() ?? 0);
      case 'deck_ready':
        return DeckReady((j['bytes'] as num?)?.toInt() ?? 0, (j['version'] as num?)?.toInt() ?? 0);
      case 'ask_user':
        return AskUser(
          s('question'),
          switch (j['kind']) { 'slide_count' => QuestionKind.slideCount, 'color_theme' => QuestionKind.colorTheme, _ => QuestionKind.other },
          [for (final x in (j['suggestions'] as List? ?? [])) x.toString()],
        );
      case 'answered':
        return Answered(s('text'));
      case 'steer':
        return Steered(s('text'), j['applied'] == true);
      case 'stopped':
        return Stopped(s('message'));
      case 'complete':
        return Completed(s('summary'));
      case 'error':
        return RunFailed(s('message'));
    }
    return null;
  }
}

class TurnStarted extends RunEvent {
  const TurnStarted(this.text);
  final String text;
}

class StatusEvent extends RunEvent {
  const StatusEvent(this.text);
  final String text;
}

class ToolStarted extends RunEvent {
  const ToolStarted(this.id, this.name, this.summary);
  final String id, name, summary;
}

class ToolFinished extends RunEvent {
  const ToolFinished(this.id, this.name, this.ok, this.summary);
  final String id, name;
  final bool ok;
  final String summary;
}

class OutlineEvent extends RunEvent {
  const OutlineEvent(this.titles);
  final List<String> titles;
}

class SlidesRendered extends RunEvent {
  const SlidesRendered(this.slides, this.version);
  final List<int> slides;
  final int version;
}

class DeckReady extends RunEvent {
  const DeckReady(this.bytes, this.version);
  final int bytes, version;
}

enum QuestionKind { slideCount, colorTheme, other }

class AskUser extends RunEvent {
  const AskUser(this.question, this.kind, this.suggestions);
  final String question;
  final QuestionKind kind;
  final List<String> suggestions;
}

class Answered extends RunEvent {
  const Answered(this.text);
  final String text;
}

class Steered extends RunEvent {
  const Steered(this.text, this.applied);
  final String text;
  final bool applied;
}

class Stopped extends RunEvent {
  const Stopped(this.message);
  final String message;
}

class Completed extends RunEvent {
  const Completed(this.summary);
  final String summary;
}

class RunFailed extends RunEvent {
  const RunFailed(this.message);
  final String message;
}

enum DeckStatus { designing, waiting, ready, failed }

/// A deck as "Your decks" lists it.
class DeckSummary {
  const DeckSummary({
    required this.id,
    required this.title,
    required this.status,
    required this.updatedAt,
    this.slideCount = 0,
    this.themeName,
    this.progress,
    this.fromWeb = false,
  });

  final String id;
  final String title;
  final DeckStatus status;
  final DateTime updatedAt;
  final int slideCount;
  final String? themeName;

  /// While designing: "Designing slide 4 of 8".
  final String? progress;

  /// Made on octopilotai.app (same account).
  final bool fromWeb;
}

enum AttachmentKind { document, notesPhoto, picture }

/// Something the user gave the designer to build from or to use.
class Attachment {
  const Attachment({required this.name, required this.kind, this.bytes, this.path});

  final String name;
  final AttachmentKind kind;
  final Uint8List? bytes;
  final String? path;
}

/// The finished PowerPoint file.
class DeckFile {
  const DeckFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}
