import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'queue_screen.dart';
import 'review_screen.dart';

class ResultsScreen extends StatefulWidget {
  const ResultsScreen({
    super.key,
    required this.exam,
    this.embedded = false,
  });

  final Exam exam;
  final bool embedded;

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  ExamResults? _results;
  List<AnswerSummary> _pendingAnswers = const [];
  bool _loading = true;
  bool _exporting = false;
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
      final results = await app.api.getExamResults(widget.exam.examId);
      List<AnswerSummary> pending = const [];
      try {
        pending = await app.api.getAnswers(
          examId: widget.exam.examId,
          status: 'pending_review',
        );
      } catch (_) {
        // Non-fatal if pending list fails.
      }
      if (!mounted) return;
      setState(() {
        _results = results;
        _pendingAnswers = pending;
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

  Future<void> _openPendingAnswer(AnswerSummary summary) async {
    final app = context.read<AppState>();
    try {
      final detail = await app.api.getAnswer(summary.answerId);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(initialAnswer: detail),
        ),
      );
      if (mounted) _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    }
  }

  Future<void> _exportCsv() async {
    setState(() => _exporting = true);
    try {
      final csv =
          await context.read<AppState>().api.exportExamCsv(widget.exam.examId);
      final dir = await getTemporaryDirectory();
      final safeTitle = widget.exam.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final filename =
          'smart_evaluator_${safeTitle.isEmpty ? widget.exam.examId : safeTitle}.csv';
      final file = File(p.join(dir.path, filename));
      await file.writeAsString(csv, flush: true);

      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'text/csv')],
        subject: '${widget.exam.title} Results',
        text: 'Confirmed marks CSV for ${widget.exam.title} (${widget.exam.subject})',
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not export CSV: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final rows = _results?.results ?? const <StudentResult>[];
    final totalPending = rows.fold<int>(0, (acc, r) => acc + r.pendingCount);
    final totalOverrides = rows.fold<int>(0, (acc, r) => acc + r.overrideCount);

    final body = Column(
      children: [
        if (app.queueCount > 0)
          Container(
            width: double.infinity,
            color: AppColors.amberSoft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                const Icon(
                  Icons.cloud_upload_outlined,
                  size: 18,
                  color: AppColors.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${app.queueCount} answer${app.queueCount == 1 ? '' : 's'} still in offline queue — sync before final export.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.amber,
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.amber,
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: () {
                    Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => const QueueScreen()))
                        .then((_) {
                      if (mounted) _load();
                    });
                  },
                  child: const Text('View Queue'),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _loading && _results == null
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _results == null
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 360,
                            child: EmptyStateView(
                              icon: Icons.cloud_off_rounded,
                              title: 'Could not load results',
                              subtitle: _error!,
                              actionLabel: 'Retry',
                              onAction: _load,
                            ),
                          ),
                        ],
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 92),
                        children: [
                          // Summary strip + Export CSV
                          Row(
                            children: [
                              Expanded(
                                child: _SummaryTile(
                                  label: 'Students',
                                  value: '${rows.length}',
                                  color: AppColors.navy,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _SummaryTile(
                                  label: 'Pending',
                                  value: '$totalPending',
                                  color: totalPending > 0
                                      ? AppColors.amber
                                      : AppColors.green,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _SummaryTile(
                                  label: 'Overrides',
                                  value: '$totalOverrides',
                                  color: AppColors.teal,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          FilledButton.icon(
                            onPressed: (_exporting || rows.isEmpty)
                                ? null
                                : _exportCsv,
                            icon: _exporting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.download_rounded),
                            label: Text(
                              _exporting ? 'Preparing CSV…' : 'Export CSV',
                            ),
                          ),

                          if (_pendingAnswers.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 2),
                              child: Text(
                                'PENDING REVIEW',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.amber,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            ..._pendingAnswers.map(
                              (ans) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: AppCard(
                                  borderColor: const Color(0xFFFCD34D),
                                  onTap: () => _openPendingAnswer(ans),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${ans.studentRollNo} · ${ans.studentName}',
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              ans.questionText,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                            if (ans.flags.isNotEmpty) ...[
                                              const SizedBox(height: 5),
                                              Wrap(
                                                spacing: 5,
                                                runSpacing: 4,
                                                children: ans.flags
                                                    .map(
                                                      (f) => FlagChip(
                                                        code: f,
                                                        compact: true,
                                                      ),
                                                    )
                                                    .toList(),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          MarkBadge(
                                            awarded: ans.proposedMark,
                                            maxMarks: ans.maxMarks,
                                          ),
                                          const SizedBox(height: 4),
                                          const Text(
                                            'Tap to review',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: AppColors.teal,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],

                          const SizedBox(height: 16),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 2),
                            child: Text(
                              'STUDENT TOTALS (CONFIRMED & OVERRIDDEN)',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textMuted,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),

                          if (rows.isEmpty)
                            const AppCard(
                              child: Text(
                                'No student results yet. Add students, capture answers, and confirm marks.',
                                style: TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          else
                            ...rows.map(
                              (r) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: AppCard(
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE2E8F0),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          r.rollNo,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.navy,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              r.name,
                                              style: const TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                Text(
                                                  '${r.confirmedCount} confirmed',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    color: AppColors.green,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                if (r.pendingCount > 0)
                                                  Text(
                                                    '${r.pendingCount} pending',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: AppColors.amber,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                if (r.overrideCount > 0)
                                                  Text(
                                                    '${r.overrideCount} overridden',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: AppColors.teal,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      MarkBadge(
                                        awarded: r.totalConfirmedMarks,
                                        maxMarks: r.maxPossible > 0
                                            ? r.maxPossible
                                            : (_results?.maxPossible ?? 0),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
          ),
        ),
      ],
    );

    if (widget.embedded) return body;

    return Scaffold(
      appBar: AppBar(title: Text('${widget.exam.title} · Results')),
      body: body,
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
