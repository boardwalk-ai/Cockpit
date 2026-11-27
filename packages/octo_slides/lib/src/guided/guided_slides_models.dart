import 'package:flutter/material.dart';

/// Where a guided deck is: what it's about, the plan, the script, the deck.
enum SlidesStep { start, plan, scripts, generation }

/// Full deck: the planner plans every slide. Slide by slide: the user adds
/// each slide, and the planner fills it in.
enum DeckMode { full, slideBySlide }

/// The layouts a slide can ask for (the server keeps the same list).
const slideDirections = <({String name, IconData icon})>[
  (name: 'Title', icon: Icons.title_rounded),
  (name: 'Bullets', icon: Icons.format_list_bulleted_rounded),
  (name: 'Big number', icon: Icons.looks_one_outlined),
  (name: 'Image + text', icon: Icons.image_outlined),
  (name: 'Timeline', icon: Icons.timeline_rounded),
  (name: 'Compare', icon: Icons.compare_arrows_rounded),
  (name: 'Chart', icon: Icons.bar_chart_rounded),
  (name: 'Quote', icon: Icons.format_quote_rounded),
];

/// How a slide comes in. Each maps to an OctoSlides motion.json transition.
const slideTransitions = <({String name, IconData icon})>[
  (name: 'Fade', icon: Icons.gradient_rounded),
  (name: 'Push', icon: Icons.keyboard_double_arrow_left_rounded),
  (name: 'Wipe', icon: Icons.east_rounded),
  (name: 'Cover', icon: Icons.north_rounded),
  (name: 'Zoom', icon: Icons.zoom_in_rounded),
  (name: 'Dissolve', icon: Icons.blur_on_rounded),
  (name: 'Morph', icon: Icons.auto_awesome_motion_rounded),
  (name: 'None', icon: Icons.crop_square_rounded),
];

const scriptTones = ['Friendly', 'Formal', 'Energetic'];

/// Most a deck can have (the server's limit too).
const maxSlides = 20;

var _made = 0;

/// Unique on this phone, even for slides made in the same microsecond.
String _id() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${(_made++).toRadixString(36)}';

class GuidedSlide {
  GuidedSlide({String? id, this.title = '', this.content = '', this.direction = 'Bullets', this.hidden = false, this.script = '', this.transition = 'Fade'})
      : id = id ?? _id();

  final String id;
  final String title, content, direction, script, transition;

  /// Left out of the deck, but kept in the plan.
  final bool hidden;

  GuidedSlide copyWith({String? title, String? content, String? direction, bool? hidden, String? script, String? transition}) => GuidedSlide(
        id: id,
        title: title ?? this.title,
        content: content ?? this.content,
        direction: direction ?? this.direction,
        hidden: hidden ?? this.hidden,
        script: script ?? this.script,
        transition: transition ?? this.transition,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'direction': direction,
        if (hidden) 'hidden': true,
        if (script.isNotEmpty) 'script': script,
        'transition': transition,
      };

  /// What the planner sees of it.
  Map<String, dynamic> toPlan() => {'title': title, 'content': content, 'direction': direction};

  factory GuidedSlide.fromJson(Map<String, dynamic> j) => GuidedSlide(
        id: j['id'] as String?,
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
        direction: j['direction'] as String? ?? 'Bullets',
        hidden: j['hidden'] == true,
        script: j['script'] as String? ?? '',
        transition: j['transition'] as String? ?? 'Fade',
      );
}

class SlidesDraft {
  const SlidesDraft({
    this.prompt = '',
    this.mode = DeckMode.full,
    this.count = 8,
    this.theme = 'Midnight Citrus',
    this.tone = 'Friendly',
    this.slides = const [],
    this.step = SlidesStep.start,
    this.deckId,
  });

  final String prompt;
  final DeckMode mode;

  /// Slides to plan (full deck).
  final int count;

  /// One of the ten OctoSlides themes.
  final String theme;
  final String tone;
  final List<GuidedSlide> slides;
  final SlidesStep step;

  /// The deck OctoSlides is building (or built) from this plan.
  final String? deckId;

  List<GuidedSlide> get shown => [for (final s in slides) if (!s.hidden) s];

  /// A short title for the deck: the request's first line.
  String get title {
    final first = prompt.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => 'New deck');
    return first.length > 60 ? '${first.substring(0, 60).trimRight()}…' : first;
  }

  SlidesDraft copyWith({String? prompt, DeckMode? mode, int? count, String? theme, String? tone, List<GuidedSlide>? slides, SlidesStep? step, String? deckId, bool clearDeck = false}) => SlidesDraft(
        prompt: prompt ?? this.prompt,
        mode: mode ?? this.mode,
        count: count ?? this.count,
        theme: theme ?? this.theme,
        tone: tone ?? this.tone,
        slides: slides ?? this.slides,
        step: step ?? this.step,
        deckId: clearDeck ? null : (deckId ?? this.deckId),
      );

  Map<String, dynamic> toJson() => {
        'v': 1,
        'prompt': prompt,
        'mode': mode.name,
        'count': count,
        'theme': theme,
        'tone': tone,
        'slides': [for (final s in slides) s.toJson()],
        'step': step.name,
        if (deckId != null) 'deckId': deckId,
      };

  factory SlidesDraft.fromJson(Map<String, dynamic> j) => SlidesDraft(
        prompt: j['prompt'] as String? ?? '',
        mode: DeckMode.values.asNameMap()[j['mode']] ?? DeckMode.full,
        count: ((j['count'] as num?)?.toInt() ?? 8).clamp(3, maxSlides),
        theme: j['theme'] as String? ?? 'Midnight Citrus',
        tone: j['tone'] as String? ?? 'Friendly',
        slides: [for (final s in (j['slides'] as List? ?? const [])) GuidedSlide.fromJson((s as Map).cast<String, dynamic>())],
        step: SlidesStep.values.asNameMap()[j['step']] ?? SlidesStep.start,
        deckId: j['deckId'] as String?,
      );
}

/// Spoken seconds for a script, at an easy talking pace.
int spokenSeconds(String script) {
  final words = script.trim().isEmpty ? 0 : script.trim().split(RegExp(r'\s+')).length;
  return words == 0 ? 0 : (words / 2.4).round().clamp(5, 600);
}

String spokenLength(int seconds) {
  if (seconds < 60) return '$seconds s';
  final m = seconds ~/ 60, s = seconds % 60;
  return s == 0 ? '$m min' : '$m min $s s';
}

/// About a minute a slide is a fair guess before there's a script.
String plannedLength(int slides) => slides <= 1 ? 'about a minute' : 'about $slides minutes';

/// The request OctoSlides builds the deck from: the approved plan, slide by
/// slide, with the count and theme stated so the designer doesn't ask, the
/// scripts as speaker notes, and the transitions for motion.json.
String deckRequest(SlidesDraft d) {
  final slides = d.shown;
  final b = StringBuffer()
    ..writeln(d.title)
    ..writeln()
    ..writeln(d.prompt.trim())
    ..writeln()
    ..writeln('Make exactly ${slides.length} slides in the "${d.theme}" theme.')
    ..writeln('I have already planned and approved every slide below. Do not ask me about the slide count or the theme. '
        'Keep the slides, their order and their titles exactly as planned (call outline_deck with these titles); design each one in the layout I asked for.')
    ..writeln('Put each slide\'s script in its speaker notes word for word (slide.addNotes), with any photo credits or sources after it.')
    ..writeln('Write motion.json with the transition I chose for each slide (the first slide\'s is how the deck opens). '
        'For Morph, give the elements that carry over between the two slides the same objectName starting with "!!". None means no transition.');
  for (var i = 0; i < slides.length; i++) {
    final s = slides[i];
    b
      ..writeln()
      ..writeln('Slide ${i + 1}: ${s.title.trim()}')
      ..writeln('Layout: ${s.direction}')
      ..writeln('Content: ${s.content.trim()}')
      ..writeln('Transition: ${s.transition}');
    if (s.script.trim().isNotEmpty) b.writeln('Script: ${s.script.trim()}');
  }
  return b.toString().trim();
}
