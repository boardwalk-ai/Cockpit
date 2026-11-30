import 'dart:async';
import 'dart:math' as math;

import 'package:cockpit_module/cockpit_module.dart' show HostMenuButton;
import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../application/account_providers.dart';
import '../../application/open_session.dart';
import '../../application/session_providers.dart';
import '../../data/api/live_socket.dart';
import '../../data/api/notes_api_client.dart';
import '../../data/api/octo_notes_config.dart';
import '../../data/auth/notes_auth.dart';
import '../../domain/account.dart';
import '../../domain/notes_session.dart';
import '../../theme/octo_notes_theme.dart';
import '../new_session/new_session_dialog.dart';
import '../new_session/new_session_sheet.dart';
import '../notebooks/notebooks_page.dart';
import '../widgets/octo_widgets.dart';
import 'header_glow.dart';

part 'pc_home.dart';
part 'phone_home.dart';

/// Width at/above which OctoNotes uses the desktop layout. PC-first for now.
const double kOctoDesktop = 900;

bool _isDesktop(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kOctoDesktop;

/// Home → the notes the student writes. Same row on the phone and the PC.
class _YourNotesLink extends StatelessWidget {
  const _YourNotesLink();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return OctoHoverRow(
      onTap: () {
        HapticFeedback.selectionClick();
        context.push('/notes/docs');
      },
      child: Row(
        children: [
          Icon(Icons.edit_note_rounded, color: scheme.onSurfaceVariant),
          const SizedBox(width: CockpitSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Notes you write and edit', style: theme.textTheme.titleSmall),
                const SizedBox(height: CockpitSpacing.xxs),
                Text(
                  'A new note, or one you already started',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// OctoNotes — Home (Page 1). Borderless / typography-first: grouping comes from
/// whitespace, hierarchy and proximity rather than cards and dividers.
class OctoNotesHomePage extends StatelessWidget {
  const OctoNotesHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return OctoNotesTheme.wrap(
      context: context,
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          final desktop = _isDesktop(context);
          final pad = desktop ? CockpitSpacing.xxxl : CockpitSpacing.lg;
          return Scaffold(
            backgroundColor: scheme.surface,
            body: SafeArea(
              child: Stack(
                children: [
                  // The PC home takes the whole viewport: its light and its
                  // animations must not stop at a padded edge.
                  if (desktop)
                    const Positioned.fill(child: _PcHome())
                  else
                  _MobileGlow(
                    on: true,
                    child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1600),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      CockpitSpacing.lg,
                      pad,
                      CockpitSpacing.lg,
                    ),
                    // Desktop: everything fits the viewport — the page never
                    // scrolls; only the Recent Notes list flexes/scrolls if a
                    // very short screen forces it. Mobile: normal page scroll.
                    child: const _PhoneHome(),
                  ),
                ),
                  ),
                  ),
                  // The phone follows the app's theme (its settings).
                  if (desktop)
                    const Positioned(
                      right: CockpitSpacing.xl,
                      bottom: CockpitSpacing.xl,
                      child: OctoThemeSwitcher(),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The phone layout's header glow; the desktop page stays as it is.
class _MobileGlow extends StatelessWidget {
  const _MobileGlow({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => on ? HeaderGlow(child: child) : child;
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------
/// OctoCredits balance + avatar (`GET /v1/me`). One central balance shared by
/// OctoNotes, Study Studio and OctopilotWeb. Borderless: icon + number +
/// initial, no outlined chip.
class _AccountPill extends ConsumerWidget {
  const _AccountPill({this.showCredits = true, this.ring = false});

  /// The phone layout shows the balance as its own pill instead.
  final bool showCredits;

  /// The phone layout turns a ring round the avatar.
  final bool ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final auth = ref.watch(notesAuthProvider);
    final signedIn = ref.watch(notesAuthStateProvider).valueOrNull ?? auth.isSignedIn;
    // A host with real sign-in (not the in-memory default) and nobody signed in.
    if (!signedIn && auth is! SignedOutNotesAuth) {
      return OutlinedButton.icon(
        onPressed: () => _signIn(context, auth),
        icon: const _GoogleMark(),
        label: const Text('Sign in with Google'),
      );
    }
    final me = ref.watch(notesMeProvider);

    return me.when(
      loading: () => const SizedBox(width: 24, height: 24),
      error: (_, _) => Tooltip(
        message: 'Account unavailable',
        child: Icon(Icons.cloud_off_rounded, size: 20, color: scheme.onSurfaceVariant),
      ),
      data: (account) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showCredits && account.octoCredits != null) ...[
            Tooltip(
              message: 'OctoCredits',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bolt_rounded, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: CockpitSpacing.xs),
                  Text(
                    _formatCredits(account.octoCredits!),
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: CockpitSpacing.md),
          ],
          // The phone opens the app's settings, as Study Studio does.
          if (ring)
            _SpinRing(
              child: Semantics(
                button: true,
                label: 'Profile and settings',
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    context.push('/settings');
                  },
                  child: _Avatar(account: account, menu: false),
                ),
              ),
            )
          else
            _Avatar(account: account),
        ],
      ),
    );
  }
}

/// The phone layout's OctoCredits pill (`GET /v1/me`).
class _CreditsPill extends ConsumerWidget {
  const _CreditsPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credits = ref.watch(notesMeProvider).valueOrNull?.octoCredits;
    if (credits == null) return const SizedBox.shrink();
    return OctoCreditsPill(credits: credits);
  }
}

class _Avatar extends ConsumerWidget {
  const _Avatar({required this.account, this.menu = true});

  final NotesAccount account;

  /// Off when a tap on the avatar does something else.
  final bool menu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final photo = account.photoUrl;
    final auth = ref.watch(notesAuthProvider);
    final circle = CircleAvatar(
      radius: 16,
      backgroundColor: scheme.surfaceContainerHighest,
      foregroundImage: photo == null ? null : NetworkImage(photo),
      child: Text(
        account.initial,
        style: Theme.of(context).textTheme.labelLarge,
      ),
    );
    if (!menu) return circle;
    return PopupMenuButton<String>(
      tooltip: account.email ?? account.displayName,
      position: PopupMenuPosition.under,
      enabled: auth is! SignedOutNotesAuth,
      onSelected: (v) async {
        if (v == 'signOut') await auth.signOut();
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(enabled: false, child: Text(account.email ?? account.displayName)),
        const PopupMenuItem<String>(value: 'signOut', child: Text('Sign out')),
      ],
      child: circle,
    );
  }
}

Future<void> _signIn(BuildContext context, NotesAuth auth) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await auth.signIn();
  } on Object catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('Sign-in failed: $e')));
  }
}

/// The Google "G" in its brand colours, drawn with text (no asset).
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (r) => const SweepGradient(
        colors: [Color(0xFF4285F4), Color(0xFF34A853), Color(0xFFFBBC05), Color(0xFFEA4335), Color(0xFF4285F4)],
      ).createShader(r),
      child: const Text('G', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
    );
  }
}

/// 5000 → "5,000".
String _formatCredits(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// Study Studio suggestion
// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
// Footer + Drawer
// ---------------------------------------------------------------------------

/// "Nov 4, 2026".
String _noteDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}
