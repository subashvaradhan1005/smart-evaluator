import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'capture_screen.dart';
import 'review_screen.dart';

class StudentScriptScreen extends StatefulWidget {
  const StudentScriptScreen({
    super.key,
    required this.exam,
    required this.student,
  });

  final Exam exam;
  final Student student;

  @override
  State<StudentScriptScreen> createState() => _StudentScriptScreenState();
}

class _StudentScriptScreenState extends State<StudentScriptScreen> {
  List<Question> _questions = const [];
  Map<int, AnswerSummary> _answersByQuestion = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        app.api.getQuestions(widget.exam.examId),
        app.api.getAnswers(
          examId: widget.exam.examId,
          studentId: widget.student.studentId,
        ),
      ]);
      final questions = (results[0] as List<Question>)
        ..sort((a, b) => a.number.compareTo(b.number));
      final answers = results[1] as List<AnswerSummary>;
      final map = <int, AnswerSummary>{};
      for (final a in answers) {
        map.putIfAbsent(a.questionId, () => a);
      }
      if (!mounted) return;
      setState(() {
        _questions = questions;
        _answersByQuestion = map;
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

  Future<void> _openReview(AnswerSummary summary) async {
    final app = context.read<AppState>();
    try {
      final detail = await app.api.getAnswer(summary.answerId);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(initialAnswer: detail),
        ),
      );
      if (mounted) {
        app.notifyWorkspaceChanged();
        await _load();
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    }
  }

  Future<void> _openCapture(Question question) async {
    final app = context.read<AppState>();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CaptureScreen(
          exam: widget.exam,
          initialStudentId: widget.student.studentId,
          initialQuestionId: question.questionId,
        ),
      ),
    );
    if (mounted) {
      app.notifyWorkspaceChanged();
      await _load();
    }
  }

  Future<void> _deleteAnswer(Question question, AnswerSummary summary) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete Answer Q${question.number}?',
      message:
          'Remove the captured photo and marks for ${widget.student.displayLabel} on Q${question.number}?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    try {
      await app.api.deleteAnswer(summary.answerId);
      app.notifyWorkspaceChanged();
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxPossible = _questions.fold<double>(0, (acc, q) => acc + q.maxMarks);
    double totalConfirmed = 0;
    int confirmedCount = 0;
    int pendingCount = 0;

    for (final q in _questions) {
      final ans = _answersByQuestion[q.questionId];
      if (ans == null) continue;
      if (ans.isConfirmed) {
        confirmedCount++;
        totalConfirmed += ans.effectiveMark;
      } else {
        pendingCount++;
      }
    }
    final missingCount = _questions.length - confirmedCount - pendingCount;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.student.displayLabel),
            Text(
              '${widget.exam.title} · Answer Booklet',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: Color(0xFFCBD5E1),
              ),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(
                        height: 360,
                        child: EmptyStateView(
                          icon: Icons.cloud_off_rounded,
                          title: 'Could not load student script',
                          subtitle: _error!,
                          actionLabel: 'Retry',
                          onAction: _load,
                        ),
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
                    children: [
                      AppCard(
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.student.name,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Roll No. ${widget.student.rollNo}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        '$confirmedCount confirmed',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.green,
                                        ),
                                      ),
                                      if (pendingCount > 0)
                                        Text(
                                          '$pendingCount pending',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.amber,
                                          ),
                                        ),
                                      if (missingCount > 0)
                                        Text(
                                          '$missingCount not captured',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            MarkBadge(
                              awarded: totalConfirmed,
                              maxMarks: maxPossible,
                              large: true,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (_questions.isEmpty)
                        const EmptyStateView(
                          icon: Icons.help_outline_rounded,
                          title: 'No questions in this exam',
                          subtitle: 'Add questions in the Questions tab first.',
                        )
                      else
                        ..._questions.map((q) {
                          final ans = _answersByQuestion[q.questionId];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _QuestionScriptCard(
                              question: q,
                              answer: ans,
                              onReview: ans != null ? () => _openReview(ans) : null,
                              onCapture: () => _openCapture(q),
                              onDelete:
                                  ans != null ? () => _deleteAnswer(q, ans) : null,
                            ),
                          );
                        }),
                    ],
                  ),
      ),
    );
  }
}

class _QuestionScriptCard extends StatelessWidget {
  const _QuestionScriptCard({
    required this.question,
    required this.answer,
    required this.onReview,
    required this.onCapture,
    required this.onDelete,
  });

  final Question question;
  final AnswerSummary? answer;
  final VoidCallback? onReview;
  final VoidCallback onCapture;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final ans = answer;
    final Color badgeColor;
    final Color badgeBg;
    final String badgeLabel;

    if (ans == null) {
      badgeColor = AppColors.textMuted;
      badgeBg = const Color(0xFFE2E8F0);
      badgeLabel = 'NOT CAPTURED';
    } else if (ans.isOverridden) {
      badgeColor = AppColors.navy;
      badgeBg = const Color(0xFFE2E8F0);
      badgeLabel = 'OVERRIDDEN';
    } else if (ans.isConfirmed) {
      badgeColor = AppColors.green;
      badgeBg = AppColors.greenSoft;
      badgeLabel = 'CONFIRMED';
    } else {
      badgeColor = AppColors.amber;
      badgeBg = AppColors.amberSoft;
      badgeLabel = 'PENDING REVIEW';
    }

    return AppCard(
      onTap: onReview ?? onCapture,
      borderColor: ans != null && !ans.isConfirmed
          ? const Color(0xFFFCD34D)
          : AppColors.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.navy,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Q${question.number}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(
                label: badgeLabel,
                color: badgeColor,
                backgroundColor: badgeBg,
              ),
              const Spacer(),
              if (ans != null)
                MarkBadge(
                  awarded: ans.effectiveMark,
                  maxMarks: question.maxMarks,
                )
              else
                Text(
                  '${formatMarks(question.maxMarks)} m',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted,
                  ),
                ),
              if (onDelete != null)
                IconButton(
                  tooltip: 'Delete captured answer',
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: AppColors.textMuted,
                  ),
                  onPressed: onDelete,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            question.text,
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          if (ans != null && ans.flags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: ans.flags
                  .map((f) => FlagChip(code: f, compact: true))
                  .toList(),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              if (ans != null) ...[
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: onReview,
                    icon: const Icon(Icons.rate_review_outlined, size: 17),
                    label: Text(
                      ans.isConfirmed ? 'View / Re-grade' : 'Review & Confirm',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                  ),
                  onPressed: onCapture,
                  icon: const Icon(Icons.camera_alt_outlined, size: 17),
                  label: const Text('Retake'),
                ),
              ] else
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      foregroundColor: AppColors.teal,
                    ),
                    onPressed: onCapture,
                    icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                    label: const Text('Capture Answer'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
