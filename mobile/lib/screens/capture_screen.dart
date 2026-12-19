import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'queue_screen.dart';
import 'review_screen.dart';

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.exam,
    this.embedded = false,
    this.initialQuestionId,
  });

  final Exam exam;
  final bool embedded;
  final int? initialQuestionId;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final _picker = ImagePicker();

  List<Student> _students = const [];
  List<Question> _questions = const [];
  int? _selectedStudentId;
  int? _selectedQuestionId;
  String? _imagePath;

  bool _loadingMeta = true;
  bool _submitting = false;
  bool _usingCache = false;

  @override
  void initState() {
    super.initState();
    _selectedQuestionId = widget.initialQuestionId;
    _loadMetadata();
  }

  @override
  void didUpdateWidget(covariant CaptureScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialQuestionId != null &&
        widget.initialQuestionId != oldWidget.initialQuestionId) {
      setState(() {
        _selectedQuestionId = widget.initialQuestionId;
      });
    }
  }

  Future<void> _loadMetadata() async {
    final app = context.read<AppState>();
    setState(() => _loadingMeta = true);

    List<Student> students = const [];
    List<Question> questions = const [];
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
    } on ApiException {
      students = await app.storage.loadCachedStudents(widget.exam.examId);
      questions = await app.storage.loadCachedQuestions(widget.exam.examId);
      fromCache = true;
    }

    if (!mounted) return;
    setState(() {
      _students = students;
      _questions = questions;
      _usingCache = fromCache;
      if (_selectedStudentId == null ||
          !_students.any((s) => s.studentId == _selectedStudentId)) {
        _selectedStudentId =
            _students.isNotEmpty ? _students.first.studentId : null;
      }
      if (widget.initialQuestionId != null &&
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

  Future<void> _pickAndCrop(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 92,
      );
      if (picked == null) return;
      final croppedPath = await _cropImage(picked.path);
      if (!mounted) return;
      setState(() {
        _imagePath = croppedPath;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not acquire photo: $e')),
      );
    }
  }

  Future<String> _cropImage(String sourcePath) async {
    try {
      final cropped = await ImageCropper().cropImage(
        sourcePath: sourcePath,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Answer Area',
            statusBarColor: AppColors.navy,
            toolbarColor: AppColors.navy,
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: AppColors.teal,
            initAspectRatio: CropAspectRatioPreset.original,
            lockAspectRatio: false,
            aspectRatioPresets: const [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.ratio4x3,
              CropAspectRatioPreset.ratio16x9,
              CropAspectRatioPreset.square,
            ],
          ),
          IOSUiSettings(
            title: 'Crop Answer Area',
            aspectRatioLockEnabled: false,
          ),
        ],
      );
      // Gracefully keep uncropped photo if teacher cancels cropper.
      return cropped?.path ?? sourcePath;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> _recropCurrent() async {
    if (_imagePath == null) return;
    final cropped = await _cropImage(_imagePath!);
    if (!mounted) return;
    setState(() {
      _imagePath = cropped;
    });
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

    setState(() => _submitting = true);
    final app = context.read<AppState>();

    try {
      final detail = await app.api.uploadAnswer(
        questionId: question.questionId,
        studentId: student.studentId,
        imagePath: _imagePath!,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _imagePath = null;
      });
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(initialAnswer: detail),
        ),
      );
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
          sourceImagePath: _imagePath!,
          initialError: e.message,
        );
        if (!mounted) return;
        setState(() => _imagePath = null);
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

    final selectedQ = _questions
        .where((q) => q.questionId == _selectedQuestionId)
        .firstOrNull;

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
                      const Text(
                        'Tag Answer Sheet',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        value: _selectedStudentId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Student',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        items: _students
                            .map(
                              (s) => DropdownMenuItem<int>(
                                value: s.studentId,
                                child: Text(
                                  s.displayLabel,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _students.isEmpty
                            ? null
                            : (val) => setState(() => _selectedStudentId = val),
                        hint: const Text('Add students first'),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        value: _selectedQuestionId,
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
                                icon: const Icon(Icons.crop_rounded, size: 18),
                                label: const Text('Crop Again'),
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
                                    : () => setState(() => _imagePath = null),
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
                    'Running deskew, line segmentation, TrOCR & rubric matching (~10–20s on laptop)…',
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
