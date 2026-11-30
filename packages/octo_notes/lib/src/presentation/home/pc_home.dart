part of 'octo_notes_home_page.dart';

const _serif = 'packages/cockpit_ui/GoogleSans';
const _hand = 'packages/cockpit_ui/Caveat';

// ===========================================================================
// PC home: Home on the far left of the top bar, a greeting and search; the
// New Session hero (with Pair a phone on its right) beside the live lecture
// when one is recording; the notebook shelf with what's ready to finalize;
// the recent pages as paper. Everything rises in on arrival, a soft red
// light follows the pointer, and notebooks lean toward it.
// ===========================================================================

class _PcHome extends ConsumerStatefulWidget {
  const _PcHome();

  @override
  ConsumerState<_PcHome> createState() => _PcHomeState();
}

class _PcHomeState extends ConsumerState<_PcHome> {
  Offset? _pointer;

  void _open(NotesSession s) {
    HapticFeedback.selectionClick();
    openSession(context, ref.read(octoNotesApiProvider), s);
  }

  void _newSession({bool phone = false}) {
    HapticFeedback.mediumImpact();
    showNewSessionDialog(context, phone: phone);
  }

  void _search() => context.push('/notes/notebooks');

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(homeDataProvider).valueOrNull;
    final books = ref.watch(_homeBooksProvider).valueOrNull ?? const <Notebook>[];
    final live = home?.live.firstOrNull;
    final ready = [...?home?.continueSessions.where((s) => s.status == 'ended' || s.status == 'reviewing')];
    final recent = home?.recent ?? const <NotesSession>[];

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _search,
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          onHover: (e) => setState(() => _pointer = e.localPosition),
          onExit: (_) => setState(() => _pointer = null),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // A soft red light that follows the pointer, slowly.
              if (_pointer != null)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 1400),
                  curve: Curves.easeOutCubic,
                  left: _pointer!.dx - 310,
                  top: _pointer!.dy - 310,
                  child: IgnorePointer(
                    child: Container(
                      width: 620,
                      height: 620,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(colors: [_red.withValues(alpha: 0.13), _red.withValues(alpha: 0)]),
                      ),
                    ),
                  ),
                ),
              // The list spans the viewport; its padding keeps the content in
              // a 1600-wide column, so lifts, glows and tilts have room to
              // move before the scroll edge.
              LayoutBuilder(
                builder: (context, box) {
                  final side = math.max(CockpitSpacing.xxxl, (box.maxWidth - 1600) / 2 + CockpitSpacing.xxxl);
                  return ListView(
                padding: EdgeInsets.fromLTRB(side, CockpitSpacing.xl, side, CockpitSpacing.xxxl * 2),
                children: [
                  _Rise(index: 0, child: _PcTop(onSearch: _search)),
                  const SizedBox(height: CockpitSpacing.xl),
                  _Rise(
                    index: 1,
                    child: _PcHeroRow(
                      live: live,
                      onNew: () => _newSession(),
                      onPair: () => _newSession(phone: true),
                      onLive: live == null ? null : () => _open(live),
                      onStop: live == null ? null : () => _lectureAction(context, ref, live, stop: true),
                      onDelete: live == null ? null : () => _lectureAction(context, ref, live, stop: false),
                    ),
                  ),
                  const SizedBox(height: CockpitSpacing.xxl),
                  _Rise(
                    index: 2,
                    child: Row(
                      children: [
                        const Expanded(child: Eyebrow('Notebooks')),
                        TextButton.icon(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            context.go('/notes/notebooks');
                          },
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                          label: const Text('See all'),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: books.isEmpty
                            ? const _Rise(index: 3, child: _Quiet('Your courses show up here as notebooks.'))
                            : SizedBox(
                                height: 230,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  clipBehavior: Clip.none,
                                  padding: const EdgeInsets.symmetric(vertical: CockpitSpacing.md),
                                  itemCount: books.length,
                                  separatorBuilder: (_, _) => const SizedBox(width: CockpitSpacing.xl),
                                  itemBuilder: (_, i) => _Rise(
                                    index: 3 + i,
                                    drop: true,
                                    child: _TiltNotebook(
                                      book: books[i],
                                      onTap: () => context.push('/notes/notebook?course=${books[i].id ?? 'loose'}', extra: books[i]),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(width: CockpitSpacing.xxl),
                      SizedBox(
                        width: 360,
                        child: _Rise(
                          index: 4,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Eyebrow('Ready to finalize'),
                              const SizedBox(height: CockpitSpacing.sm),
                              if (ready.isEmpty)
                                const _Quiet('Lectures you finish wait here to be finalized.')
                              else
                                for (final s in ready.take(4))
                                  _PcHover(
                                    child: _ReadyRow(
                                      session: s,
                                      onTap: () => _open(s),
                                      onDelete: () => _lectureAction(context, ref, s, stop: false),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: CockpitSpacing.xl),
                  const _Rise(index: 5, child: Eyebrow('Recent pages')),
                  const SizedBox(height: CockpitSpacing.md),
                  if (recent.isEmpty)
                    const _Rise(index: 6, child: _Quiet('No final notes yet. Record a lecture and finalize it.'))
                  else
                    LayoutBuilder(
                      builder: (context, box) {
                        final cols = box.maxWidth >= 1200 ? 4 : 3;
                        const gap = CockpitSpacing.lg;
                        final w = (box.maxWidth - gap * (cols - 1)) / cols;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final (i, s) in recent.take(cols * 2).indexed)
                              SizedBox(
                                width: w,
                                child: _Rise(
                                  index: 6 + i,
                                  child: _PaperCard(
                                    session: s,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      context.push('/notes/notebook?course=${s.courseId ?? 'loose'}&session=${s.id}');
                                    },
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: CockpitSpacing.xxl),
                  const _Rise(index: 8, child: Eyebrow('Your notes')),
                  const SizedBox(height: CockpitSpacing.sm),
                  const _Rise(index: 9, child: _YourNotesLink()),
                ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rises into place a moment after the one before it.
class _Rise extends StatefulWidget {
  const _Rise({required this.index, required this.child, this.drop = false});
  final int index;
  final Widget child;

  /// Falls in from a tilt instead (the notebooks).
  final bool drop;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(Duration(milliseconds: 90 * widget.index), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = (widget.drop ? Curves.easeOutBack : Curves.easeOutCubic).transform(_c.value);
          return Opacity(
            opacity: _c.value.clamp(0.0, 1.0),
            child: Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..translateByDouble(0, (1 - t) * (widget.drop ? 40 : 22), 0, 1)
                ..rotateX(widget.drop ? (1 - t) * 0.42 : 0),
              child: child,
            ),
          );
        },
        child: widget.child,
      );
}

/// Home on the far left, then the greeting; search, credits and the account.
class _PcTop extends ConsumerWidget {
  const _PcTop({required this.onSearch});
  final VoidCallback onSearch;

  static String _hello(DateTime now, String? name) {
    final part = now.hour < 5
        ? 'Good night'
        : now.hour < 12
            ? 'Good morning'
            : now.hour < 18
                ? 'Good afternoon'
                : 'Good evening';
    return name == null ? part : '$part, $name';
  }

  static const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  static const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final me = ref.watch(notesMeProvider).valueOrNull;
    final first = me == null || !me.registered ? null : me.displayName.split(RegExp(r'\s+')).first;
    final now = DateTime.now();
    return Row(
      children: [
        // The app's sidebar (nothing when OctoNotes runs on its own).
        const HostMenuButton(),
        const SizedBox(width: CockpitSpacing.xs),
        _PcHover(
          lift: false,
          child: Tooltip(
            message: 'Home',
            child: Material(
              color: scheme.surfaceContainerLow,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  HapticFeedback.selectionClick();
                  context.go('/');
                },
                child: const SizedBox(width: 48, height: 48, child: Icon(Icons.home_outlined)),
              ),
            ),
          ),
        ),
        const SizedBox(width: CockpitSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${_days[now.weekday - 1]}, ${_months[now.month - 1]} ${now.day}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: _serif,
                    fontStyle: FontStyle.italic,
                    color: scheme.onSurfaceVariant,
                  )),
              Text(_hello(now, first),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1.1)),
            ],
          ),
        ),
        const SizedBox(width: CockpitSpacing.lg),
        Semantics(
          button: true,
          label: 'Search your notes and lectures',
          child: InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onSearch,
            child: Container(
              width: 340,
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(99)),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: CockpitSpacing.sm),
                  Expanded(
                    child: Text('Search your notes and lectures',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      border: Border.all(color: scheme.outlineVariant),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text('Ctrl K', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: CockpitSpacing.md),
        const _CreditsPill(),
        const SizedBox(width: CockpitSpacing.md),
        const _AccountPill(showCredits: false, ring: true),
      ],
    );
  }
}

/// New Session as a slim bar: the + on the left, the title, then Pair and a
/// red Start on the right. With a lecture live, a slim live card of the same
/// height sits beside it.
class _PcHeroRow extends StatelessWidget {
  const _PcHeroRow({required this.live, required this.onNew, required this.onPair, this.onLive, this.onStop, this.onDelete});
  final NotesSession? live;
  final VoidCallback onNew;
  final VoidCallback onPair;
  final VoidCallback? onLive;
  final VoidCallback? onStop;
  final VoidCallback? onDelete;

  static const double height = 112;

  @override
  Widget build(BuildContext context) {
    final on = live != null;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 14, child: _PcHero(onNew: onNew, onPair: onPair)),
          if (on) ...[
            const SizedBox(width: CockpitSpacing.lg),
            Expanded(
              flex: 10,
              child: _Rise(
                index: 2,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    child: _LiveCard(session: live!, onTap: onLive!, onStop: onStop, onDelete: onDelete, slim: true),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PcHero extends StatefulWidget {
  const _PcHero({required this.onNew, required this.onPair});
  final VoidCallback onNew;
  final VoidCallback onPair;

  @override
  State<_PcHero> createState() => _PcHeroState();
}

class _PcHeroState extends State<_PcHero> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))..repeat();
  bool _hover = false;
  bool _down = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: 'New Session',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onNew,
          child: AnimatedScale(
            scale: _down ? 0.99 : 1,
            duration: const Duration(milliseconds: 220),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.only(left: 12, right: 22),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: _hover ? _red.withValues(alpha: 0.4) : scheme.outlineVariant.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  // The + breathes; on hover it turns a quarter.
                  SizedBox(
                    width: 104,
                    height: 104,
                    child: AnimatedBuilder(
                      animation: _c,
                      builder: (_, child) => CustomPaint(
                        painter: _Breath(_c.value, grow: _hover ? 1.45 : 1.3),
                        child: child,
                      ),
                      child: Center(
                        child: AnimatedScale(
                          scale: _down ? 0.92 : (_hover ? 1.06 : 1),
                          duration: const Duration(milliseconds: 500),
                          curve: Curves.easeOutBack,
                          child: AnimatedRotation(
                            turns: _hover ? 0.25 : 0,
                            duration: const Duration(milliseconds: 900),
                            curve: Curves.easeOutCubic,
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const RadialGradient(
                                  center: Alignment(-0.4, -0.5),
                                  radius: 1.1,
                                  colors: [Color(0xFFFF6B5E), _red, Color(0xFF8E0C18)],
                                  stops: [0, 0.5, 1],
                                ),
                                boxShadow: [BoxShadow(color: _red.withValues(alpha: 0.4), blurRadius: 22, offset: const Offset(0, 8))],
                              ),
                              child: const Icon(Icons.add_rounded, color: Colors.white, size: 38),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: CockpitSpacing.md),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedBuilder(
                          animation: _c,
                          builder: (_, child) => ShaderMask(
                            blendMode: BlendMode.srcATop,
                            shaderCallback: (r) {
                              final x = -1.5 + 4 * _c.value;
                              return LinearGradient(
                                begin: Alignment(x - 0.6, 0),
                                end: Alignment(x + 0.6, 0),
                                colors: [Colors.transparent, _gold.withValues(alpha: 0.9), Colors.transparent],
                              ).createShader(r);
                            },
                            child: child,
                          ),
                          child: Text('New Session',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8)),
                        ),
                        const SizedBox(height: 2),
                        Text('Record here, or pair your phone',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: CockpitSpacing.md),
                  _PairButton(compact: true, onTap: widget.onPair),
                  const SizedBox(width: CockpitSpacing.sm),
                  // Start: the bar's one filled button; its arrow leans on hover.
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: _hover ? const Color(0xFFF0303F) : _red,
                      borderRadius: BorderRadius.circular(99),
                      boxShadow: [BoxShadow(color: _red.withValues(alpha: _hover ? 0.45 : 0.2), blurRadius: 18, offset: const Offset(0, 6))],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Start', style: theme.textTheme.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                        AnimatedPadding(
                          duration: const Duration(milliseconds: 450),
                          curve: Curves.easeOutCubic,
                          padding: EdgeInsets.only(left: _hover ? 10 : 6),
                          child: const Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white),
                        ),
                      ],
                    ),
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

/// "Pair a phone": the phone records, this computer writes. A gold line
/// scans its QR.
class _PairButton extends StatefulWidget {
  const _PairButton({required this.compact, required this.onTap});
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_PairButton> createState() => _PairButtonState();
}

class _PairButtonState extends State<_PairButton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
  bool _hover = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final qr = SizedBox(
      width: 22,
      height: 22,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Stack(
          children: [
            child!,
            Positioned(
              left: 0,
              right: 0,
              top: Curves.easeInOut.transform(_c.value) * 20,
              child: Container(
                height: 2,
                decoration: const BoxDecoration(color: _gold, boxShadow: [BoxShadow(color: _gold, blurRadius: 6)]),
              ),
            ),
          ],
        ),
        child: const Icon(Icons.qr_code_2_rounded, size: 22),
      ),
    );
    return Semantics(
      button: true,
      label: 'Pair a phone',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_hover ? -4 : 0, 0, 0),
            padding: widget.compact
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              color: Color.alphaBlend(_gold.withValues(alpha: _hover ? 0.16 : 0), scheme.surfaceContainerHigh),
              borderRadius: BorderRadius.circular(widget.compact ? 99 : 20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.compact)
                  qr
                else
                  Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(12)),
                    child: qr,
                  ),
                SizedBox(width: widget.compact ? CockpitSpacing.sm : CockpitSpacing.md),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Pair a phone', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (!widget.compact)
                      Text('It records, you write here',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A recent lecture as a sheet of ruled paper with its title in hand.
class _PaperCard extends StatefulWidget {
  const _PaperCard({required this.session, required this.onTap});
  final NotesSession session;
  final VoidCallback onTap;

  @override
  State<_PaperCard> createState() => _PaperCardState();
}

class _PaperCardState extends State<_PaperCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.session;
    return Semantics(
      button: true,
      label: s.title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutCubic,
                height: 124,
                transform: Matrix4.identity()
                  ..translateByDouble(0, _hover ? -6 : 0, 0, 1)
                  ..rotateZ(_hover ? -0.018 : 0),
                transformAlignment: Alignment.center,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0xFFFBFAF6),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: _hover ? 0.45 : 0.3),
                      blurRadius: _hover ? 30 : 20,
                      offset: Offset(0, _hover ? 18 : 10),
                      spreadRadius: -10,
                    ),
                  ],
                ),
                child: CustomPaint(
                  painter: const _RuledPaper(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontFamily: _hand, fontSize: 21, height: 1.05, color: Color(0xFF16213E))),
                        const Spacer(),
                        Text('${_noteDate(s.updatedAt)}${_minutes(s.durationMs)}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF8A8984))),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: CockpitSpacing.sm),
              Text(s.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RuledPaper extends CustomPainter {
  const _RuledPaper();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x2E5B8DEF)
      ..strokeWidth = 1;
    for (var y = 31.0; y < size.height; y += 22) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(covariant _RuledPaper old) => false;
}

/// Leans in a little under the pointer.
class _PcHover extends StatefulWidget {
  const _PcHover({required this.child, this.lift = true});
  final Widget child;
  final bool lift;

  @override
  State<_PcHover> createState() => _PcHoverState();
}

class _PcHoverState extends State<_PcHover> {
  bool _on = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _on = true),
        onExit: (_) => setState(() => _on = false),
        child: AnimatedScale(
          scale: _on && !widget.lift ? 1.08 : 1,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutBack,
          child: AnimatedSlide(
            offset: Offset(_on && widget.lift ? 0.012 : 0, 0),
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutCubic,
            child: widget.child,
          ),
        ),
      );
}
