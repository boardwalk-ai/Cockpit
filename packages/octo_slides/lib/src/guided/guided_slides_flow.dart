import 'package:flutter/material.dart';

import '../data/octo_slides_repository.dart';
import '../presentation/chat_screen.dart' show DeckFileAction;
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'guided_slides_api.dart';
import 'guided_slides_controller.dart';
import 'guided_slides_models.dart';
import 'slide_generation_page.dart';
import 'slide_plan_page.dart';
import 'slide_scripts_page.dart';
import 'slides_chrome.dart';
import 'slides_start_page.dart';

/// Guided slides: what it's about → the slide plan → script and
/// transitions → the deck. One page per step, picking up where the user left.
class GuidedSlidesFlow extends StatefulWidget {
  const GuidedSlidesFlow({super.key, required this.api, required this.repository, required this.onClose, this.onOpenDeck, this.onFile, this.store, this.chrome = SlidesChrome.none});

  final GuidedSlidesApi api;
  final OctoSlidesRepository repository;
  final VoidCallback onClose;
  final ValueChanged<String>? onOpenDeck;
  final DeckFileAction? onFile;
  final SlidesDraftStore? store;

  /// The app's menu, credits and account button for the header.
  final SlidesChrome chrome;

  @override
  State<GuidedSlidesFlow> createState() => _GuidedSlidesFlowState();
}

class _GuidedSlidesFlowState extends State<GuidedSlidesFlow> {
  late final _c = GuidedSlidesController(api: widget.api, store: widget.store)..addListener(_changed);
  var _forward = true;
  var _step = SlidesStep.start;

  @override
  void initState() {
    super.initState();
    _c.load();
  }

  void _changed() {
    final step = _c.draft.step;
    setState(() {
      if (step != _step) {
        _forward = step.index > _step.index;
        _step = step;
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _back() {
    if (_c.busy != null) return;
    if (!_c.back()) widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final page = !_c.loaded
        ? const SizedBox.expand(key: ValueKey('loading'))
        : switch (_c.draft.step) {
            SlidesStep.start => SlidesStartPage(key: const ValueKey('start'), controller: _c, onClose: widget.onClose),
            SlidesStep.plan => SlidePlanPage(key: const ValueKey('plan'), controller: _c, onBack: _back),
            SlidesStep.scripts => SlideScriptsPage(key: const ValueKey('scripts'), controller: _c, onBack: _back),
            SlidesStep.generation => SlideGenerationPage(
                key: const ValueKey('make'),
                controller: _c,
                repository: widget.repository,
                onClose: widget.onClose,
                onOpenDeck: widget.onOpenDeck,
                onFile: widget.onFile,
              ),
          };
    return PopScope(
      canPop: _c.draft.step == SlidesStep.start || _c.draft.step == SlidesStep.generation,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: SlidesChromeScope(
        chrome: widget.chrome,
        child: Scaffold(
          drawer: widget.chrome.menu?.call(context),
          onDrawerChanged: (open) {
            if (open) OsHaptics.select();
          },
          body: SafeArea(
          child: AnimatedSwitcher(
            duration: OsMotion.of(context, OsMotion.long2),
            switchInCurve: OsMotion.emphasizedDecelerate,
            switchOutCurve: OsMotion.emphasizedAccelerate,
            transitionBuilder: (child, a) {
              final into = child.key == page.key;
              final dx = (into ? 1 : -1) * (_forward ? 0.08 : -0.08);
              return FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a), child: child),
              );
            },
            child: page,
          ),
        ),
        ),
      ),
    );
  }
}
