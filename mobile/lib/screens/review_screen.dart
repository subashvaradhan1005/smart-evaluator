import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.initialAnswer,
  });

  final AnswerDetail initialAnswer;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late AnswerDetail _answer;
  late TextEditingController _transcriptCtrl;
  bool _busy = false;
  bool _evidenceExpanded = true;
  bool _transcriptExpanded = false;
  bool _photoExpanded = false;
  bool _showRawTranscript = false;

  @override
  void initState() {
    super.initState();
    _answer = widget.initialAnswer;
    _transcriptCtrl = TextEditingController(text: _answer.activeTranscript);
    // Table 8: open evidence & transcript automatically when flagged.
    if (_answer.hasFlags) {
      _evidenceExpanded = true;
      _transcriptExpanded = true;
    }
  }

  @override
  void dispose() {
    _transcriptCtrl.dispose();
    super.dispose();
  }

  bool get _hasUnsavedTranscriptChanges =>
      _transcriptCtrl.text.trim() != _answer.activeTranscript.trim();

  void _applyUpdatedAnswer(AnswerDetail updated) {
    setState(() {
      _answer = updated;
      _transcriptCtrl.text = updated.activeTranscript;
      if (updated.hasFlags) {
        _evidenceExpanded = true;
        _transcriptExpanded = true;
      }
    });
  }

  Future<void> _acceptProposed() async {
    if (_hasUnsavedTranscriptChanges && _transcriptCtrl.text.trim().isNotEmpty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Unsaved Transcript Edits'),
          content: const Text(
            'You edited the OCR transcript without re-evaluating. Would you like to save & re-evaluate first, or discard edits and accept the current proposed mark?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('discard'),
              child: const Text('Accept Without Saving'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('save'),
              child: const Text('Save & Re-evaluate'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null || choice == 'cancel') return;
      if (choice == 'save') {
        await _saveTranscriptAndReeval();
        return;
      }
    }

    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      final updated = await app.api.patchAnswer(
        answerId: _answer.answerId,
        accept: true,
      );
      if (!mounted) return;
      app.notifyWorkspaceChanged();
      _applyUpdatedAnswer(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.green,
          content: Text(
            'Confirmed ${formatMarks(updated.effectiveMark)} / ${formatMarks(updated.maxMarks)} marks.',
          ),
        ),
      );
      Navigator.of(context).pop(updated);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showOverrideDialog() async {
    final chosen = await showDialog<double>(
      context: context,
      builder: (_) => _OverrideMarkDialog(
        proposedMark: _answer.proposedMark,
        effectiveMark: _answer.effectiveMark,
        maxMarks: _answer.maxMarks,
      ),
    );
    if (chosen == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      final updated = await app.api.patchAnswer(
        answerId: _answer.answerId,
        finalMark: chosen,
      );
      if (!mounted) return;
      app.notifyWorkspaceChanged();
      _applyUpdatedAnswer(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.navy,
          content: Text(
            'Overridden to ${formatMarks(updated.effectiveMark)} / ${formatMarks(updated.maxMarks)} marks (proposal preserved).',
          ),
        ),
      );
      Navigator.of(context).pop(updated);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveTranscriptAndReeval() async {
    final text = _transcriptCtrl.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transcript cannot be empty.')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      final updated = await app.api.patchAnswer(
        answerId: _answer.answerId,
        correctedTranscript: text,
      );
      if (!mounted) return;
      app.notifyWorkspaceChanged();
      _applyUpdatedAnswer(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.teal,
          content: Text('Transcript saved & answer re-evaluated.'),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetToRawTranscript() async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      final updated = await app.api.patchAnswer(
        answerId: _answer.answerId,
        resetTranscript: true,
      );
      if (!mounted) return;
      app.notifyWorkspaceChanged();
      _applyUpdatedAnswer(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Reverted to original raw OCR transcript & re-evaluated.'),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reevaluateOnly() async {
    setState(() => _busy = true);
    try {
      final app = context.read<AppState>();
      final updated = await app.api.reevaluateAnswer(_answer.answerId);
      if (!mounted) return;
      app.notifyWorkspaceChanged();
      _applyUpdatedAnswer(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Re-evaluated against latest rubric.')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openFullScreenPhoto(String imageUrl, Map<String, String> headers) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: Text('${_answer.studentRollNo} · Answer Photo'),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5.0,
              child: Image.network(
                imageUrl,
                headers: headers,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final imageUrl = app.api.resolveImageUrl(_answer.imageUrl);
    final imageHeaders = app.api.imageAuthHeaders;

    final statusColor = _answer.isConfirmed
        ? AppColors.green
        : (_answer.isOverridden ? AppColors.navy : AppColors.amber);
    final statusBg = _answer.isConfirmed
        ? AppColors.greenSoft
        : (_answer.isOverridden ? const Color(0xFFE2E8F0) : AppColors.amberSoft);
    final statusLabel = _answer.isConfirmed
        ? 'CONFIRMED'
        : (_answer.isOverridden ? 'FINAL · OVERRIDDEN' : 'PROPOSED');

    return Scaffold(
      appBar: AppBar(
        title: Text('${_answer.studentRollNo} · ${_answer.studentName}'),
        actions: [
          IconButton(
            tooltip: 'Re-evaluate with latest rubric',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _busy ? null : _reevaluateOnly,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 100),
        children: [
          // Headline mark summary card
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StatusBadge(
                            label: statusLabel,
                            color: statusColor,
                            backgroundColor: statusBg,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _answer.questionText,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (_answer.isOverridden) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Original proposed mark: ${formatMarks(_answer.proposedMark)} / ${formatMarks(_answer.maxMarks)}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        MarkBadge(
                          awarded: _answer.effectiveMark,
                          maxMarks: _answer.maxMarks,
                          large: true,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'marks',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    Text(
                      'OCR conf: ${(_answer.ocrConfidence * 100).round()}%',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _answer.ocrConfidence < 0.7
                            ? AppColors.amber
                            : AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      'Lines: ${_answer.lineCount}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Prominent Flag Alert Banner (Table 8)
          if (_answer.hasFlags) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.amberSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFCD34D)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.flag_rounded,
                        color: AppColors.amber,
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Review Recommended — Flagged',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.amber,
                        ),
                      ),
                    ],
                  ),
                  if (_answer.flags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _answer.flags
                          .map((code) => FlagChip(code: code))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Collapsible Evidence section
          _SectionCard(
            title: 'Evidence Breakdown (${_answer.pointMatches.length})',
            icon: Icons.fact_check_outlined,
            expanded: _evidenceExpanded,
            onToggle: () =>
                setState(() => _evidenceExpanded = !_evidenceExpanded),
            child: _answer.pointMatches.isEmpty
                ? const Text(
                    'No rubric point matches recorded.',
                    style: TextStyle(color: AppColors.textMuted),
                  )
                : Column(
                    children: _answer.pointMatches
                        .map((m) => PointMatchCard(match: m))
                        .toList(),
                  ),
          ),

          const SizedBox(height: 10),

          // Collapsible Transcript section (editable)
          _SectionCard(
            title: _answer.correctedTranscript != null
                ? 'Transcript (Edited)'
                : 'Transcript',
            icon: Icons.text_snippet_outlined,
            expanded: _transcriptExpanded,
            onToggle: () =>
                setState(() => _transcriptExpanded = !_transcriptExpanded),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _transcriptCtrl,
                  minLines: 3,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    labelText: 'OCR Transcript (editable)',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 8),
                const Row(
                  children: [
                    Icon(
                      Icons.history_edu_outlined,
                      size: 15,
                      color: AppColors.textMuted,
                    ),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Raw OCR transcript is preserved unchanged.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_answer.correctedTranscript != null) ...[
                  Row(
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 32),
                        ),
                        onPressed: () {
                          setState(() {
                            _showRawTranscript = !_showRawTranscript;
                          });
                        },
                        child: Text(
                          _showRawTranscript
                              ? 'Hide raw OCR'
                              : 'View raw OCR',
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.coral,
                          minimumSize: const Size(0, 32),
                        ),
                        onPressed: _busy ? null : _resetToRawTranscript,
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: const Text('Reset to Raw'),
                      ),
                    ],
                  ),
                  if (_showRawTranscript)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        _answer.rawTranscript,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _saveTranscriptAndReeval,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text('Save & Re-evaluate'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Collapsible Original Photo section with pinch-to-zoom
          _SectionCard(
            title: 'Original Answer Photo (Pinch to Zoom)',
            icon: Icons.image_outlined,
            expanded: _photoExpanded,
            onToggle: () => setState(() => _photoExpanded = !_photoExpanded),
            child: _answer.imageUrl.isEmpty
                ? const Text(
                    'No photo URL available.',
                    style: TextStyle(color: AppColors.textMuted),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          constraints: const BoxConstraints(maxHeight: 340),
                          color: const Color(0xFFE2E8F0),
                          child: InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 4.5,
                            child: Image.network(
                              imageUrl,
                              headers: imageHeaders,
                              fit: BoxFit.contain,
                              loadingBuilder: (ctx, child, progress) {
                                if (progress == null) return child;
                                return const SizedBox(
                                  height: 180,
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                );
                              },
                              errorBuilder: (_, __, ___) => const SizedBox(
                                height: 140,
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.broken_image_outlined,
                                        color: AppColors.textMuted,
                                        size: 32,
                                      ),
                                      SizedBox(height: 6),
                                      Text(
                                        'Could not load photo from server.',
                                        style: TextStyle(
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            _openFullScreenPhoto(imageUrl, imageHeaders),
                        icon: const Icon(Icons.fullscreen_rounded, size: 18),
                        label: const Text('Full Screen Zoom'),
                      ),
                    ],
                  ),
          ),
        ],
      ),

      // Sticky bottom action bar: Override + 1-tap Accept
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 50),
                  ),
                  onPressed: _busy ? null : _showOverrideDialog,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Override'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.green,
                    minimumSize: const Size(0, 50),
                  ),
                  onPressed: _busy ? null : _acceptProposed,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    'Accept ${formatMarks(_answer.proposedMark)}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final String title;
  final IconData icon;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: AppColors.navy),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(14),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

class _OverrideMarkDialog extends StatefulWidget {
  const _OverrideMarkDialog({
    required this.proposedMark,
    required this.effectiveMark,
    required this.maxMarks,
  });

  final double proposedMark;
  final double effectiveMark;
  final double maxMarks;

  @override
  State<_OverrideMarkDialog> createState() => _OverrideMarkDialogState();
}

class _OverrideMarkDialogState extends State<_OverrideMarkDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _markCtrl;

  @override
  void initState() {
    super.initState();
    _markCtrl = TextEditingController(text: formatMarks(widget.effectiveMark));
  }

  @override
  void dispose() {
    _markCtrl.dispose();
    super.dispose();
  }

  void _adjustBy(double delta) {
    final cur = double.tryParse(_markCtrl.text.trim()) ?? widget.effectiveMark;
    final clamped = (cur + delta).clamp(0.0, widget.maxMarks);
    _markCtrl.text = formatMarks(clamped);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Override Final Mark'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Proposed mark: ${formatMarks(widget.proposedMark)} / ${formatMarks(widget.maxMarks)}',
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _markCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Final Mark (0 to ${formatMarks(widget.maxMarks)})',
              ),
              validator: (v) {
                final d = double.tryParse(v?.trim() ?? '');
                if (d == null || d < 0) return 'Enter a valid mark >= 0';
                if (d > widget.maxMarks) {
                  return 'Cannot exceed ${formatMarks(widget.maxMarks)}';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: const Text('0'),
                  onPressed: () => _markCtrl.text = '0',
                ),
                ActionChip(
                  label: const Text('-0.5'),
                  onPressed: () => _adjustBy(-0.5),
                ),
                ActionChip(
                  label: const Text('+0.5'),
                  onPressed: () => _adjustBy(0.5),
                ),
                ActionChip(
                  label: Text('Max (${formatMarks(widget.maxMarks)})'),
                  onPressed: () =>
                      _markCtrl.text = formatMarks(widget.maxMarks),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.of(context).pop(double.parse(_markCtrl.text.trim()));
          },
          child: const Text('Save Override'),
        ),
      ],
    );
  }
}
