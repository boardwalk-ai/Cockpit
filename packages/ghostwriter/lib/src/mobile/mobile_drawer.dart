import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cockpit_module/cockpit_module.dart' show HostMenu;
import 'package:flutter/material.dart';

import '../session/gw_session.dart';
import 'mobile_motion.dart';
import 'mobile_theme.dart';
import 'mobile_top_bar.dart';

/// Phone side drawer: new chat, search, folders, the user's essays and the
/// account row. Rows slide in one after another each time it opens.
class GhostWriterMobileDrawer extends StatefulWidget {
  const GhostWriterMobileDrawer({
    super.key,
    required this.projects,
    required this.folders,
    required this.loading,
    required this.selectedId,
    required this.sessionName,
    this.photoUrl,
    required this.credits,
    required this.onNewChat,
    required this.onOpenProject,
    required this.onRefresh,
    this.onSignOut,
    this.onSettings,
  });

  final List<GwProject> projects;
  final List<GwFolder> folders;
  final bool loading;

  /// The open essay, or null on the landing screen.
  final String? selectedId;

  final String sessionName;
  final String? photoUrl;
  final int credits;
  final VoidCallback onNewChat;
  final ValueChanged<String> onOpenProject;
  final Future<void> Function() onRefresh;

  /// Null hides sign-out (dev builds without a real sign-in).
  final VoidCallback? onSignOut;

  /// Opens the AI settings. Null hides the button.
  final VoidCallback? onSettings;

  @override
  State<GhostWriterMobileDrawer> createState() =>
      _GhostWriterMobileDrawerState();
}

class _GhostWriterMobileDrawerState extends State<GhostWriterMobileDrawer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entry = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entry.value = 1;
    } else if (_entry.status == AnimationStatus.dismissed) {
      _entry.forward();
    }
  }

  @override
  void dispose() {
    _entry.dispose();
    _search.dispose();
    super.dispose();
  }

  /// The second line of an essay's row, and its dot colour.
  static (String, Color) _statusOf(GwProject p) => switch (p.status) {
    _ when p.needsAnswer => ('Your turn', GwColors.accentSoft),
    'writing' => ('Writing…', GwColors.gold),
    'ready' => ('${p.wordCount} words', const Color(0xFF3DDC84)),
    _ => ('Draft', GwColors.hint),
  };

  void _close() => Navigator.of(context).pop();

  /// Slides row number [order] in a little after the one before it.
  Widget _staggered(int order, Widget child) {
    final start = math.min(0.08 * order, 0.6);

    return GwReveal(
      animation: _entry,
      from: start,
      to: math.min(start + 0.4, 1),
      offset: const Offset(-26, 0),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = math.min(MediaQuery.sizeOf(context).width * 0.86, 340.0);

    final matches = [
      for (final project in widget.projects)
        if (project.title.toLowerCase().contains(_query)) project,
    ];

    var order = 0;

    return Drawer(
      width: width,
      elevation: 0,
      backgroundColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(28)),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xEB1B1C1C),
            border: Border(right: BorderSide(color: Color(0x14FFFFFF))),
          ),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _staggered(order++, _Header(onClose: _close)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: _staggered(
                    order++,
                    _NewChatButton(
                      onTap: () {
                        _close();
                        widget.onNewChat();
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _staggered(
                    order++,
                    _SearchField(
                      controller: _search,
                      onChanged: (value) {
                        setState(() => _query = value.trim().toLowerCase());
                      },
                    ),
                  ),
                ),
                if (widget.loading)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: GwColors.accent,
                      backgroundColor: Color(0x22FFFFFF),
                    ),
                  ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: widget.onRefresh,
                    color: GwColors.accent,
                    backgroundColor: GwColors.chip,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
                      children: [
                        if (widget.folders.isNotEmpty) ...[
                          _staggered(order++, const _SectionLabel('Folders')),
                          for (final folder in widget.folders)
                            _staggered(
                              order++,
                              _FolderRow(
                                name: folder.name.isEmpty
                                    ? 'Untitled folder'
                                    : folder.name,
                              ),
                            ),
                          const SizedBox(height: 14),
                        ],
                        _staggered(
                          order++,
                          _SectionLabel(
                            'Essays',
                            trailing: widget.projects.isEmpty
                                ? null
                                : '${matches.length}',
                          ),
                        ),
                        if (matches.isEmpty && !widget.loading)
                          _staggered(
                            order++,
                            _EmptyThreads(searching: _query.isNotEmpty),
                          ),
                        for (final project in matches)
                          _staggered(
                            order++,
                            _ThreadRow(
                              title: project.title,
                              status: _statusOf(project).$1,
                              dot: _statusOf(project).$2,
                              selected: widget.selectedId == project.id,
                              onTap: () {
                                _close();
                                widget.onOpenProject(project.id);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                _AccountRow(
                  name: widget.sessionName,
                  photoUrl: widget.photoUrl,
                  credits: widget.credits,
                  onSettings: widget.onSettings == null
                      ? null
                      : () {
                          _close();
                          widget.onSettings!();
                        },
                  onSignOut: widget.onSignOut == null
                      ? null
                      : () {
                          _close();
                          widget.onSignOut!();
                        },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          Image.asset(GwAssets.ghost, width: 34, height: 34),
          const SizedBox(width: 10),
          const Expanded(child: GwWordmark(fontSize: 15)),
          // In the Octopilot app: its sidebar, for the other modules.
          if (HostMenu.maybeOf(context) case final menu?)
            GwPressable(
              tooltip: 'Octopilot menu',
              onTap: () {
                onClose();
                // Once this drawer has slid away.
                Future<void>.delayed(const Duration(milliseconds: 220), menu.open);
              },
              child: const SizedBox(
                width: kGwButton,
                height: kGwButton,
                child: Icon(Icons.apps_rounded, color: Colors.white70, size: 22),
              ),
            ),
          GwPressable(
            tooltip: 'Close',
            onTap: onClose,
            child: const SizedBox(
              width: kGwButton,
              height: kGwButton,
              child: Icon(Icons.close_rounded, color: Colors.white70, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}

class _NewChatButton extends StatelessWidget {
  const _NewChatButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GwPressable(
      haptic: GwHaptic.medium,
      pressedScale: 0.96,
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFF4A4F), Color(0xFFE8202A)],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55FF343C),
              blurRadius: 20,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: Colors.white, size: 21),
            SizedBox(width: 8),
            Text(
              'New chat',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0x12FFFFFF),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, color: GwColors.hint, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              cursorColor: GwColors.accent,
              textInputAction: TextInputAction.search,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: GwFonts.secondary,
                fontFamilyFallback: GwFonts.secondaryFallback,
                fontSize: 12.5,
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                filled: false,
                contentPadding: EdgeInsets.zero,
                hintText: 'Search essays',
                hintStyle: TextStyle(
                  color: GwColors.hint,
                  fontFamily: GwFonts.secondary,
                  fontFamilyFallback: GwFonts.secondaryFallback,
                  fontSize: 12.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: GwColors.hint,
      fontSize: 10,
      letterSpacing: 1.6,
      fontWeight: FontWeight.w700,
    );
    final trailing = this.trailing;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Row(
        children: [
          Text(text.toUpperCase(), style: style),
          const Spacer(),
          if (trailing != null) Text(trailing, style: style),
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      child: Row(
        children: [
          const Icon(
            Icons.folder_rounded,
            size: 19,
            color: GwColors.accentSoft,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFD7D7D9),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThreadRow extends StatelessWidget {
  const _ThreadRow({
    required this.title,
    required this.status,
    required this.dot,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String status;
  final Color dot;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GwPressable(
      haptic: GwHaptic.selection,
      pressedScale: 0.97,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(10, 11, 12, 11),
        decoration: BoxDecoration(
          color: selected
              ? GwColors.accent.withValues(alpha: 0.13)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? GwColors.accent.withValues(alpha: 0.38)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: dot),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? Colors.white : const Color(0xFFD7D7D9),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: GwColors.muted,
                      fontFamily: GwFonts.secondary,
                      fontFamilyFallback: GwFonts.secondaryFallback,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyThreads extends StatelessWidget {
  const _EmptyThreads({required this.searching});

  final bool searching;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 36),
      child: Column(
        children: [
          Opacity(
            opacity: 0.45,
            child: Image.asset(GwAssets.ghost, width: 76, height: 76),
          ),
          const SizedBox(height: 14),
          Text(
            searching ? 'No essays match' : 'No essays yet',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFD7D7D9),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            searching
                ? 'Try a different word.'
                : 'Drafts you save will show up here.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: GwColors.muted,
              fontFamily: GwFonts.secondary,
              fontFamilyFallback: GwFonts.secondaryFallback,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.name,
    required this.credits,
    required this.onSignOut,
    this.onSettings,
    this.photoUrl,
  });

  final String name;
  final String? photoUrl;
  final int credits;
  final VoidCallback? onSignOut;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final display = trimmed.isEmpty
        ? 'Guest'
        : trimmed[0].toUpperCase() + trimmed.substring(1).toLowerCase();

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFF4A4F), Color(0xFF8E1218)],
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Text(
                    display[0],
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                // The photo over the initial; the initial shows while it loads.
                if (photoUrl != null)
                  Image.network(
                    photoUrl!,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              display,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          OctoCreditsPill(credits: credits),
          if (onSettings != null)
            GwPressable(
              tooltip: 'AI settings',
              onTap: onSettings,
              child: const SizedBox(
                width: 40,
                height: kGwButton,
                child: Icon(
                  Icons.tune_rounded,
                  size: 19,
                  color: GwColors.muted,
                ),
              ),
            ),
          if (onSignOut != null)
            GwPressable(
              tooltip: 'Sign out',
              haptic: GwHaptic.medium,
              onTap: onSignOut,
              child: const SizedBox(
                width: kGwButton,
                height: kGwButton,
                child: Icon(
                  Icons.logout_rounded,
                  size: 19,
                  color: GwColors.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
