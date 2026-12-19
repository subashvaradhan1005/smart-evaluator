import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'exam_hub_screen.dart';
import 'queue_screen.dart';

class ExamsScreen extends StatefulWidget {
  const ExamsScreen({super.key});

  @override
  State<ExamsScreen> createState() => _ExamsScreenState();
}

class _ExamsScreenState extends State<ExamsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppState>().loadExams();
    });
  }

  Future<void> _showExamDialog({Exam? existing}) async {
    final subjectCtrl = TextEditingController(text: existing?.subject ?? '');
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final dateCtrl = TextEditingController(
      text: existing?.examDate.isNotEmpty == true
          ? existing!.examDate
          : DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    final formKey = GlobalKey<FormState>();
    bool saving = false;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? 'Create New Exam' : 'Edit Exam'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: subjectCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Subject',
                      hintText: 'e.g. Biology',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Enter a subject' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: titleCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Exam Title',
                      hintText: 'e.g. Unit Test 1',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Enter a title' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: dateCtrl,
                    readOnly: true,
                    decoration: const InputDecoration(
                      labelText: 'Exam Date',
                      suffixIcon: Icon(Icons.calendar_today_outlined),
                    ),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.tryParse(dateCtrl.text) ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        dateCtrl.text = DateFormat('yyyy-MM-dd').format(picked);
                      }
                    },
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
                          await app.createExam(
                            subject: subjectCtrl.text,
                            title: titleCtrl.text,
                            examDate: dateCtrl.text,
                          );
                        } else {
                          await app.updateExam(
                            examId: existing.examId,
                            subject: subjectCtrl.text,
                            title: titleCtrl.text,
                            examDate: dateCtrl.text,
                          );
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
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
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(existing == null ? 'Create' : 'Save'),
            ),
          ],
        ),
      ),
    );

    subjectCtrl.dispose();
    titleCtrl.dispose();
    dateCtrl.dispose();
  }

  Future<void> _deleteExam(Exam exam) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete Exam?',
      message:
          'Delete "${exam.title}" (${exam.subject}) and its questions, students, and marks?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await context.read<AppState>().deleteExam(exam.examId);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _openQueue() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const QueueScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final teacher = app.session?.teacherCode ?? '';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Exams'),
            if (teacher.isNotEmpty)
              Text(
                teacher,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFFCBD5E1),
                ),
              ),
          ],
        ),
        actions: [
          // Offline Queue icon with badge
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Offline Queue',
                icon: const Icon(Icons.cloud_upload_outlined),
                onPressed: _openQueue,
              ),
              if (app.queueCount > 0)
                Positioned(
                  right: 7,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.amber,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${app.queueCount}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: 'Server status & settings',
            icon: Icon(
              app.isServerReachable
                  ? Icons.wifi_rounded
                  : Icons.wifi_off_rounded,
              color: app.isServerReachable
                  ? const Color(0xFF86EFAC)
                  : const Color(0xFFFCA5A5),
            ),
            onPressed: () => showServerSettingsDialog(context),
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () async {
              final ok = await showConfirmDialog(
                context,
                title: 'Sign Out?',
                message: 'Your offline queue will stay saved on this device.',
                confirmLabel: 'Sign Out',
              );
              if (ok && context.mounted) {
                await context.read<AppState>().logout();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          ServerStatusBanner(
            onConfigureTap: app.isServerReachable
                ? _openQueue
                : () => showServerSettingsDialog(context),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await context.read<AppState>().checkHealth();
                if (context.mounted) {
                  await context.read<AppState>().loadExams();
                }
              },
              child: app.loadingExams && app.exams.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : app.exams.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            SizedBox(
                              height: MediaQuery.of(context).size.height * 0.65,
                              child: EmptyStateView(
                                icon: Icons.assignment_outlined,
                                title: 'No exams yet',
                                subtitle:
                                    'Create an exam to add questions, rubrics, students, and start marking.',
                                actionLabel: 'Create Exam',
                                onAction: _showExamDialog,
                              ),
                            ),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 88),
                          itemCount: app.exams.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final exam = app.exams[index];
                            final progress = exam.answerCount > 0
                                ? exam.confirmedCount / exam.answerCount
                                : 0.0;
                            return AppCard(
                              onTap: () {
                                Navigator.of(context)
                                    .push(
                                      MaterialPageRoute(
                                        builder: (_) => ExamHubScreen(exam: exam),
                                      ),
                                    )
                                    .then((_) {
                                  if (context.mounted) {
                                    context.read<AppState>().loadExams(silent: true);
                                  }
                                });
                              },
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
                                            Row(
                                              children: [
                                                StatusBadge(
                                                  label: exam.subject.toUpperCase(),
                                                  color: AppColors.teal,
                                                  backgroundColor: AppColors.tealSoft,
                                                ),
                                                const SizedBox(width: 8),
                                                if (exam.examDate.isNotEmpty)
                                                  Text(
                                                    exam.examDate,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: AppColors.textMuted,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              exam.title,
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Edit exam',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          color: AppColors.textSecondary,
                                        ),
                                        onPressed: () =>
                                            _showExamDialog(existing: exam),
                                      ),
                                      IconButton(
                                        tooltip: 'Delete exam',
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          color: AppColors.textMuted,
                                        ),
                                        onPressed: () => _deleteExam(exam),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 6,
                                    children: [
                                      _StatItem(
                                        icon: Icons.help_outline_rounded,
                                        label: '${exam.questionCount} questions',
                                      ),
                                      _StatItem(
                                        icon: Icons.people_outline_rounded,
                                        label: '${exam.studentCount} students',
                                      ),
                                      _StatItem(
                                        icon: Icons.check_circle_outline,
                                        label:
                                            '${exam.confirmedCount}/${exam.answerCount} confirmed',
                                        highlight: exam.answerCount > 0 &&
                                            exam.confirmedCount == exam.answerCount,
                                      ),
                                    ],
                                  ),
                                  if (exam.answerCount > 0) ...[
                                    const SizedBox(height: 10),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: progress.clamp(0.0, 1.0),
                                        minHeight: 5,
                                        backgroundColor: const Color(0xFFE2E8F0),
                                        valueColor: AlwaysStoppedAnimation<Color>(
                                          progress >= 1.0
                                              ? AppColors.green
                                              : AppColors.teal,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showExamDialog,
        icon: const Icon(Icons.add),
        label: const Text('New Exam'),
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.icon,
    required this.label,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final color = highlight ? AppColors.green : AppColors.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
