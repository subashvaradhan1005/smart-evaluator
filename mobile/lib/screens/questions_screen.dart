import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'capture_screen.dart';
import 'results_screen.dart';
import 'rubric_editor_screen.dart';

class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({
    super.key,
    required this.exam,
    this.embedded = false,
    this.onCaptureQuestion,
    this.workspaceVersion = 0,
  });

  final Exam exam;
  final bool embedded;
  final void Function(Question question)? onCaptureQuestion;
  final int workspaceVersion;

  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  List<Question> _questions = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadQuestions();
  }

  @override
  void didUpdateWidget(covariant QuestionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.workspaceVersion != oldWidget.workspaceVersion) {
      _loadQuestions();
    }
  }

  Future<void> _loadQuestions() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await app.api.getQuestions(widget.exam.examId);
      await app.storage.cacheQuestions(widget.exam.examId, list);
      if (!mounted) return;
      setState(() {
        _questions = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      final cached = await app.storage.loadCachedQuestions(widget.exam.examId);
      if (!mounted) return;
      setState(() {
        _questions = cached;
        _error = cached.isEmpty ? e.message : 'Offline — showing cached questions.';
        _loading = false;
      });
    }
  }

  Future<void> _showQuestionDialog({Question? existing}) async {
    final nextNum = _questions.isEmpty
        ? 1
        : (_questions.map((q) => q.number).reduce((a, b) => a > b ? a : b) + 1);
    final numCtrl = TextEditingController(
      text: (existing?.number ?? nextNum).toString(),
    );
    final textCtrl = TextEditingController(text: existing?.text ?? '');
    final marksCtrl = TextEditingController(
      text: existing != null ? formatMarks(existing.maxMarks) : '3',
    );
    final formKey = GlobalKey<FormState>();
    bool saving = false;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? 'Add Question' : 'Edit Question'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: numCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Q. No.',
                          ),
                          validator: (v) {
                            final parsed = int.tryParse(v?.trim() ?? '');
                            if (parsed == null || parsed <= 0) {
                              return 'Invalid #';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: marksCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Max Marks',
                          ),
                          validator: (v) {
                            final parsed = double.tryParse(v?.trim() ?? '');
                            if (parsed == null || parsed <= 0) {
                              return 'Enter > 0';
                            }
                            return null;
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: textCtrl,
                    minLines: 2,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Question Text',
                      hintText: 'e.g. Define osmosis and mention one example.',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Enter question text' : null,
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: const TextStyle(color: AppColors.red, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!(formKey.currentState?.validate() ?? false)) return;
                      setState(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        final app = context.read<AppState>();
                        if (existing == null) {
                          await app.api.createQuestion(
                            examId: widget.exam.examId,
                            number: int.parse(numCtrl.text.trim()),
                            text: textCtrl.text,
                            maxMarks: double.parse(marksCtrl.text.trim()),
                          );
                        } else {
                          await app.api.updateQuestion(
                            questionId: existing.questionId,
                            number: int.parse(numCtrl.text.trim()),
                            text: textCtrl.text,
                            maxMarks: double.parse(marksCtrl.text.trim()),
                          );
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        app.notifyWorkspaceChanged();
                        await _loadQuestions();
                      } on ApiException catch (e) {
                        if (!ctx.mounted) return;
                        setState(() {
                          saving = false;
                          error = e.message;
                        });
                      }
                    },
              child: Text(existing == null ? 'Add' : 'Save'),
            ),
          ],
        ),
      ),
    );

    numCtrl.dispose();
    textCtrl.dispose();
    marksCtrl.dispose();
  }

  Future<void> _deleteQuestion(Question q) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete Question ${q.number}?',
      message: 'This deletes its rubric points and evaluated answers.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final app = context.read<AppState>();
      await app.api.deleteQuestion(q.questionId);
      app.notifyWorkspaceChanged();
      await _loadQuestions();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _openRubric(Question q) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RubricEditorScreen(question: q),
      ),
    );
    if (mounted) _loadQuestions();
  }

  void _openCapture(Question q) {
    if (widget.onCaptureQuestion != null) {
      widget.onCaptureQuestion!(q);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CaptureScreen(
          exam: widget.exam,
          initialQuestionId: q.questionId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = Column(
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            color: AppColors.amberSoft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                const Icon(Icons.info_outline, size: 16, color: AppColors.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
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
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadQuestions,
            child: _loading && _questions.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _questions.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 360,
                            child: EmptyStateView(
                              icon: Icons.help_outline_rounded,
                              title: 'No questions yet',
                              subtitle:
                                  'Add exam questions and define their marking rubrics and distractors.',
                              actionLabel: 'Add Question',
                              onAction: _showQuestionDialog,
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 92),
                        itemCount: _questions.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final q = _questions[index];
                          final hasRubric = q.rubricCount > 0;
                          final badgeColor = !hasRubric
                              ? AppColors.red
                              : (q.rubricExceedsMax
                                  ? AppColors.amber
                                  : AppColors.green);
                          final badgeBg = !hasRubric
                              ? AppColors.redSoft
                              : (q.rubricExceedsMax
                                  ? AppColors.amberSoft
                                  : AppColors.greenSoft);
                          final badgeText = !hasRubric
                              ? 'NO RUBRIC'
                              : (q.rubricExceedsMax
                                  ? 'EXCEEDS MAX (${formatMarks(q.rubricSum)})'
                                  : 'READY · ${formatMarks(q.rubricSum)}/${formatMarks(q.maxMarks)}');

                          return AppCard(
                            onTap: () => _openRubric(q),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.navy,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Text(
                                        'Q${q.number}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    StatusBadge(
                                      label: badgeText,
                                      color: badgeColor,
                                      backgroundColor: badgeBg,
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${formatMarks(q.maxMarks)} m',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.navy,
                                        fontSize: 14,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Edit question',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 19,
                                        color: AppColors.textSecondary,
                                      ),
                                      onPressed: () =>
                                          _showQuestionDialog(existing: q),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete question',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                        color: AppColors.textMuted,
                                      ),
                                      onPressed: () => _deleteQuestion(q),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  q.text,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${q.rubricCount} concept${q.rubricCount == 1 ? '' : 's'}'
                                  '${q.distractorCount > 0 ? ' · ${q.distractorCount} distractor${q.distractorCount == 1 ? '' : 's'}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 40),
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                        ),
                                        onPressed: () => _openRubric(q),
                                        icon: const Icon(Icons.rule_rounded, size: 18),
                                        label: const Text('Rubric'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(0, 40),
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                        ),
                                        onPressed: () => _openCapture(q),
                                        icon: const Icon(Icons.camera_alt_outlined, size: 18),
                                        label: const Text('Capture'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ),
      ],
    );

    if (widget.embedded) {
      return Stack(
        children: [
          body,
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'add_question_${widget.exam.examId}',
              onPressed: _showQuestionDialog,
              icon: const Icon(Icons.add),
              label: const Text('Add Question'),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.exam.title} · Questions'),
        actions: [
          IconButton(
            tooltip: 'Results & Export',
            icon: const Icon(Icons.bar_chart_rounded),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ResultsScreen(exam: widget.exam),
                ),
              );
            },
          ),
        ],
      ),
      body: body,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showQuestionDialog,
        icon: const Icon(Icons.add),
        label: const Text('Add Question'),
      ),
    );
  }
}
