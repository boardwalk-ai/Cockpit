import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Fieldwork Mode → an entry: the student's own research (a survey, an
/// interview, an experiment…) as a source. Spoonie writes the citation;
/// the web's template steps in if it can't.
class FieldworkPage extends ConsumerStatefulWidget {
  const FieldworkPage({super.key, required this.citationStyle, this.existing, this.viewOnly = false});

  final String citationStyle;
  final GuidedSource? existing;
  final bool viewOnly;

  @override
  ConsumerState<FieldworkPage> createState() => _FieldworkPageState();
}

class _FieldworkPageState extends ConsumerState<FieldworkPage> {
  late final Map<String, dynamic> _m = widget.existing?.fieldworkMeta ?? const {};
  late String _type = _m['researchType'] as String? ?? 'survey';
  late DateTime? _date = DateTime.tryParse(_m['dateConducted'] as String? ?? '');
  late final _title = TextEditingController(text: _m['title'] as String? ?? widget.existing?.title ?? '');
  late final _researcher = TextEditingController(text: _m['researcherName'] as String? ?? widget.existing?.author ?? '');
  late final _location = TextEditingController(text: _m['location'] as String? ?? '');
  late final _participants = TextEditingController(text: _m['participants'] as String? ?? '');
  late final _method = TextEditingController(text: _m['methodSummary'] as String? ?? '');
  late final _findings = TextEditingController(text: _m['keyFindings'] as String? ?? '');
  late final _notes = TextEditingController(text: _m['notes'] as String? ?? '');

  /// Every type's own fields, kept while the type changes (as on the web).
  late final Map<String, TextEditingController> _custom = {
    for (final t in fieldworkTypes)
      for (final (key, _, _) in t.fields) key: TextEditingController(text: (_m['customFields'] as Map?)?[key] as String? ?? ''),
  };
  late String _citation = _m['citationPreview'] as String? ?? '';
  String? _error;
  bool _saving = false;
  bool _tried = false;

  bool get _ro => widget.viewOnly;
  FieldworkType get _kind => fieldworkTypeOf(_type);
  String get _dateText => _date == null
      ? ''
      : '${_date!.year.toString().padLeft(4, '0')}-${_date!.month.toString().padLeft(2, '0')}-${_date!.day.toString().padLeft(2, '0')}';

  @override
  void dispose() {
    for (final c in [_title, _researcher, _location, _participants, _method, _findings, _notes, ..._custom.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickType() async {
    if (_ro) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        builder: (context, scroll) => ListView(
          controller: scroll,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Research type', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final t in fieldworkTypes)
              ListTile(
                leading: Icon(t.id == _type ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: t.id == _type ? GgTokens.red : null),
                title: Text(t.label),
                subtitle: Text(t.desc),
                onTap: () => Navigator.pop(context, t.id),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _type = picked);
    }
  }

  Future<void> _pickDate() async {
    if (_ro) return;
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(now.year - 30),
      lastDate: DateTime(now.year + 1, 12, 31),
    );
    if (d != null && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _date = d);
    }
  }

  Future<void> _save() async {
    if (_ro) {
      Navigator.pop(context);
      return;
    }
    if (_title.text.trim().isEmpty || _date == null || _method.text.trim().isEmpty) {
      HapticFeedback.heavyImpact();
      setState(() {
        _tried = true;
        _error = 'Title / topic, date conducted, and method summary are required.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final kind = _kind;
    final custom = {
      for (final (key, label, _) in kind.fields)
        if (_custom[key]!.text.trim().isNotEmpty) key: (label, _custom[key]!.text.trim()),
    };
    String citation;
    try {
      citation = await ref.read(guidedApiProvider).citation('FIELDWORK_CITATION', {
        'citationStyle': widget.citationStyle,
        'researchType': kind.label,
        'title': _title.text.trim(),
        'dateConducted': _dateText,
        'researcherName': _researcher.text.trim(),
        'location': _location.text.trim(),
        'participants': _participants.text.trim(),
        'methodSummary': _method.text.trim(),
        'keyFindings': _findings.text.trim(),
        'notes': _notes.text.trim(),
        'customFields': {for (final e in custom.values) e.$1: e.$2},
      });
    } on GuidedApiException catch (e) {
      citation = fallbackFieldworkCitation(
        type: kind,
        title: _title.text,
        date: _dateText,
        researcher: _researcher.text,
        location: _location.text,
      );
      if (mounted) setState(() => _error = '${e.message} Using the template citation.');
    }
    if (!mounted) return;
    setState(() {
      _citation = citation;
      _saving = false;
    });
    HapticFeedback.mediumImpact();
    Navigator.pop(
      context,
      GuidedSource({
        'url': 'fieldwork://${Uri.encodeComponent(_title.text.trim())}',
        'status': 'scraped',
        'manualSourceType': 'fieldwork',
        'title': _title.text.trim(),
        'author': _researcher.text.trim().isEmpty ? 'Unknown Researcher' : _researcher.text.trim(),
        'publishedYear': _dateText,
        'publisher': _location.text.trim().isEmpty ? kind.label : _location.text.trim(),
        'fullContent': [_method.text.trim(), _findings.text.trim(), _notes.text.trim()].where((x) => x.isNotEmpty).join('\n\n'),
        'fieldworkMeta': {
          'researchType': _type,
          'title': _title.text.trim(),
          'dateConducted': _dateText,
          'researcherName': _researcher.text.trim(),
          'location': _location.text.trim(),
          'participants': _participants.text.trim(),
          'methodSummary': _method.text.trim(),
          'keyFindings': _findings.text.trim(),
          'notes': _notes.text.trim(),
          'customFields': {for (final e in custom.entries) e.key: e.value.$2},
          'citationPreview': citation,
        },
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final kind = _kind;
        final ro = _ro;
        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(
            backgroundColor: scheme.surface,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
            title: Text(ro ? 'Fieldwork entry' : (widget.existing == null ? 'New fieldwork entry' : 'Edit fieldwork entry'), style: theme.textTheme.titleMedium),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      Text(
                        'Document your primary research and let Spoonie craft the citation automatically.',
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      const GgSection(title: 'Research type'),
                      Material(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: _pickType,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(kind.label, style: theme.textTheme.titleSmall),
                                      Text(kind.desc, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                                if (!ro) Icon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const GgSection(title: 'Basic information'),
                      GgField(
                        controller: _title,
                        label: 'Title / topic *',
                        hint: 'e.g. Social Media Influence on Productivity',
                        readOnly: ro,
                        error: _tried && _title.text.trim().isEmpty ? 'Add a title' : null,
                      ),
                      const SizedBox(height: 10),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: _pickDate,
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Date conducted *',
                              errorText: _tried && _date == null ? 'Pick the date' : null,
                              prefixIcon: const Icon(Icons.event_outlined),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
                            ),
                            child: Text(_date == null ? 'Pick a date' : _dateText, style: theme.textTheme.bodyLarge),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      GgField(controller: _researcher, label: 'Researcher / recorder', hint: 'Who conducted or documented this?', readOnly: ro),
                      const SizedBox(height: 10),
                      GgField(controller: _location, label: 'Location', hint: 'City, site, classroom, Zoom...', readOnly: ro),
                      const SizedBox(height: 10),
                      GgField(controller: _participants, label: 'Participants / subjects', hint: 'Who was involved?', readOnly: ro),
                      GgSection(title: 'Entry type', caption: kind.label),
                      AnimatedSwitcher(
                        duration: ggMotion(context, const Duration(milliseconds: 260)),
                        child: Column(
                          key: ValueKey(_type),
                          children: [
                            for (final (key, label, hint) in kind.fields) ...[
                              GgField(controller: _custom[key]!, label: label, hint: hint, readOnly: ro),
                              const SizedBox(height: 10),
                            ],
                          ],
                        ),
                      ),
                      const GgSection(title: 'Research details'),
                      GgField(
                        controller: _method,
                        label: 'Method summary *',
                        hint: 'Describe how you conducted this research...',
                        minLines: 3,
                        maxLines: 8,
                        readOnly: ro,
                        error: _tried && _method.text.trim().isEmpty ? 'Describe the method' : null,
                      ),
                      const SizedBox(height: 10),
                      GgField(controller: _findings, label: 'Key findings', hint: 'Main findings, observations, or outcomes...', minLines: 3, maxLines: 8, readOnly: ro),
                      const SizedBox(height: 10),
                      GgField(controller: _notes, label: 'Notes', hint: 'Optional reflection or supporting notes...', minLines: 2, maxLines: 6, readOnly: ro),
                      if (_citation.isNotEmpty) ...[
                        const GgSection(title: 'Citation'),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
                          child: SelectableText(_citation, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: GgNotice(text: _error!)),
                      GgPrimaryButton(
                        label: ro ? 'Done' : (_saving ? 'Saving entry...' : 'Save entry'),
                        icon: Icons.check_rounded,
                        busy: _saving,
                        onPressed: _save,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
