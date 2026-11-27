import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config_models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens a source's link in the browser.
Future<void> openSourceLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  HapticFeedback.selectionClick();
  final ok = uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("That link couldn't be opened.")));
  }
}

/// The web's "Source Data" view: what was read, and the page's text a
/// thousand characters at a time.
Future<void> showSourceDetails(BuildContext context, GuidedSource source) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _Details(source: source),
    );

class _Details extends StatefulWidget {
  const _Details({required this.source});
  final GuidedSource source;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  static const _per = 1000;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = widget.source;
    final text = s.fullContent;
    final pages = (text.length / _per).ceil().clamp(1, 1 << 20);
    final start = _page * _per;
    final shown = text.isEmpty ? 'No content was read from this source.' : text.substring(start, (start + _per).clamp(0, text.length));

    Widget row(String label, String? value) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 110, child: Text(label, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant))),
              Expanded(child: Text(value ?? '—', style: theme.textTheme.bodyMedium)),
            ],
          ),
        );

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .75,
      maxChildSize: .95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          Text('Source data', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
          row('Title', s.title),
          row('Author', s.author),
          row('Publisher', s.publisher),
          row('Published year', s.publishedYear),
          if (s.outlineMatchIndex != null)
            row('Matches', 'Outline ${s.outlineMatchIndex}${s.outlineMatchTitle != null ? ': ${s.outlineMatchTitle}' : ''}'),
          if (s.url.startsWith('http'))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 110, child: Text('URL', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant))),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => openSourceLink(context, s.url),
                      child: Text(
                        s.url,
                        style: theme.textTheme.bodyMedium?.copyWith(color: GgTokens.red, decoration: TextDecoration.underline, decorationColor: GgTokens.red),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (s.url.startsWith('http'))
            Align(
              alignment: Alignment.centerLeft,
              child: GgPill(icon: Icons.open_in_new_rounded, label: 'Open the page', tonal: true, onTap: () => openSourceLink(context, s.url)),
            ),
          const SizedBox(height: 20),
          Text('Full content (preview)', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          AnimatedSwitcher(
            duration: ggMotion(context, const Duration(milliseconds: 220)),
            child: Container(
              key: ValueKey(_page),
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
              child: SelectableText(
                shown + (text.length > start + _per ? '...' : ''),
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
              ),
            ),
          ),
          if (pages > 1) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                GgPill(
                  icon: Icons.chevron_left_rounded,
                  label: 'Previous',
                  tonal: true,
                  onTap: () {
                    if (_page == 0) return;
                    HapticFeedback.selectionClick();
                    setState(() => _page--);
                  },
                ),
                Expanded(child: Text('Page ${_page + 1} of $pages', textAlign: TextAlign.center, style: theme.textTheme.labelMedium)),
                GgPill(
                  icon: Icons.chevron_right_rounded,
                  label: 'Next',
                  tonal: true,
                  onTap: () {
                    if (_page + 1 >= pages) return;
                    HapticFeedback.selectionClick();
                    setState(() => _page++);
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The web's "We tried our best…" sheet: the student fills in what the page
/// couldn't give. Returns the source to keep, or null to remove it.
Future<({bool remove, GuidedSource? source})?> showFailedSource(BuildContext context, GuidedSource source) =>
    showModalBottomSheet<({bool remove, GuidedSource? source})>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (context) => _Failed(source: source),
    );

class _Failed extends StatefulWidget {
  const _Failed({required this.source});
  final GuidedSource source;

  @override
  State<_Failed> createState() => _FailedState();
}

class _FailedState extends State<_Failed> {
  late final _title = TextEditingController(text: widget.source.title ?? '');
  late final _author = TextEditingController(text: widget.source.author ?? '');
  late final _year = TextEditingController(text: widget.source.publishedYear ?? '');
  late final _content = TextEditingController(text: widget.source.fullContent);
  bool _tried = false;

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    _year.dispose();
    _content.dispose();
    super.dispose();
  }

  void _save() {
    if (_content.text.trim().isEmpty) {
      HapticFeedback.heavyImpact();
      setState(() => _tried = true);
      return;
    }
    HapticFeedback.mediumImpact();
    Navigator.pop(context, (
      remove: false,
      source: widget.source.copyWith({
        'title': _title.text.trim(),
        'author': _author.text.trim(),
        'publishedYear': _year.text.trim(),
        'fullContent': _content.text.trim(),
        'status': 'scraped',
      }),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.link_off_rounded, size: 32, color: scheme.error),
              const SizedBox(height: 10),
              Text('We tried our best getting information from the following source:', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              InkWell(
                onTap: () => openSourceLink(context, widget.source.url),
                child: Text(widget.source.url, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: GgTokens.red)),
              ),
              const SizedBox(height: 8),
              Text('You can still manually define your source content.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 16),
              GgField(controller: _title, label: 'Title'),
              const SizedBox(height: 10),
              GgField(controller: _author, label: 'Author'),
              const SizedBox(height: 10),
              GgField(controller: _year, label: 'Published year', keyboardType: TextInputType.number),
              const SizedBox(height: 10),
              GgField(
                controller: _content,
                label: 'Content',
                hint: 'Paste full content of the source here...',
                minLines: 5,
                maxLines: 10,
                error: _tried ? 'Paste the source text to keep it' : null,
                onChanged: (_) => setState(() => _tried = false),
              ),
              const SizedBox(height: 16),
              GgPrimaryButton(label: 'Save', onPressed: _save),
              const SizedBox(height: 6),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  Navigator.pop(context, (remove: true, source: null));
                },
                child: const Text('Remove this source'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
