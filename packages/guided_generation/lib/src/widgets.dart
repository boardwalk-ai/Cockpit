import 'package:flutter/material.dart';

import 'host.dart';
import 'models.dart';
import 'theme.dart';

/// The steps, as the web's stepper names them.
const guidedSteps = [
  'Instructions',
  'Outlines',
  'Configuration',
  'Format',
  'Generation',
  'Preview',
  'Humanizer',
  'Editor',
  'Export',
];

/// Menu, the page's name (and step), credits; a progress line under it.
class GgTopBar extends StatelessWidget {
  const GgTopBar({
    super.key,
    required this.account,
    required this.hasMenu,
    this.title = 'Guided Generation',
    this.step,
  });

  final GuidedAccount? account;
  final bool hasMenu;
  final String title;

  /// 1-based, of [guidedSteps]; shows "Step n of m" and the progress line.
  final int? step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final credits = account?.credits;
    final step = this.step;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 16, 4),
      child: Column(
        children: [
          _bar(context, theme, scheme, credits, step),
          if (step != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 0, 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: step / guidedSteps.length),
                  duration: ggMotion(context, const Duration(milliseconds: 600)),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => LinearProgressIndicator(
                    value: v,
                    minHeight: 4,
                    color: GgTokens.red,
                    backgroundColor: scheme.surfaceContainerHigh,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bar(BuildContext context, ThemeData theme, ColorScheme scheme, int? credits, int? step) => Row(
        children: [
          GgCircle(
            icon: hasMenu ? Icons.menu_rounded : Icons.arrow_back_rounded,
            tooltip: hasMenu ? 'Menu' : 'Back',
            background: scheme.surfaceContainerHigh,
            foreground: scheme.onSurface,
            onTap: hasMenu ? () => Scaffold.of(context).openDrawer() : () => Navigator.of(context).maybePop(),
          ),
          // Back on an inner page, and the app's menu beside it.
          if (!hasMenu && (Scaffold.maybeOf(context)?.hasDrawer ?? false)) ...[
            const SizedBox(width: 8),
            GgCircle(
              icon: Icons.menu_rounded,
              tooltip: 'Menu',
              background: scheme.surfaceContainerHigh,
              foreground: scheme.onSurface,
              onTap: () => Scaffold.of(context).openDrawer(),
            ),
          ],
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                if (step != null)
                  Text(
                    'Step $step of ${guidedSteps.length}',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (credits != null)
            Semantics(
              label: '$credits OctoCredits',
              excludeSemantics: true,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
                child: Row(
                  children: [
                    Icon(Icons.toll_outlined, size: 16, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(ggThousands(credits), style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
        ],
      );
}


class GgCircle extends StatelessWidget {
  const GgCircle({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.size = 40,
  });

  final IconData icon;
  final String tooltip;
  final Color background, foreground;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          excludeSemantics: true,
          child: AnimatedContainer(
            duration: ggMotion(context, const Duration(milliseconds: 200)),
            width: size,
            height: size,
            decoration: BoxDecoration(color: background, shape: BoxShape.circle),
            child: Material(
              type: MaterialType.transparency,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Icon(icon, size: size * .52, color: foreground),
              ),
            ),
          ),
        ),
      );
}


class GgPill extends StatelessWidget {
  const GgPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.selected = false,
    this.busy = false,
    this.tonal = false,
    this.badge,
    this.semantics,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final IconData? trailing;
  final bool selected, busy, tonal;
  final String? badge;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = selected
        ? scheme.secondaryContainer
        : tonal
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLowest;
    final fg = selected ? scheme.onSecondaryContainer : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: semantics ?? label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        height: 36,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                  else
                    Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: fg)),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 6),
                    Text(badge!, style: theme.textTheme.labelSmall?.copyWith(color: scheme.tertiary)),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    Icon(trailing, size: 18, color: fg),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class GgFileChip extends StatelessWidget {
  const GgFileChip({super.key, required this.name, this.onRemove, this.rubric = false});
  final String name;
  final VoidCallback? onRemove;
  final bool rubric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = name.toLowerCase();
    final icon = rubric
        ? Icons.checklist_rounded
        : n.endsWith('.pdf')
            ? Icons.picture_as_pdf_outlined
            : n.endsWith('.docx') || n.endsWith('.txt') || n.endsWith('.md')
                ? Icons.description_outlined
                : Icons.image_outlined;
    return Container(
      height: 32,
      padding: EdgeInsets.only(left: 10, right: onRemove == null ? 12 : 2),
      decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: 'Remove $name',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }
}


class GgTag extends StatelessWidget {
  const GgTag({super.key, required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.onSecondaryContainer),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSecondaryContainer)),
        ],
      ),
    );
  }
}

class GgAnalysisCard extends StatelessWidget {
  const GgAnalysisCard({super.key, required this.draft, required this.analysis, this.title});
  final GuidedDraft draft;
  final Analysis analysis;

  /// A heading over it (the outline page's "Your assignment").
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget row(IconData icon, String label, String value) => value.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text(value, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(28)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded, size: 18, color: GgTokens.red),
                  const SizedBox(width: 8),
                  Text(title!, style: theme.textTheme.titleSmall),
                ],
              ),
            ),
          if (analysis.analysis.isNotEmpty) Text(analysis.analysis, style: theme.textTheme.bodyLarge),
          row(Icons.topic_outlined, 'Topic', analysis.essayTopic),
          row(Icons.category_outlined, 'Essay type', analysis.essayType),
          row(Icons.center_focus_strong_outlined, 'Scope', analysis.scope),
          row(Icons.account_tree_outlined, 'Structure', analysis.structure),
          if (draft.rubric.isNotEmpty || draft.imperfect)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (draft.rubric.isNotEmpty)
                    GgTag(icon: Icons.checklist_rounded, label: '${draft.rubric.length} rubric criteria'),
                  if (draft.imperfect) const GgTag(icon: Icons.gesture_rounded, label: 'Imperfect mode'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}


String ggThousands(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// A rounded M3 text field.
class GgField extends StatelessWidget {
  const GgField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.minLines = 1,
    this.maxLines = 1,
    this.readOnly = false,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.prefixIcon,
    this.suffix,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? error;
  final int minLines, maxLines;
  final bool readOnly;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final IconData? prefixIcon;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.outlineVariant));
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      readOnly: readOnly,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      textCapitalization: keyboardType == null ? TextCapitalization.sentences : TextCapitalization.none,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        errorText: error,
        alignLabelWithHint: maxLines > 1,
        filled: readOnly,
        fillColor: scheme.surfaceContainerLow,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
        suffixIcon: suffix,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(borderSide: const BorderSide(color: GgTokens.red, width: 1.6)),
      ),
    );
  }
}

/// The page's main action: a full-width red pill.
class GgPrimaryButton extends StatelessWidget {
  const GgPrimaryButton({super.key, required this.label, required this.onPressed, this.busy = false, this.icon, this.muted = false});

  final String label;
  final VoidCallback onPressed;
  final bool busy;
  final IconData? icon;

  /// Not ready yet: grey, but still answers a tap (it says why).
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        height: 52,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: muted ? scheme.surfaceContainerHighest : GgTokens.red,
            foregroundColor: muted ? scheme.onSurfaceVariant : Colors.white,
            shape: const StadiumBorder(),
            textStyle: theme.textTheme.titleSmall,
          ),
          onPressed: busy ? () {} : onPressed,
          child: AnimatedSwitcher(
            duration: ggMotion(context, const Duration(milliseconds: 200)),
            child: busy
                ? const SizedBox.square(key: ValueKey('busy'), dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Row(
                    key: ValueKey(label),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
                      Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// A section's title and a line under it.
class GgSection extends StatelessWidget {
  const GgSection({super.key, required this.title, this.caption, this.trailing});
  final String title;
  final String? caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                if (caption != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(caption!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// A notice line (errors in the error colour, others muted).
class GgNotice extends StatelessWidget {
  const GgNotice({super.key, required this.text, this.error = true, this.icon});
  final String text;
  final bool error;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = error ? scheme.error : scheme.onSurfaceVariant;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? (error ? Icons.info_outline_rounded : Icons.hourglass_top_rounded), size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: color))),
        ],
      ),
    );
  }
}

/// A yes/no question in a bottom sheet; true for yes.
Future<bool> ggConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String yes,
  required String no,
  IconData icon = Icons.help_outline_rounded,
}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(icon, size: 32, color: GgTokens.red),
              const SizedBox(height: 12),
              Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(body, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              GgPrimaryButton(label: yes, onPressed: () => Navigator.pop(context, true)),
              const SizedBox(height: 8),
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(no)),
            ],
          ),
        ),
      );
    },
  );
  return r == true;
}
