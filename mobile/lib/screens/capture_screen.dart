import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'answer_cropper_screen.dart';
import 'queue_screen.dart';
import 'review_screen.dart';

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.exam,
    this.embedded = false,
    this.initialStudentId,
    this.initialQuestionId,
    this.workspaceVersion = 0,
  });

  final Exam exam;
  final bool embedded;
  final int? initialStudentId;
  final int? initialQuestionId;
  final int workspaceVersion;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final _picker = ImagePicker();

  List<Student> _students = const [];
  List<Question> _questions = const [];
  Map<(int, int), AnswerSummary> _existingAnswers = const {};
  int? _selectedStudentId;
  int? _selectedQuestionId;
  String? _sourceImagePath;
  String? _imagePath;
  int _lastQuarterTurns = 0;
  double _lastFineAngleDegrees = 0.0;
  Rect? _lastCropNorm;
  final Set<String> _tempPaths = {};

  bool _loadingMeta = true;
  bool _submitting = false;
  bool _usingCache = false;
  bool _autoAdvanceStudent = true;

  @override
  void initState() {
    super.initState();
    _selectedStudentId = widget.initialStudentId;
    _selectedQuestionId = widget.initialQuestionId;
    _loadMetadata();
  }

  @override
  void didUpdateWidget(covariant CaptureScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    bool shouldReload = widget.workspaceVersion != oldWidget.workspaceVersion;
    if (widget.initialQuestionId != null &&
        widget.initialQuestionId != oldWidget.initialQuestionId) {
      _selectedQuestionId = widget.initialQuestionId;
      shouldReload = true;
    }
    if (widget.initialStudentId != null &&
        widget.initialStudentId != oldWidget.initialStudentId) {
      _selectedStudentId = widget.initialStudentId;
      shouldReload = true;
    }
    if (shouldReload) {
      _loadMetadata(silent: _students.isNotEmpty || _questions.isNotEmpty);
    }
  }

  @override
  void dispose() {
    _cleanupTempFiles();
    super.dispose();
  }

  void _cleanupTempFiles() {
    for (final path in _tempPaths) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _tempPaths.clear();
  }

  Future<void> _loadMetadata({bool silent = false}) async {
    final app = context.read<AppState>();
    if (!silent) {
      setState(() => _loadingMeta = true);
    }

    List<Student> students = const [];
    List<Question> questions = const [];
    Map<(int, int), AnswerSummary> answerMap = const {};
    bool fromCache = false;

    try {
      final results = await Future.wait([
        app.api.getStudents(widget.exam.examId),
        app.api.getQuestions(widget.exam.examId),
      ]);
      students = results[0] as List<Student>;
      questions = results[1] as List<Question>;
      await app.storage.cacheStudents(widget.exam.examId, students);
      await app.storage.cacheQuestions(widget.exam.examId, questions);
      try {
        final answers = await app.api.getAnswers(examId: widget.exam.examId);
        final map = <(int, int), AnswerSummary>{};
        for (final a in answers) {
          map.putIfAbsent((a.studentId, a.questionId), () => a);
        }
        answerMap = map;
      } catch (_) {}
    } on ApiException {
      students = await app.storage.loadCachedStudents(widget.exam.examId);
      questions = await app.storage.loadCachedQuestions(widget.exam.examId);
      fromCache = true;
    }

    if (!mounted) return;
    setState(() {
      _students = students;
      _questions = questions;
      _existingAnswers = answerMap;
      _usingCache = fromCache;

      if (widget.initialStudentId != null &&
          _selectedStudentId == widget.initialStudentId &&
          _students.any((s) => s.studentId == widget.initialStudentId)) {
        _selectedStudentId = widget.initialStudentId;
      } else if (_selectedStudentId == null ||
          !_students.any((s) => s.studentId == _selectedStudentId)) {
        _selectedStudentId =
            _students.isNotEmpty ? _students.first.studentId : null;
      }

      if (widget.initialQuestionId != null &&
          _selectedQuestionId == widget.initialQuestionId &&
          _questions.any((q) => q.questionId == widget.initialQuestionId)) {
        _selectedQuestionId = widget.initialQuestionId;
      } else if (_selectedQuestionId == null ||
          !_questions.any((q) => q.questionId == _selectedQuestionId)) {
        _selectedQuestionId =
            _questions.isNotEmpty ? _questions.first.questionId : null;
      }
      _loadingMeta = false;
    });
  }

  Future<void> _pickStudentSheet() async {
    if (_students.isEmpty) return;
    final searchCtrl = TextEditingController();
    final qId = _selectedQuestionId;

    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final query = searchCtrl.text.trim().toLowerCase();
          final filtered = query.isEmpty
              ? _students
              : _students
                  .where((s) =>
                      s.rollNo.toLowerCase().contains(query) ||
                      s.name.toLowerCase().contains(query))
                  .toList();
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.65,
            minChildSize: 0.4,
            maxChildSize: 0.9,
            builder: (_, scrollCtrl) => Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.of(ctx).viewInsets.bottom + 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Select Student',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  TextField(
                    controller: searchCtrl,
                    autofocus: _students.length > 8,
                    decoration: const InputDecoration(
                      hintText: 'Search roll number or student name…',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (_) => setModalState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.separated(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final s = filtered[idx];
                        final ans = qId != null
                            ? _existingAnswers[(s.studentId, qId)]
                            : null;
                        final isSelected = s.studentId == _selectedStudentId;
                        return ListTile(
                          selected: isSelected,
                          leading: CircleAvatar(
                            backgroundColor: isSelected
                                ? AppColors.navy
                                : const Color(0xFFE2E8F0),
                            child: Text(
                              s.rollNo,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: isSelected
                                    ? Colors.white
                                    : AppColors.navy,
                              ),
                            ),
                          ),
                          title: Text(
                            s.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text('Roll No. ${s.rollNo}'),
                          trailing: ans != null
                              ? StatusBadge(
                                  label: ans.isConfirmed
                                      ? '${formatMarks(ans.effectiveMark)}m ✓'
                                      : 'PENDING',
                                  color: ans.isConfirmed
                                      ? AppColors.green
                                      : AppColors.amber,
                                  backgroundColor: ans.isConfirmed
                                      ? AppColors.greenSoft
                                      : AppColors.amberSoft,
                                )
                              : null,
                          onTap: () => Navigator.of(ctx).pop(s.studentId),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() => _selectedStudentId = picked);
    }
  }

  Future<void> _pickAndCrop(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 2600,
        maxHeight: 2600,
        imageQuality: 92,
      );
      if (picked == null) return;
      _tempPaths.add(picked.path);
      if (!mounted) return;

      final result = await _openCropper(
        picked.path,
        initialQuarterTurns: 0,
        initialFineAngleDegrees: 0.0,
        initialCrop: null,
      );
      if (!mounted) return;
      if (result != null) {
        _tempPaths.add(result.croppedFilePath);
        setState(() {
          _sourceImagePath = picked.path;
          _imagePath = result.croppedFilePath;
          _lastQuarterTurns = result.quarterTurns;
          _lastFineAngleDegrees = result.fineAngleDegrees;
          _lastCropNorm = result.normalizedCrop;
        });
      } else {
        // Teacher closed cropper without pressing Done: keep full uncropped photo ready.
        setState(() {
          _sourceImagePath = picked.path;
          _imagePath = picked.path;
          _lastQuarterTurns = 0;
          _lastFineAngleDegrees = 0.0;
          _lastCropNorm = const Rect.fromLTRB(0.0, 0.0, 1.0, 1.0);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not acquire photo: $e')),
      );
    }
  }

  Future<AnswerCropResult?> _openCropper(
    String sourcePath, {
    required int initialQuarterTurns,
    required double initialFineAngleDegrees,
    required Rect? initialCrop,
  }) async {
    return Navigator.of(context).push<AnswerCropResult>(
      MaterialPageRoute(
        builder: (_) => AnswerCropperScreen(
          sourcePath: sourcePath,
          initialQuarterTurns: initialQuarterTurns,
          initialFineAngleDegrees: initialFineAngleDegrees,
          initialNormalizedCrop: initialCrop,
        ),
      ),
    );
  }

  Future<void> _recropCurrent() async {
    final baseSource = _sourceImagePath ?? _imagePath;
    if (baseSource == null) return;
    final result = await _openCropper(
      baseSource,
      initialQuarterTurns: _lastQuarterTurns,
      initialFineAngleDegrees: _lastFineAngleDegrees,
      initialCrop: _lastCropNorm,
    );
    if (!mounted || result == null) return;
    _tempPaths.add(result.croppedFilePath);
    setState(() {
      _imagePath = result.croppedFilePath;
      _lastQuarterTurns = result.quarterTurns;
      _lastFineAngleDegrees = result.fineAngleDegrees;
      _lastCropNorm = result.normalizedCrop;
    });
  }

  Future<void> _openExistingAnswer(AnswerSummary summary) async {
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
        await _loadMetadata(silent: true);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.red, content: Text(e.message)),
      );
    }
  }

  void _advanceToNextUngradedStudent(int currentStudentId, int questionId) {
    if (!_autoAdvanceStudent || _students.length <= 1) return;
    final currentIndex =
        _students.indexWhere((s) => s.studentId == currentStudentId);
    if (currentIndex < 0) return;

    for (int offset = 1; offset < _students.length; offset++) {
      final candidate = _students[(currentIndex + offset) % _students.length];
      if (!_existingAnswers.containsKey((candidate.studentId, questionId))) {
        setState(() => _selectedStudentId = candidate.studentId);
        return;
      }
    }
  }

  Future<void> _showBlurDialog(ApiException e) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.blur_on_rounded, color: AppColors.red),
            SizedBox(width: 8),
            Expanded(child: Text('Photo Too Blurry')),
          ],
        ),
        content: Text(
          '${e.message}'
          '${e.laplacianVariance != null ? '\n\nSharpness score: ${e.laplacianVariance!.toStringAsFixed(1)}' : ''}'
          '\n\nPlease hold the camera steady with good lighting and retake the photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Dismiss'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
            onPressed: () {
              Navigator.of(ctx).pop();
              _pickAndCrop(ImageSource.camera);
            },
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Retake Photo'),
          ),
        ],
      ),
    );
  }

  Future<void> _evaluate() async {
    final student = _students
        .where((s) => s.studentId == _selectedStudentId)
        .firstOrNull;
    final question = _questions
        .where((q) => q.questionId == _selectedQuestionId)
        .firstOrNull;

    if (student == null || question == null || _imagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select student, question, and capture a photo first.'),
        ),
      );
      return;
    }

    final existing = _existingAnswers[(student.studentId, question.questionId)];
    if (existing != null) {
      final replaceOk = await showConfirmDialog(
        context,
        title: 'Replace Existing Answer?',
        message:
            '${student.displayLabel} already has a ${existing.isConfirmed ? 'confirmed (${formatMarks(existing.effectiveMark)}m)' : 'pending'} answer for Q${question.number}. Uploading will replace it.',
        confirmLabel: 'Replace & Re-grade',
        destructive: true,
      );
      if (!replaceOk || !mounted) return;
    }

    setState(() => _submitting = true);
    final app = context.read<AppState>();
    final uploadPath = _imagePath!;

    try {
      final detail = await app.api.uploadAnswer(
        questionId: question.questionId,
        studentId: student.studentId,
        imagePath: uploadPath,
      );
      if (!mounted) return;
      _cleanupTempFiles();
      setState(() {
        _submitting = false;
        _sourceImagePath = null;
        _imagePath = null;
        _lastQuarterTurns = 0;
        _lastCropNorm = null;
      });
      app.notifyWorkspaceChanged();
      final result = await Navigator.of(context).push<AnswerDetail>(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(initialAnswer: detail),
        ),
      );
      if (mounted) {
        app.notifyWorkspaceChanged();
        await _loadMetadata(silent: true);
        if (result != null) {
          _advanceToNextUngradedStudent(student.studentId, question.questionId);
        }
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);

      if (e.isBlurRejected) {
        await _showBlurDialog(e);
        return;
      }

      if (e.isNetworkError) {
        await app.enqueueOfflineSubmission(
          examId: widget.exam.examId,
          questionId: question.questionId,
          questionText: 'Q${question.number}: ${question.text}',
          studentId: student.studentId,
          studentLabel: student.displayLabel,
          sourceImagePath: uploadPath,
          initialError: e.message,
        );
        if (!mounted) return;
        _cleanupTempFiles();
        setState(() {
          _sourceImagePath = null;
          _imagePath = null;
          _lastQuarterTurns = 0;
          _lastCropNorm = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.amber,
            content: const Text(
              'Server offline — saved to queue for automatic retry.',
            ),
            action: SnackBarAction(
              label: 'Queue',
              textColor: Colors.white,
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const QueueScreen()),
                );
              },
            ),
          ),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.red,
          content: Text(e.message),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEvaluate = !_submitting &&
        _selectedStudentId != null &&
        _selectedQuestionId != null &&
        _imagePath != null;

    final selectedStudent = _students
        .where((s) => s.studentId == _selectedStudentId)
        .firstOrNull;
    final selectedQ = _questions
        .where((q) => q.questionId == _selectedQuestionId)
        .firstOrNull;
    final existingForSelection =
        (selectedStudent != null && selectedQ != null)
            ? _existingAnswers[(selectedStudent.studentId, selectedQ.questionId)]
            : null;

    final content = _loadingMeta
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _loadMetadata,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
              children: [
                if (_usingCache)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.amberSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            size: 18,
                            color: AppColors.amber,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Offline mode — using cached students & questions. Captured answers will be queued.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.amber,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Student & Question selectors
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Text(
                            'Tag Answer Sheet',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          FilterChip(
                            label: const Text(
                              'Auto-next student',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            selected: _autoAdvanceStudent,
                            selectedColor: AppColors.tealSoft,
                            checkmarkColor: AppColors.teal,
                            visualDensity: VisualDensity.compact,
                            onSelected: (val) =>
                                setState(() => _autoAdvanceStudent = val),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Searchable Student Selector Button
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: _students.isEmpty ? null : _pickStudentSheet,
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Student (tap to search)',
                            prefixIcon: Icon(Icons.person_search_outlined),
                            suffixIcon: Icon(Icons.arrow_drop_down),
                          ),
                          child: Text(
                            selectedStudent?.displayLabel ??
                                (_students.isEmpty
                                    ? 'Add students in Students tab first'
                                    : 'Select student'),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: selectedStudent != null
                                  ? AppColors.textPrimary
                                  : AppColors.textMuted,
                              fontWeight: selectedStudent != null
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      DropdownButtonFormField<int>(
                        key: ValueKey<int?>(_selectedQuestionId),
                        initialValue: _selectedQuestionId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Question',
                          prefixIcon: Icon(Icons.help_outline_rounded),
                        ),
                        items: _questions
                            .map(
                              (q) => DropdownMenuItem<int>(
                                value: q.questionId,
                                child: Text(
                                  'Q${q.number}: ${q.text} (${formatMarks(q.maxMarks)}m)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _questions.isEmpty
                            ? null
                            : (val) => setState(() => _selectedQuestionId = val),
                        hint: const Text('Add questions first'),
                      ),

                      if (existingForSelection != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: existingForSelection.isConfirmed
                                ? AppColors.greenSoft
                                : AppColors.amberSoft,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                existingForSelection.isConfirmed
                                    ? Icons.check_circle_outline
                                    : Icons.pending_actions_rounded,
                                size: 17,
                                color: existingForSelection.isConfirmed
                                    ? AppColors.green
                                    : AppColors.amber,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  existingForSelection.isConfirmed
                                      ? 'Already graded: ${formatMarks(existingForSelection.effectiveMark)}/${formatMarks(existingForSelection.maxMarks)} marks'
                                      : 'Pending review (${formatMarks(existingForSelection.proposedMark)}m proposed)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: existingForSelection.isConfirmed
                                        ? AppColors.green
                                        : AppColors.amber,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 30),
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                onPressed: () =>
                                    _openExistingAnswer(existingForSelection),
                                child: const Text('Open'),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (selectedQ != null && selectedQ.rubricCount == 0) ...[
                        const SizedBox(height: 10),
                        const Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: AppColors.amber,
                            ),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'No rubric defined for this question yet — add rubric points first for scoring.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.amber,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Image capture / preview card
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Handwritten Answer Photo',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_imagePath != null) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            constraints: const BoxConstraints(maxHeight: 280),
                            color: const Color(0xFFE2E8F0),
                            child: Image.file(
                              File(_imagePath!),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _submitting ? null : _recropCurrent,
                                icon: const Icon(Icons.crop_rotate_rounded, size: 18),
                                label: const Text('Rotate / Crop'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.red,
                                ),
                                onPressed: _submitting
                                    ? null
                                    : () {
                                        _cleanupTempFiles();
                                        setState(() {
                                          _sourceImagePath = null;
                                          _imagePath = null;
                                          _lastQuarterTurns = 0;
                                          _lastCropNorm = null;
                                        });
                                      },
                                icon: const Icon(Icons.clear, size: 18),
                                label: const Text('Clear'),
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        Container(
                          height: 150,
                          decoration: BoxDecoration(
                            color: AppColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.border,
                              width: 1.5,
                            ),
                          ),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.document_scanner_outlined,
                                size: 42,
                                color: AppColors.textMuted,
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Capture a single handwritten answer',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Good lighting · steady phone · crop tightly',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _submitting
                                  ? null
                                  : () => _pickAndCrop(ImageSource.camera),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('Take Photo'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _submitting
                                  ? null
                                  : () => _pickAndCrop(ImageSource.gallery),
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('Gallery'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 54),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: canEvaluate ? _evaluate : null,
                  icon: _submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.3,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_outlined),
                  label: Text(
                    _submitting ? 'Evaluating Answer…' : 'Evaluate Answer',
                  ),
                ),
                if (_submitting) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Running shadow-normalized deskew, batched TrOCR & rubric matching…',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          );

    if (widget.embedded) return content;

    return Scaffold(
      appBar: AppBar(title: Text('${widget.exam.title} · Capture')),
      body: content,
    );
  }
}
