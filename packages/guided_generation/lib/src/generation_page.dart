import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'draft_store.dart';
import 'generation_models.dart';
import 'host.dart';
import 'library/essay_session.dart';
import 'library/library_api.dart';
import 'models.dart';
import 'preview_page.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Phase { starting, reading, writing, charging, done, failed }

/// Step 5: Generation, the web's: Zuly reads the sources, Lucas writes, and
/// the essay rolls away from the reader as it streams (the web's tilted
/// "credits" crawl). Word credits are taken only once the essay is done.
class GuidedGenerationPage extends ConsumerStatefulWidget {
  const GuidedGenerationPage({super.key, this.resume = false});

  /// Opened from Continue: Preview goes on to later steps already reached.
  final bool resume;

  @override
  ConsumerState<GuidedGenerationPage> createState() => _GuidedGenerationPageState();
}

class _GuidedGenerationPageState extends ConsumerState<GuidedGenerationPage> with TickerProviderStateMixin {
  GuidedDraft? _draft;
  _Phase _phase = _Phase.starting;
  String? _error;
  StreamSubscription<GenerationEvent>? _run;

  /// Which source Zuly is on, 1-based, of how many.
  (int, int)? _reading;

  /// What Lucas has written, and how much of it is on screen; the web lets
  /// it out in steps so it reads as writing, not as chunks.
  String _target = '';
  String _shown = '';
  Timer? _flush;

  /// To Preview once the essay has finished rolling in (the web waits 900ms).
  Timer? _advance;
  int _paragraphs = 0;

  /// The finished essay, kept if charging fails so it isn't written twice.
  EssayDone? _finished;
  late String _chargeKey;

  final _crawl = ScrollController();
  late final _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));
  late final _caret = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));

  int get _words => _draft?.config?.wordCount ?? 1000;
  bool get _busy => _phase == _Phase.starting || _phase == _Phase.reading || _phase == _Phase.writing || _phase == _Phase.charging;

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      setState(() => _draft = d);
      final done = d?.essay;
      if (done != null && d!.step.index >= GuidedStep.preview.index) {
        setState(() {
          _target = _shown = done.essay;
          _phase = _Phase.done;
        });
        _jumpToEnd();
        _advanceWhenSettled();
        return;
      }
      _start();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    for (final c in [_glow, _shimmer, _caret]) {
      if (still) {
        c.stop();
      } else if (!c.isAnimating) {
        c.repeat(reverse: c == _glow);
      }
    }
  }

  @override
  void dispose() {
    _advance?.cancel();
    _run?.cancel();
    _flush?.cancel();
    _crawl.dispose();
    _glow.dispose();
    _shimmer.dispose();
    _caret.dispose();
    super.dispose();
  }

  // ── Running ────────────────────────────────────────────────────────────

  /// Following a server job (it carries on if this page goes away).
  String? _job;

  /// Starts Generation, or picks it up: a job already running or finished
  /// for this essay is followed from its first event; an essay the server
  /// wrote while the app was away is taken as it is; otherwise a new job.
  /// Without a Library row (or a server without jobs), it streams directly.
  Future<void> _start({bool fresh = false}) async {
    final d = _draft;
    final id = d?.documentId;
    if (d != null && id != null) {
      final api = ref.read(guidedApiProvider);
      try {
        final latest = fresh ? null : await api.latestJob(id);
        if (!mounted) return;
        if (latest != null) {
          _follow(api.followJob(latest.id), latest.id);
          return;
        }
        if (!fresh && d.essay == null) {
          final got = await ref.read(libraryApiProvider).get(id);
          final server = draftFromDocument(id, got.essay, got.state);
          if (!mounted) return;
          if ((server.essay?.essay.trim().isNotEmpty ?? false) && server.step.index >= GuidedStep.preview.index) {
            await ref.read(draftStoreProvider).saveHere(server);
            if (!mounted) return;
            setState(() {
              _draft = server;
              _target = _shown = server.essay!.essay;
              _phase = _Phase.done;
            });
            _jumpToEnd();
            _advanceWhenSettled();
            return;
          }
        }
        final have = ref.read(guidedHostProvider).account.value?.credits;
        final cost = octoCharge(wordsGenerated: _words);
        if (have != null && have < cost) {
          _fail('Generating costs ${ggThousands(cost)} OctoCredits, but you only have ${ggThousands(have)}.');
          return;
        }
        final job = await api.startJob(documentId: id, holder: ref.read(essaySessionProvider).holder, request: generationRequest(d));
        if (!mounted) return;
        _follow(api.followJob(job), job);
        return;
      } on GuidedApiException catch (e) {
        // A server without jobs, or no Library row yet: stream directly.
        if (e.message != 'not found' && !e.message.contains('Library first')) {
          _fail(e.message);
          return;
        }
      } on Object {
        // The Library is unreachable: stream directly.
      }
      if (!mounted) return;
    }
    _startDirect();
  }

  void _follow(Stream<GenerationEvent> events, String job) {
    _run?.cancel();
    _flush?.cancel();
    setState(() {
      _job = job;
      _phase = _Phase.starting;
      _error = null;
      _reading = null;
      _target = _shown = '';
      _paragraphs = 0;
      _finished = null;
    });
    _run = events.listen(
      _on,
      onError: (Object e) => _fail(e is GuidedApiException ? e.message : 'The writer stopped before the essay was finished. No OctoCredits were taken.'),
      cancelOnError: true,
    );
  }

  void _startDirect() {
    final d = _draft;
    if (d == null) {
      _fail('Your essay draft is missing. Go back and set it up again.');
      return;
    }
    final have = ref.read(guidedHostProvider).account.value?.credits;
    final cost = octoCharge(wordsGenerated: _words);
    if (have != null && have < cost) {
      _fail('Generating costs ${ggThousands(cost)} OctoCredits, but you only have ${ggThousands(have)}.');
      return;
    }
    _run?.cancel();
    _flush?.cancel();
    _chargeKey = 'guided:${DateTime.now().microsecondsSinceEpoch}:generation:$_words';
    setState(() {
      _phase = _Phase.starting;
      _error = null;
      _reading = null;
      _target = _shown = '';
      _paragraphs = 0;
      _finished = null;
    });
    _run = ref
        .read(guidedApiProvider)
        .generate(generationRequest(d))
        .listen(
          _on,
          onError: (Object e) => _fail(e is GuidedApiException ? e.message : 'The writer stopped before the essay was finished. No OctoCredits were taken.'),
          cancelOnError: true,
        );
  }

  void _on(GenerationEvent e) {
    if (!mounted) return;
    switch (e) {
      case ReadingSource(:final index, :final total):
        setState(() {
          _phase = _Phase.reading;
          _reading = (index + 1, total);
        });
      case SourceRead(:final index, :final content):
        if (content != null) _keepCompacted(index, content);
      case EssayText(:final text):
        if (_phase != _Phase.writing) {
          HapticFeedback.lightImpact();
          setState(() => _phase = _Phase.writing);
        }
        _target += text;
        _queueFlush();
      case EssayDone():
        _finished = e;
        // Show the whole essay, then charge (unless the job already did).
        _target = e.essay;
        _queueFlush();
        if (e.chargeKey != null) _chargeKey = e.chargeKey!;
        _charge(alreadyCharged: e.charged);
    }
  }

  /// Zuly's summary is kept on the source, so trying again doesn't read it twice.
  void _keepCompacted(int index, String content) {
    final d = _draft;
    final c = d?.config;
    if (d == null || c == null) return;
    final writing = sourcesForWriting(c);
    if (index >= writing.length) return;
    final which = writing[index];
    final sources = [
      for (final s in c.sources) identical(s, which) ? s.copyWith({'compactedContent': content}) : s,
    ];
    _draft = d.copyWith(config: c.copyWith(sources: sources));
    ref.read(draftStoreProvider).save(_draft!);
  }

  Future<void> _charge({bool alreadyCharged = false}) async {
    final done = _finished;
    final d = _draft;
    if (done == null || d == null) return;
    setState(() {
      _phase = _Phase.charging;
      _error = null;
    });
    if (!alreadyCharged) {
      try {
        await ref.read(guidedApiProvider).charge(creditType: 'word', amount: creditsFromWords(_words), key: _chargeKey);
      } on GuidedApiException catch (e) {
        _fail(e.message, chargeOnly: true);
        return;
      }
    }
    final saved = d.copyWith(
      essay: GuidedEssay(essay: done.essay, bibliography: done.bibliography, words: _words),
      clearGrade: true,
      clearDocument: true,
      step: d.step.index > GuidedStep.preview.index ? d.step : GuidedStep.preview,
    );
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _draft = saved;
      _phase = _Phase.done;
    });
    _advanceWhenSettled();
  }

  void _advanceWhenSettled() {
    _advance?.cancel();
    _advance = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (_flush != null) return;
      t.cancel();
      _advance = Timer(const Duration(milliseconds: 900), _toPreview);
    });
  }

  void _toPreview() {
    if (!mounted || _phase != _Phase.done) return;
    _advance?.cancel();
    HapticFeedback.selectionClick();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 480),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedPreviewPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
  }

  void _fail(String message, {bool chargeOnly = false}) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    if (!chargeOnly) _finished = null;
    setState(() {
      _phase = _Phase.failed;
      _error = message;
    });
  }

  void _retry() {
    HapticFeedback.selectionClick();
    if (_finished != null) {
      _charge();
    } else {
      _start(fresh: true);
    }
  }

  // ── The typewriter under the crawl ─────────────────────────────────────

  void _queueFlush() {
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      setState(() => _shown = _target);
      _jumpToEnd();
      return;
    }
    _flush ??= Timer.periodic(const Duration(milliseconds: 24), (_) {
      if (!mounted) return;
      if (_shown.length >= _target.length || !_target.startsWith(_shown)) {
        if (!_target.startsWith(_shown)) setState(() => _shown = _target);
        _flush?.cancel();
        _flush = null;
        return;
      }
      final remaining = _target.length - _shown.length;
      final step = remaining > 240
          ? 44
          : remaining > 120
          ? 28
          : remaining > 60
          ? 18
          : remaining > 24
          ? 10
          : 4;
      final next = _target.substring(0, math.min(_target.length, _shown.length + step));
      final paragraphs = '\n\n'.allMatches(next).length;
      if (paragraphs > _paragraphs) {
        _paragraphs = paragraphs;
        HapticFeedback.selectionClick();
      }
      setState(() => _shown = next);
      _jumpToEnd();
    });
  }

  void _jumpToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_crawl.hasClients) _crawl.jumpTo(_crawl.position.maxScrollExtent);
    });
  }

  Future<void> _leave() async {
    if (!_busy) {
      Navigator.of(context).pop();
      return;
    }
    if (_job != null && _phase != _Phase.charging) {
      // The server keeps writing; the essay will be in the Library.
      _run?.cancel();
      _flush?.cancel();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Lucas keeps writing. Your essay will be waiting in your Library.')),
      );
      Navigator.of(context).pop();
      return;
    }
    HapticFeedback.selectionClick();
    final stop = await ggConfirm(
      context,
      title: 'Stop writing?',
      body: _phase == _Phase.charging
          ? 'Your essay is finished and its OctoCredits are being taken. Stay a moment.'
          : 'Lucas will stop, and no OctoCredits will be taken. You can start again from Format.',
      yes: _phase == _Phase.charging ? 'Stay' : 'Stop writing',
      no: _phase == _Phase.charging ? 'Leave anyway' : 'Keep writing',
      icon: Icons.edit_off_outlined,
    );
    if (!mounted) return;
    final leave = _phase == _Phase.charging ? !stop : stop;
    if (!leave) return;
    _run?.cancel();
    _flush?.cancel();
    Navigator.of(context).pop();
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Theme(
        data: ggTheme(Theme.of(context).brightness),
        child: Builder(
          builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            return ValueListenableBuilder<GuidedAccount?>(
              valueListenable: host.account,
              builder: (context, account, _) => Scaffold(
                backgroundColor: scheme.surface,
                drawer: host.menu?.call(context),
                body: SafeArea(
                  child: Column(
                    children: [
                      GgTopBar(account: account, hasMenu: host.menu != null, title: 'Generation', step: 5),
                      _header(context),
                      Expanded(child: _phase == _Phase.failed ? _failure(context) : _crawlView(context)),
                      _bottom(context),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sources = _draft?.config == null ? 0 : sourcesForWriting(_draft!.config!).length;
    final (title, line) = switch (_phase) {
      _Phase.failed => ('Generation failed', 'We ran into a problem while writing your essay.'),
      _Phase.done => ('Generation complete', 'Preparing your preview...'),
      _Phase.charging => ('Generation complete', 'Taking the OctoCredits for your essay...'),
      _Phase.reading => ('Crafting your essay', 'Zuly is reading source ${_reading?.$1 ?? 1} of ${_reading?.$2 ?? sources}'),
      _ => (
        'Crafting your essay',
        sources == 0 ? 'Lucas is writing your essay...' : 'Lucas is analyzing your $sources source${sources == 1 ? '' : 's'} and writing...',
      ),
    };
    final written = countWords(_shown);
    var percent = math.min(((written / math.max(1, _words)) * 100).round(), 99);
    if (_phase == _Phase.done || _phase == _Phase.charging) percent = 100;
    final motion = ggMotion(context, const Duration(milliseconds: 300));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        children: [
          _logo(),
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: motion,
            child: Text(title, key: ValueKey(title), style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 4),
          AnimatedSwitcher(
            duration: motion,
            child: Text(
              line,
              key: ValueKey(line),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (_phase != _Phase.failed) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$percent% complete',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    '${ggThousands(written)} / ${ggThousands(_words)} words',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _progress(context, percent / 100),
          ],
        ],
      ),
    );
  }

  /// The Octopilot logo in a red glow that breathes while it writes.
  Widget _logo() {
    final active = _busy;
    final failed = _phase == _Phase.failed;
    return SizedBox.square(
      dimension: 88,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _glow,
            builder: (_, _) {
              final t = Curves.easeInOut.transform(_glow.value);
              return AnimatedOpacity(
                opacity: active ? 1 : 0,
                duration: ggMotion(context, const Duration(milliseconds: 900)),
                child: Container(
                  width: 70 + 18 * t,
                  height: 70 + 18 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: GgTokens.red.withValues(alpha: .28 + .22 * t),
                        blurRadius: 30 + 16 * t,
                        spreadRadius: 2 + 4 * t,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          AnimatedScale(
            scale: active ? 1.1 : 1,
            duration: ggMotion(context, const Duration(milliseconds: 3000)),
            curve: Curves.easeInOut,
            child: AnimatedOpacity(
              opacity: failed ? .45 : 1,
              duration: ggMotion(context, const Duration(milliseconds: 300)),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/octopilot.png',
                  package: 'guided_generation',
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  semanticLabel: 'Octopilot',
                  errorBuilder: (_, _, _) => const Icon(Icons.auto_awesome_rounded, size: 40, color: GgTokens.red),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _progress(BuildContext context, double value) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: SizedBox(
        height: 6,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: scheme.surfaceContainerHigh)),
            TweenAnimationBuilder<double>(
              tween: Tween(end: value),
              duration: ggMotion(context, const Duration(milliseconds: 400)),
              curve: Curves.easeOut,
              builder: (_, v, _) => FractionallySizedBox(
                widthFactor: v.clamp(0, 1),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const DecoratedBox(
                        decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFDC2626), Color(0xFFF87171)])),
                      ),
                      if (_busy)
                        AnimatedBuilder(
                          animation: _shimmer,
                          builder: (_, _) => FractionalTranslation(
                            translation: Offset(-1 + 3 * _shimmer.value, 0),
                            child: const FractionallySizedBox(
                              widthFactor: .35,
                              alignment: Alignment.centerLeft,
                              child: DecoratedBox(
                                decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0x00FFFFFF), Color(0x66FFFFFF), Color(0x00FFFFFF)])),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The web's crawl: `perspective(320px) rotateX(35deg)` from the bottom,
  /// faded out at the top and bottom, the newest line always in view.
  Widget _crawlView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.titleLarge?.copyWith(fontSize: 19, height: 1.72, letterSpacing: -0.38, color: scheme.onSurface.withValues(alpha: .86));
    final waiting = _shown.isEmpty && _busy;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
          stops: [0, .14, .72, 1],
        ).createShader(r),
        child: LayoutBuilder(
          builder: (context, box) {
            // The web's box is ~340px under a 320px perspective, and its
            // crawl only fills the lower half. Here the tilted page is made
            // taller than the room (kept at the web's ratio) so the text
            // reaches up toward the horizon and fills it.
            final tall = box.maxHeight * 1.9;
            return ClipRect(
              child: OverflowBox(
                alignment: Alignment.bottomCenter,
                minHeight: tall,
                maxHeight: tall,
                child: Transform(
                  alignment: Alignment.bottomCenter,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 1 / (320 * tall / 340))
                    ..rotateX(-35 * math.pi / 180),
                  child: SingleChildScrollView(
                    controller: _crawl,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(18, 120, 18, 96),
                    child: waiting
                        ? Center(
                            child: AnimatedBuilder(
                              animation: _glow,
                              builder: (_, _) => Opacity(
                                opacity: .35 + .4 * _glow.value,
                                child: Text(
                                  _phase == _Phase.reading ? 'Reading your sources...' : 'Initializing neural pathways...',
                                  style: style?.copyWith(color: scheme.onSurfaceVariant),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          )
                        : Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: _shown),
                                if (_busy && _shown.isNotEmpty)
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: FadeTransition(
                                      opacity: _caret.drive(
                                        TweenSequence([
                                          TweenSequenceItem(tween: ConstantTween(1.0), weight: 1),
                                          TweenSequenceItem(tween: ConstantTween(0.0), weight: 1),
                                        ]),
                                      ),
                                      child: Container(width: 8, height: 18, margin: const EdgeInsets.only(left: 4), color: GgTokens.red),
                                    ),
                                  ),
                              ],
                            ),
                            style: style,
                            textAlign: TextAlign.center,
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _failure(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: ggMotion(context, const Duration(milliseconds: 360)),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: scheme.errorContainer.withValues(alpha: .5), borderRadius: BorderRadius.circular(22)),
            child: Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, color: scheme.error),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_error ?? '', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottom(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final Widget child = switch (_phase) {
      _Phase.failed => Row(
        key: const ValueKey('failed'),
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
            child: GgPrimaryButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _retry),
          ),
        ],
      ),
      _Phase.done => Center(
        key: const ValueKey('done'),
        child: GgPill(icon: Icons.arrow_forward_rounded, label: 'Continue to Preview', tonal: true, onTap: _toPreview),
      ),
      _ => Row(
        key: const ValueKey('busy'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text('OctoCredits are taken only when the essay is done', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ],
      ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: AnimatedSwitcher(
        duration: ggMotion(context, const Duration(milliseconds: 260)),
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, .25), end: Offset.zero).animate(a),
            child: c,
          ),
        ),
        child: child,
      ),
    );
  }
}
