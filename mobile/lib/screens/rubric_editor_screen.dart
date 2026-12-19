import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class RubricEditorScreen extends StatefulWidget {
  const RubricEditorScreen({
    super.key,
    required this.question,
  });

  final Question question;

  @override
  State<RubricEditorScreen> createState() => _RubricEditorScreenState();
}

class _RubricEditorScreenState extends State<RubricEditorScreen> {
  RubricBundle? _bundle;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRubric();
  }

  Future<void> _loadRubric() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bundle =
          await context.read<AppState>().api.getRubric(widget.question.questionId);
      if (!mounted) return;
      setState(() {
        _bundle = bundle;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _openPointSheet({
    RubricPoint? existing,
    bool defaultDistractor = false,
    int? defaultParentId,
  }) async {
    final concepts = (_bundle?.rubricPoints ?? const <RubricPoint>[])
        .where((p) => !p.isDistractor && p.pointId != existing?.pointId)
        .toList();

    final textCtrl = TextEditingController(text: existing?.text ?? '');
    final marksCtrl = TextEditingController(
      text: existing != null && !existing.isDistractor
          ? formatMarks(existing.marks)
          : '1',
    );
    final keywordsCtrl = TextEditingController(
      text: existing?.keywords.join(', ') ?? '',
    );
    bool isDistractor = existing?.isDistractor ?? defaultDistractor;
    int? parentPointId = existing?.parentPointId ?? defaultParentId;
    if (parentPointId != null && !concepts.any((c) => c.pointId == parentPointId)) {
      parentPointId = null;
    }

    final formKey = GlobalKey<FormState>();
    bool saving = false;
    String? error;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, bottomInset + 20),
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          existing == null
                              ? 'Add Rubric Point'
                              : 'Edit Rubric Point',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Distractor toggle
                    Container(
                      decoration: BoxDecoration(
                        color: isDistractor
                            ? AppColors.redSoft
                            : AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isDistractor
                              ? const Color(0xFFFCA5A5)
                              : AppColors.border,
                        ),
                      ),
                      child: SwitchListTile(
                        title: const Text(
                          'Distractor (wrong / reversed concept)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: const Text(
                          'Awards 0 marks if student answer matches this closer than the concept.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: isDistractor,
                        activeThumbColor: AppColors.red,
                        onChanged: (val) {
                          setState(() {
                            isDistractor = val;
                          });
                        },
                      ),
                    ),
                    const SizedBox(height: 14),

                    TextFormField(
                      controller: textCtrl,
                      minLines: 2,
                      maxLines: 3,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: isDistractor
                            ? 'Distractor Statement'
                            : 'Concept / Expected Point',
                        hintText: isDistractor
                            ? 'e.g. Movement of solute particles'
                            : 'e.g. Movement of water or solvent',
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter description text'
                          : null,
                    ),
                    const SizedBox(height: 12),

                    if (isDistractor) ...[
                      DropdownButtonFormField<int?>(
                        key: ValueKey<int?>(parentPointId),
                        initialValue: parentPointId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Linked Concept (optional)',
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('Any concept in this question'),
                          ),
                          ...concepts.map(
                            (c) => DropdownMenuItem<int?>(
                              value: c.pointId,
                              child: Text(
                                c.text,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          setState(() {
                            parentPointId = val;
                          });
                        },
                      ),
                    ] else ...[
                      TextFormField(
                        controller: marksCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Marks',
                          hintText: '1',
                        ),
                        validator: (v) {
                          if (isDistractor) return null;
                          final d = double.tryParse(v?.trim() ?? '');
                          if (d == null || d <= 0) {
                            return 'Enter marks > 0';
                          }
                          return null;
                        },
                      ),
                    ],
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: keywordsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Keywords (optional, comma-separated)',
                        hintText: 'e.g. water, solvent',
                      ),
                    ),

                    if (error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        error!,
                        style: const TextStyle(
                          color: AppColors.red,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),

                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            isDistractor ? AppColors.red : AppColors.teal,
                      ),
                      onPressed: saving
                          ? null
                          : () async {
                              if (!(formKey.currentState?.validate() ?? false)) {
                                return;
                              }
                              setState(() {
                                saving = true;
                                error = null;
                              });
                              final keywords = keywordsCtrl.text
                                  .split(',')
                                  .map((k) => k.trim())
                                  .where((k) => k.isNotEmpty)
                                  .toList();
                              final marks = isDistractor
                                  ? 0.0
                                  : double.parse(marksCtrl.text.trim());
                              try {
                                final api = context.read<AppState>().api;
                                Map<String, dynamic> resp;
                                if (existing == null) {
                                  resp = await api.createRubricPoint(
                                    questionId: widget.question.questionId,
                                    text: textCtrl.text,
                                    marks: marks,
                                    keywords: keywords,
                                    isDistractor: isDistractor,
                                    parentPointId: parentPointId,
                                  );
                                } else {
                                  resp = await api.updateRubricPoint(
                                    pointId: existing.pointId,
                                    text: textCtrl.text,
                                    marks: marks,
                                    keywords: keywords,
                                    isDistractor: isDistractor,
                                    parentPointId: parentPointId,
                                  );
                                }
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  context.read<AppState>().notifyWorkspaceChanged();
                                }
                                await _loadRubric();
                                final warning = resp['warning']?.toString();
                                if (mounted &&
                                    warning != null &&
                                    warning.trim().isNotEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: AppColors.amber,
                                      content: Text(warning),
                                    ),
                                  );
                                }
                              } on ApiException catch (e) {
                                if (!ctx.mounted) return;
                                setState(() {
                                  saving = false;
                                  error = e.message;
                                });
                              }
                            },
                      child: saving
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              existing == null
                                  ? (isDistractor
                                      ? 'Add Distractor'
                                      : 'Add Concept')
                                  : 'Save Changes',
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    textCtrl.dispose();
    marksCtrl.dispose();
    keywordsCtrl.dispose();
  }

  Future<void> _deletePoint(RubricPoint point) async {
    final ok = await showConfirmDialog(
      context,
      title: point.isDistractor ? 'Delete Distractor?' : 'Delete Concept?',
      message: 'Remove "${point.text}" from this rubric?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final app = context.read<AppState>();
      await app.api.deleteRubricPoint(point.pointId);
      app.notifyWorkspaceChanged();
      await _loadRubric();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _openDryRunSandbox() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => _DryRunSandboxSheet(questionId: widget.question.questionId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _bundle?.question ?? widget.question;
    final allPoints = _bundle?.rubricPoints ?? const <RubricPoint>[];
    final concepts = allPoints.where((p) => !p.isDistractor).toList();
    final distractors = allPoints.where((p) => p.isDistractor).toList();
    final unlinkedDistractors = distractors
        .where((d) =>
            d.parentPointId == null ||
            !concepts.any((c) => c.pointId == d.parentPointId))
        .toList();

    final sum = _bundle?.nonDistractorSum ?? 0.0;
    final exceeds = _bundle?.exceedsMax ?? (sum > q.maxMarks);
    final ratio = q.maxMarks > 0 ? (sum / q.maxMarks).clamp(0.0, 1.0) : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text('Rubric · Q${q.number}'),
        actions: [
          if (concepts.isNotEmpty)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: _openDryRunSandbox,
              icon: const Icon(Icons.science_outlined, size: 18),
              label: const Text('Test Rubric'),
            ),
        ],
      ),
      body: Column(
        children: [
          // Question header & live sum bar
          Container(
            width: double.infinity,
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  q.text,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      'Rubric Total: ${formatMarks(sum)} / ${formatMarks(q.maxMarks)} marks',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: exceeds ? AppColors.amber : AppColors.teal,
                      ),
                    ),
                    const Spacer(),
                    if (exceeds)
                      const StatusBadge(
                        label: 'EXCEEDS MAX',
                        color: AppColors.amber,
                        backgroundColor: AppColors.amberSoft,
                        icon: Icons.warning_amber_rounded,
                      )
                    else if (concepts.isNotEmpty &&
                        (sum - q.maxMarks).abs() < 0.001)
                      const StatusBadge(
                        label: 'BALANCED',
                        color: AppColors.green,
                        backgroundColor: AppColors.greenSoft,
                        icon: Icons.check_circle_outline,
                      ),
                  ],
                ),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 7,
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      exceeds ? AppColors.amber : AppColors.teal,
                    ),
                  ),
                ),
                if (exceeds) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppColors.amberSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: AppColors.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _bundle?.warning ??
                                'Concept marks exceed max marks. Totals will be capped at ${formatMarks(q.maxMarks)} during grading.',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.amber,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(),

          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppColors.red),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: _loadRubric,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : concepts.isEmpty && distractors.isEmpty
                        ? EmptyStateView(
                            icon: Icons.rule_rounded,
                            title: 'No rubric points yet',
                            subtitle:
                                'Add expected concept points and optional distractors to catch reversed answers.',
                            actionLabel: 'Add Concept Point',
                            onAction: () => _openPointSheet(),
                          )
                        : RefreshIndicator(
                            onRefresh: _loadRubric,
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 96),
                              children: [
                                ...concepts.map((concept) {
                                  final linked = distractors
                                      .where((d) => d.parentPointId == concept.pointId)
                                      .toList();
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: AppCard(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 9,
                                                  vertical: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.tealSoft,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  '${formatMarks(concept.marks)} m',
                                                  style: const TextStyle(
                                                    color: AppColors.teal,
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 12.5,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  concept.text,
                                                  style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.textPrimary,
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Edit concept',
                                                icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 20,
                                                  color: AppColors.textSecondary,
                                                ),
                                                onPressed: () =>
                                                    _openPointSheet(existing: concept),
                                              ),
                                              IconButton(
                                                tooltip: 'Delete concept',
                                                icon: const Icon(
                                                  Icons.delete_outline,
                                                  size: 20,
                                                  color: AppColors.textMuted,
                                                ),
                                                onPressed: () =>
                                                    _deletePoint(concept),
                                              ),
                                            ],
                                          ),
                                          if (concept.keywords.isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 6,
                                              children: concept.keywords
                                                  .map(
                                                    (kw) => Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            const Color(0xFFE2E8F0),
                                                        borderRadius:
                                                            BorderRadius.circular(12),
                                                      ),
                                                      child: Text(
                                                        kw,
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight: FontWeight.w600,
                                                          color: AppColors.navy,
                                                        ),
                                                      ),
                                                    ),
                                                  )
                                                  .toList(),
                                            ),
                                          ],
                                          if (linked.isNotEmpty) ...[
                                            const SizedBox(height: 10),
                                            ...linked.map(
                                              (d) => Padding(
                                                padding: const EdgeInsets.only(
                                                  left: 14,
                                                  top: 6,
                                                ),
                                                child: _DistractorRow(
                                                  distractor: d,
                                                  onEdit: () =>
                                                      _openPointSheet(existing: d),
                                                  onDelete: () => _deletePoint(d),
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 6),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: TextButton.icon(
                                              style: TextButton.styleFrom(
                                                foregroundColor: AppColors.coral,
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                minimumSize: const Size(0, 32),
                                              ),
                                              onPressed: () => _openPointSheet(
                                                defaultDistractor: true,
                                                defaultParentId: concept.pointId,
                                              ),
                                              icon: const Icon(
                                                Icons.block_outlined,
                                                size: 15,
                                              ),
                                              label: const Text(
                                                'Add distractor for this concept',
                                                style: TextStyle(fontSize: 12.5),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                                if (unlinkedDistractors.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 6,
                                    ),
                                    child: Text(
                                      'GENERAL DISTRACTORS (checked against all concepts)',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textMuted,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                  ...unlinkedDistractors.map(
                                    (d) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _DistractorRow(
                                        distractor: d,
                                        onEdit: () => _openPointSheet(existing: d),
                                        onDelete: () => _deletePoint(d),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openPointSheet(),
        icon: const Icon(Icons.add),
        label: const Text('Add Point'),
      ),
    );
  }
}

class _DistractorRow extends StatelessWidget {
  const _DistractorRow({
    required this.distractor,
    required this.onEdit,
    required this.onDelete,
  });

  final RubricPoint distractor;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: AppColors.redSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const StatusBadge(
                  label: 'DISTRACTOR · 0 marks',
                  color: AppColors.red,
                  backgroundColor: Colors.white,
                  icon: Icons.block_rounded,
                ),
                const SizedBox(height: 5),
                Text(
                  distractor.text,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (distractor.keywords.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Keywords: ${distractor.keywords.join(', ')}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit distractor',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(
              Icons.edit_outlined,
              size: 18,
              color: AppColors.textSecondary,
            ),
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: 'Delete distractor',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: AppColors.red,
            ),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _DryRunSandboxSheet extends StatefulWidget {
  const _DryRunSandboxSheet({required this.questionId});

  final int questionId;

  @override
  State<_DryRunSandboxSheet> createState() => _DryRunSandboxSheetState();
}

class _DryRunSandboxSheetState extends State<_DryRunSandboxSheet> {
  final _sampleCtrl = TextEditingController();
  RubricDryRunResult? _dryRun;
  bool _running = false;
  String? _error;

  @override
  void dispose() {
    _sampleCtrl.dispose();
    super.dispose();
  }

  Future<void> _runPreview() async {
    if (_sampleCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Enter sample student text to test.');
      return;
    }
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final res = await context.read<AppState>().api.dryRunRubric(
            questionId: widget.questionId,
            transcript: _sampleCtrl.text,
          );
      if (!mounted) return;
      setState(() {
        _dryRun = res;
        _running = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) => Padding(
        padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 16),
        child: ListView(
          controller: scrollCtrl,
          children: [
            Row(
              children: [
                const Icon(Icons.science_outlined, color: AppColors.teal),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Test Rubric Sandbox',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Text(
              'Type any sample student answer to preview cosine similarities, distractors, and negation detection before scanning scripts.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _sampleCtrl,
              minLines: 3,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Sample Student Transcript',
                hintText:
                    'e.g. Water moves across a semi-permeable membrane from high to low solute concentration.',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _running ? null : _runPreview,
              icon: _running
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(_running ? 'Evaluating…' : 'Run Preview'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: AppColors.red, fontSize: 13),
              ),
            ],
            if (_dryRun != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text(
                    'Preview Proposed Mark:',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  MarkBadge(
                    awarded: _dryRun!.proposedMark,
                    maxMarks: _dryRun!.maxMarks,
                  ),
                ],
              ),
              if (_dryRun!.flags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _dryRun!.flags
                      .map((f) => FlagChip(code: f, compact: true))
                      .toList(),
                ),
              ],
              const SizedBox(height: 12),
              ..._dryRun!.pointMatches.map((m) => PointMatchCard(match: m)),
            ],
          ],
        ),
      ),
    );
  }
}
