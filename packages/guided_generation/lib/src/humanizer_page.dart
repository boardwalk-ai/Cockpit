import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'draft_store.dart';
import 'editor_page.dart';
import 'generation_models.dart';
import 'host.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

const _purple = Color(0xFFA855F7);
const _purpleDeep = Color(0xFF6B21A8);
const _amber = Color(0xFFEAB308);

/// Step 7: Humanizer, the web's, with StealthGPT as its one engine: the
/// disclaimer to accept, StealthGPT's settings, and the essay to tidy and
/// humanize. Credits are taken once the rewrite comes back.
class GuidedHumanizerPage extends ConsumerStatefulWidget {
  const GuidedHumanizerPage({super.key, this.resume = false});

  /// Opened from Continue: go on to Editor when the draft is already there.
  final bool resume;

  @override
  ConsumerState<GuidedHumanizerPage> createState() => _GuidedHumanizerPageState();
}

class _GuidedHumanizerPageState extends ConsumerState<GuidedHumanizerPage> with TickerProviderStateMixin {
  GuidedDraft? _draft;
  bool _loaded = false;
  bool _accepted = false;
  StealthSettings _settings = const StealthSettings();
  bool _humanizing = false;
  String? _error;
  String? _note;
  Timer? _noteTimer;
  Timer? _saveTimer;

  /// A rewrite whose credits couldn't be taken yet; trying again charges
  /// it rather than humanizing twice.
  ({String before, String after, String key})? _pending;

  /// Left while StealthGPT was working: whatever comes back is dropped.
  bool _abandoned = false;

  final _text = TextEditingController();
  final _textFocus = FocusNode();
  final _disclaimerKey = GlobalKey();
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  late final _nudge = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  int get _selectedWords => _draft?.config?.wordCount ?? countWords(_text.text);

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      _text.text = d?.essay?.essay ?? '';
      setState(() {
        _draft = d;
        _loaded = true;
        // Coming back to a step already passed: its terms were accepted.
        _accepted = (d?.step.index ?? 0) >= GuidedStep.editor.index;
      });
      if (widget.resume && (d?.step.index ?? 0) >= GuidedStep.editor.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openEditor();
        });
      }
    });
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 460),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedEditorPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(t), child: child),
          );
        },
      ),
    );
    // Back from step 8: the editor's text is the essay's now.
    final d = await ref.read(draftStoreProvider).load();
    if (!mounted || d == null) return;
    setState(() => _draft = d);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _abandoned = true;
    _noteTimer?.cancel();
    _saveTimer?.cancel();
    _pulse.dispose();
    _nudge.dispose();
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  // ── Text ───────────────────────────────────────────────────────────────

  /// Edits are kept as they're typed (shortly after the last key).
  void _onEdit(String _) {
    setState(() {});
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _saveText);
  }

  Future<void> _saveText() async {
    final d = _draft;
    final essay = d?.essay;
    if (d == null || essay == null || essay.essay == _text.text) return;
    // New text: the Editor lays it out afresh (its document follows the essay).
    final saved = d.copyWith(essay: essay.withText(_text.text), clearDocument: true);
    _draft = saved;
    await ref.read(draftStoreProvider).save(saved);
  }

  void _flashNote(String text) {
    _noteTimer?.cancel();
    setState(() => _note = text);
    _noteTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _note = null);
    });
  }

  void _selectAll() {
    HapticFeedback.selectionClick();
    _textFocus.requestFocus();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    _flashNote('All text selected.');
  }

  Future<void> _copy() async {
    if (_text.text.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _text.text));
    HapticFeedback.lightImpact();
    _flashNote('Essay copied to clipboard.');
  }

  // ── Humanize ───────────────────────────────────────────────────────────

  Future<void> _humanize() async {
    if (_humanizing) return;
    final before = _text.text;
    if (before.trim().isEmpty) {
      HapticFeedback.heavyImpact();
      setState(() => _error = 'There is no text to humanize.');
      return;
    }
    if (_pending != null) {
      await _charge();
      return;
    }
    final have = ref.read(guidedHostProvider).account.value?.credits;
    final cost = octoCharge(wordsHumanized: _selectedWords);
    if (have != null && have < cost) {
      HapticFeedback.heavyImpact();
      setState(() => _error = 'Humanizing costs ${ggThousands(cost)} OctoCredits, but you only have ${ggThousands(have)}.');
      return;
    }
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    setState(() {
      _humanizing = true;
      _error = null;
    });
    try {
      final after = await ref.read(guidedApiProvider).humanize(before, _settings);
      if (_abandoned || !mounted) return;
      _pending = (before: before, after: after, key: 'guided:${DateTime.now().microsecondsSinceEpoch}:humanizer:$_selectedWords');
      await _charge();
    } on GuidedApiException catch (e) {
      if (_abandoned || !mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _humanizing = false;
        _error = e.message;
      });
    }
  }

  Future<void> _charge() async {
    final p = _pending;
    final d = _draft;
    if (p == null || d == null) return;
    setState(() {
      _humanizing = true;
      _error = null;
    });
    try {
      await ref.read(guidedApiProvider).charge(creditType: 'humanizer', amount: creditsFromWords(_selectedWords), key: p.key);
    } on GuidedApiException catch (e) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _humanizing = false;
        _error = '${e.message} Your humanized text is kept; try again to finish.';
      });
      return;
    }
    final essay = (d.essay ?? GuidedEssay(essay: p.before, bibliography: '', words: _selectedWords)).humanizedFrom(p.before, p.after);
    // New text: the Editor lays it out afresh (its document follows the essay).
    final saved = d.copyWith(essay: essay, clearDocument: true);
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    _pending = null;
    _text.text = p.after;
    HapticFeedback.mediumImpact();
    setState(() {
      _draft = saved;
      _humanizing = false;
    });
    _flashNote('Humanized: ${ggThousands(essay.humanizeBeforeWordCount ?? 0)} → ${ggThousands(essay.humanizeAfterWordCount ?? 0)} words.');
  }

  // ── Leaving ────────────────────────────────────────────────────────────

  Future<void> _toEditor() async {
    if (!_accepted) {
      HapticFeedback.heavyImpact();
      setState(() => _error = 'Accept the disclaimer to continue.');
      final at = _disclaimerKey.currentContext;
      if (at != null) {
        await Scrollable.ensureVisible(at, duration: ggMotion(context, const Duration(milliseconds: 380)), curve: Curves.easeOutCubic, alignment: .1);
      }
      if (mounted && MediaQuery.maybeDisableAnimationsOf(context) != true) _nudge.forward(from: 0);
      return;
    }
    _saveTimer?.cancel();
    await _saveText();
    final d = _draft;
    if (d == null || !mounted) return;
    final saved = d.copyWith(step: d.step.index > GuidedStep.editor.index ? d.step : GuidedStep.editor);
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _draft = saved;
      _error = null;
    });
    await _openEditor();
  }

  Future<void> _leave() async {
    final stop = await ggConfirm(
      context,
      title: 'Stop waiting for StealthGPT?',
      body: 'Your essay stays as it is, and no OctoCredits will be taken.',
      yes: 'Keep waiting',
      no: 'Leave',
      icon: Icons.hourglass_top_rounded,
    );
    if (stop || !mounted) return;
    _abandoned = true;
    _saveTimer?.cancel();
    await _saveText();
    if (mounted) Navigator.of(context).pop();
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return PopScope(
      canPop: !_humanizing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _saveTimer?.cancel();
          _saveText();
        } else {
          _leave();
        }
      },
      child: Theme(
        data: ggTheme(Theme.of(context).brightness),
        child: Builder(builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return ValueListenableBuilder<GuidedAccount?>(
            valueListenable: host.account,
            builder: (context, account, _) => Scaffold(
              backgroundColor: scheme.surface,
              drawer: host.menu?.call(context),
              body: Stack(
                children: [
                  SafeArea(
                    child: Column(
                      children: [
                        GgTopBar(account: account, hasMenu: host.menu != null, title: 'Humanizer', step: 7),
                        Expanded(
                          child: !_loaded
                              ? const Center(child: CircularProgressIndicator())
                              : ListView(
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                  children: [
                                    _hero(context),
                                    const SizedBox(height: 18),
                                    _disclaimer(context),
                                    const SizedBox(height: 12),
                                    _stealth(context),
                                    _essay(context),
                                  ],
                                ),
                        ),
                        _bottom(context),
                      ],
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !_humanizing,
                      child: AnimatedSwitcher(
                        duration: ggMotion(context, const Duration(milliseconds: 280)),
                        child: _humanizing ? _overlay(context) : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _hero(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          const Icon(Icons.beach_access_rounded, size: 34, color: GgTokens.red),
          const SizedBox(height: 6),
          Text('Humanizer umbrella', style: theme.textTheme.headlineSmall?.copyWith(color: GgTokens.red)),
          const SizedBox(height: 2),
          Text(
            'Make your essay read in a natural human voice',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _disclaimer(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      key: _disclaimerKey,
      animation: _nudge,
      builder: (_, child) {
        // A short shake when Go to editor is tried before accepting.
        final t = _nudge.value;
        final dx = t == 0 || t == 1 ? 0.0 : 8 * (1 - t) * (((t * 6).floor().isEven) ? 1 : -1);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 260)),
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _accepted ? GgTokens.red.withValues(alpha: .45) : Colors.transparent, width: 1.4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: GgTokens.red, shape: BoxShape.circle),
                  child: const Icon(Icons.priority_high_rounded, size: 15, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Text('Important disclaimer', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'By using this AI humanizer, you acknowledge that the generated content is for educational purposes only. '
              "Please ensure compliance with your institution's academic integrity policies.",
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
            ),
            const SizedBox(height: 6),
            Divider(color: scheme.outlineVariant.withValues(alpha: .4)),
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(child: Text('I understand and accept these terms', style: theme.textTheme.titleSmall)),
                  Switch(
                    value: _accepted,
                    activeTrackColor: GgTokens.red,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _accepted = v;
                        if (v && _error == 'Accept the disclaimer to continue.') _error = null;
                      });
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stealth(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget choices(String label, List<String> options, String value, void Function(String) pick) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final o in options)
                    _Choice(
                      label: o,
                      semantics: '$label: $o',
                      selected: o == value,
                      onTap: () {
                        if (o == value) return;
                        HapticFeedback.selectionClick();
                        pick(o);
                      },
                    ),
                ],
              ),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _purple, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 9, height: 9, decoration: const BoxDecoration(color: _purple, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text('StealthGPT settings', style: theme.textTheme.titleMedium),
            ],
          ),
          choices('Education level', StealthSettings.educationLevels, _settings.educationLevel,
              (v) => setState(() => _settings = _settings.copyWith(educationLevel: v))),
          choices('Strength', StealthSettings.strengths, _settings.strength, (v) => setState(() => _settings = _settings.copyWith(strength: v))),
          choices('Detector', StealthSettings.detectors, _settings.detector, (v) => setState(() => _settings = _settings.copyWith(detector: v))),
          const SizedBox(height: 4),
          MergeSemantics(
            child: Row(
              children: [
                Expanded(child: Text('Rephrase', style: theme.textTheme.titleSmall)),
                Switch(
                  value: _settings.rephrase,
                  activeTrackColor: _purple,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _settings = _settings.copyWith(rephrase: v));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _essay(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = countWords(_text.text);
    final essay = _draft?.essay;
    final motion = ggMotion(context, const Duration(milliseconds: 220));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GgSection(
          title: 'Essay content',
          caption: 'Edit and refine before you humanize',
          trailing: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AnimatedSwitcher(
                duration: motion,
                child: Text(ggThousands(words), key: ValueKey(words), style: theme.textTheme.titleLarge),
              ),
              Text('words', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        if (essay?.humanized ?? false)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: GgTag(
                icon: Icons.auto_fix_high_rounded,
                label: 'Humanized · ${ggThousands(essay!.humanizeBeforeWordCount ?? 0)} → ${ggThousands(essay.humanizeAfterWordCount ?? 0)} words',
              ),
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(color: _amber.withValues(alpha: .12), borderRadius: BorderRadius.circular(16)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_rounded, size: 18, color: _amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Essay content generated by AI may contain unwanted metacommentary texts. Please edit and remove these lines before you humanize, '
                  'to get the best quality humanizing experience',
                  style: theme.textTheme.bodySmall?.copyWith(color: _amber, height: 1.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        AnimatedBuilder(
          animation: _textFocus,
          builder: (_, child) => AnimatedContainer(
            duration: motion,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _textFocus.hasFocus ? _purple.withValues(alpha: .55) : scheme.outlineVariant.withValues(alpha: .4)),
              boxShadow: [BoxShadow(color: _purple.withValues(alpha: _textFocus.hasFocus ? .22 : .12), blurRadius: 26)],
            ),
            child: child,
          ),
          child: TextField(
            controller: _text,
            focusNode: _textFocus,
            maxLines: null,
            minLines: 12,
            onChanged: _onEdit,
            style: theme.textTheme.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .9), height: 1.75),
            cursorColor: _purple,
            decoration: InputDecoration.collapsed(hintText: 'Your essay', hintStyle: TextStyle(color: Colors.white.withValues(alpha: .35))),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            GgPill(icon: Icons.select_all_rounded, label: 'Select all', onTap: _selectAll),
            const SizedBox(width: 6),
            GgPill(icon: Icons.copy_rounded, label: 'Copy', onTap: _copy),
          ],
        ),
        const SizedBox(height: 14),
        _HumanizeButton(cost: octoCharge(wordsHumanized: _selectedWords), retry: _pending != null, onTap: _humanize),
      ],
    );
  }

  Widget _overlay(BuildContext context) {
    final theme = Theme.of(context);
    return BackdropFilter(
      key: const ValueKey('overlay'),
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: ColoredBox(
        color: const Color(0xD1040406),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 30, 24, 24),
              decoration: BoxDecoration(
                color: const Color(0xF5141418),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: Colors.white.withValues(alpha: .1)),
              ),
              child: Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 64,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.square(
                            dimension: 56,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: _purple,
                              backgroundColor: Colors.white.withValues(alpha: .1),
                            ),
                          ),
                          const Icon(Icons.auto_fix_high_rounded, color: Colors.white70, size: 22),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'StealthGPT is refining your draft',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Reworking sentence flow, smoothing phrasing, and pushing the essay toward a more natural human voice.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: .6), height: 1.5),
                    ),
                    const SizedBox(height: 22),
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, _) => Container(
                        height: 10,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(99), border: Border.all(color: Colors.white.withValues(alpha: .1))),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: .3 + .4 * Curves.easeInOut.transform(_pulse.value),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(99),
                              gradient: const LinearGradient(colors: [_purple, Colors.white, GgTokens.red]),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedBuilder(
                          animation: _pulse,
                          builder: (_, _) => Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: _purple.withValues(alpha: .4 + .6 * _pulse.value), shape: BoxShape.circle),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('Processing', style: theme.textTheme.labelMedium?.copyWith(color: Colors.white.withValues(alpha: .4), letterSpacing: 2)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottom(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notice = _error ?? _note;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)))),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            child: notice == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GgNotice(
                      key: ValueKey(notice),
                      text: notice,
                      error: _error != null,
                      icon: _error != null ? null : Icons.check_circle_outline_rounded,
                    ),
                  ),
          ),
          Row(
            children: [
              GgCircle(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                size: 52,
                background: scheme.surfaceContainerHigh,
                foreground: scheme.onSurface,
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(context).maybePop();
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GgPrimaryButton(label: 'Go to editor', icon: Icons.arrow_forward_rounded, muted: !_accepted, onPressed: _toEditor),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A StealthGPT setting, as a pill.
class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.semantics, required this.selected, required this.onTap});
  final String label, semantics;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? const Color(0xFFF3E8FF) : scheme.onSurface;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: semantics,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 200)),
        curve: Curves.easeOutCubic,
        height: 34,
        decoration: BoxDecoration(
          color: selected ? _purple.withValues(alpha: .32) : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: selected ? _purple : Colors.transparent),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSize(
                    duration: ggSizeMotion(context, const Duration(milliseconds: 200)),
                    child: selected
                        ? Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.check_rounded, size: 15, color: fg))
                        : const SizedBox.shrink(),
                  ),
                  Text(label, style: theme.textTheme.labelLarge?.copyWith(color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's purple Humanize button, with its cost under the label.
class _HumanizeButton extends StatelessWidget {
  const _HumanizeButton({required this.cost, required this.retry, required this.onTap});
  final int cost;
  final bool retry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = retry ? 'Finish humanizing' : 'Humanize essay';
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(99),
          gradient: const LinearGradient(colors: [Color(0xFF9333EA), _purpleDeep]),
          boxShadow: [BoxShadow(color: _purple.withValues(alpha: .3), blurRadius: 20, offset: const Offset(0, 6))],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Column(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.auto_awesome_rounded, size: 18, color: Colors.white),
                      const SizedBox(width: 8),
                      Text(label, style: theme.textTheme.titleSmall?.copyWith(color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    retry ? 'Your text is humanized; only the OctoCredits are left' : 'Costs ~${ggThousands(cost)} OctoCredits',
                    style: theme.textTheme.labelSmall?.copyWith(color: Colors.white.withValues(alpha: .8)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
