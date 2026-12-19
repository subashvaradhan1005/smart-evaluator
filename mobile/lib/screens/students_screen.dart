import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'student_script_screen.dart';

class StudentsScreen extends StatefulWidget {
  const StudentsScreen({
    super.key,
    required this.exam,
    this.embedded = false,
    this.workspaceVersion = 0,
  });

  final Exam exam;
  final bool embedded;
  final int workspaceVersion;

  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  final _searchCtrl = TextEditingController();
  List<Student> _students = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadStudents();
    _searchCtrl.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(covariant StudentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.workspaceVersion != oldWidget.workspaceVersion) {
      _loadStudents();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStudents() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await app.api.getStudents(widget.exam.examId);
      await app.storage.cacheStudents(widget.exam.examId, list);
      if (!mounted) return;
      setState(() {
        _students = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      final cached = await app.storage.loadCachedStudents(widget.exam.examId);
      if (!mounted) return;
      setState(() {
        _students = cached;
        _error = cached.isEmpty ? e.message : 'Offline — showing cached students.';
        _loading = false;
      });
    }
  }

  Future<void> _showStudentDialog({Student? existing}) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _StudentFormDialog(
        examId: widget.exam.examId,
        existing: existing,
      ),
    );
    if (changed == true && mounted) {
      context.read<AppState>().notifyWorkspaceChanged();
      await _loadStudents();
    }
  }

  Future<void> _showBulkImportDialog() async {
    final res = await showDialog<BulkStudentImportResult>(
      context: context,
      builder: (_) => _BulkImportDialog(examId: widget.exam.examId),
    );
    if (res != null && mounted) {
      context.read<AppState>().notifyWorkspaceChanged();
      await _loadStudents();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.green,
          content: Text(
            'Imported ${res.createdCount} student${res.createdCount == 1 ? '' : 's'}'
            '${res.skippedCount > 0 ? ' (${res.skippedCount} duplicate skipped)' : ''}.',
          ),
        ),
      );
    }
  }

  Future<void> _deleteStudent(Student student) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete Student?',
      message: 'Remove ${student.displayLabel} and their submitted answers?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final app = context.read<AppState>();
      await app.api.deleteStudent(student.studentId);
      app.notifyWorkspaceChanged();
      await _loadStudents();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _openStudentScript(Student student) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentScriptScreen(
          exam: widget.exam,
          student: student,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _students
        : _students
            .where((s) =>
                s.rollNo.toLowerCase().contains(query) ||
                s.name.toLowerCase().contains(query))
            .toList();

    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search roll no. or name…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () => _searchCtrl.clear(),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                ),
                onPressed: _showBulkImportDialog,
                icon: const Icon(Icons.playlist_add_rounded, size: 19),
                label: const Text('Bulk CSV'),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.info_outline, size: 16, color: AppColors.amber),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(fontSize: 12.5, color: AppColors.amber),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadStudents,
            child: _loading && _students.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 360,
                            child: EmptyStateView(
                              icon: Icons.people_outline_rounded,
                              title: _students.isEmpty
                                  ? 'No students added'
                                  : 'No matching students',
                              subtitle: _students.isEmpty
                                  ? 'Add students individually or paste a CSV class roster.'
                                  : 'Try a different roll number or name.',
                              actionLabel:
                                  _students.isEmpty ? 'Add Student' : null,
                              onAction: _students.isEmpty
                                  ? _showStudentDialog
                                  : null,
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 92),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final student = filtered[index];
                          return AppCard(
                            onTap: () => _openStudentScript(student),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    student.rollNo,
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
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        student.name,
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Roll No. ${student.rollNo} · Tap for script',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Edit student',
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 20,
                                    color: AppColors.textSecondary,
                                  ),
                                  onPressed: () =>
                                      _showStudentDialog(existing: student),
                                ),
                                IconButton(
                                  tooltip: 'Delete student',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                    color: AppColors.textMuted,
                                  ),
                                  onPressed: () => _deleteStudent(student),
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
              heroTag: 'add_student_${widget.exam.examId}',
              onPressed: _showStudentDialog,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('Add Student'),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('${widget.exam.title} · Students')),
      body: body,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showStudentDialog,
        icon: const Icon(Icons.person_add_alt_1_outlined),
        label: const Text('Add Student'),
      ),
    );
  }
}

class _StudentFormDialog extends StatefulWidget {
  const _StudentFormDialog({
    required this.examId,
    this.existing,
  });

  final int examId;
  final Student? existing;

  @override
  State<_StudentFormDialog> createState() => _StudentFormDialogState();
}

class _StudentFormDialogState extends State<_StudentFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _rollCtrl;
  late final TextEditingController _nameCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _rollCtrl = TextEditingController(text: widget.existing?.rollNo ?? '');
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
  }

  @override
  void dispose() {
    _rollCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = context.read<AppState>().api;
      if (widget.existing == null) {
        await api.createStudent(
          examId: widget.examId,
          rollNo: _rollCtrl.text,
          name: _nameCtrl.text,
        );
      } else {
        await api.updateStudent(
          studentId: widget.existing!.studentId,
          rollNo: _rollCtrl.text,
          name: _nameCtrl.text,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add Student' : 'Edit Student'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _rollCtrl,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Roll Number',
                hintText: 'e.g. 17',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter roll number' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Student Name',
                hintText: 'e.g. Ananya R',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter student name' : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: AppColors.red, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(widget.existing == null ? 'Add' : 'Save'),
        ),
      ],
    );
  }
}

class _BulkImportDialog extends StatefulWidget {
  const _BulkImportDialog({required this.examId});

  final int examId;

  @override
  State<_BulkImportDialog> createState() => _BulkImportDialogState();
}

class _BulkImportDialogState extends State<_BulkImportDialog> {
  final _csvCtrl = TextEditingController();
  bool _importing = false;
  String? _error;

  @override
  void dispose() {
    _csvCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_csvCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Paste at least one student row.');
      return;
    }
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final res = await context.read<AppState>().api.bulkImportStudents(
            examId: widget.examId,
            csvText: _csvCtrl.text,
          );
      if (mounted) Navigator.of(context).pop(res);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bulk Import Roster'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste CSV or tab-separated rows (one student per line as "roll_no, name"). Duplicate roll numbers are skipped automatically.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _csvCtrl,
              minLines: 5,
              maxLines: 10,
              decoration: const InputDecoration(
                labelText: 'Roll No, Student Name',
                hintText: '17, Ananya R\n18, Karthik S\n19, Meera V',
                alignLabelWithHint: true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: AppColors.red, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _importing ? null : _submit,
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: const Text('Import'),
        ),
      ],
    );
  }
}
