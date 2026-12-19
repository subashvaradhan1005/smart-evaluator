import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

class StudentsScreen extends StatefulWidget {
  const StudentsScreen({
    super.key,
    required this.exam,
    this.embedded = false,
  });

  final Exam exam;
  final bool embedded;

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

  Future<void> _showAddStudentDialog() async {
    final rollCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    bool saving = false;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Add Student'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: rollCtrl,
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
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Student Name',
                    hintText: 'e.g. Ananya R',
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Enter student name' : null,
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!, style: const TextStyle(color: AppColors.red, fontSize: 13)),
                ],
              ],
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
                        await context.read<AppState>().api.createStudent(
                              examId: widget.exam.examId,
                              rollNo: rollCtrl.text,
                              name: nameCtrl.text,
                            );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadStudents();
                      } on ApiException catch (e) {
                        if (!ctx.mounted) return;
                        setState(() {
                          saving = false;
                          error = e.message;
                        });
                      }
                    },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );

    rollCtrl.dispose();
    nameCtrl.dispose();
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
      await context.read<AppState>().api.deleteStudent(student.studentId);
      await _loadStudents();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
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
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search by roll number or name…',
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
                                  ? 'Add students with their roll number so you can tag each answer sheet quickly.'
                                  : 'Try a different roll number or name.',
                              actionLabel:
                                  _students.isEmpty ? 'Add Student' : null,
                              onAction: _students.isEmpty
                                  ? _showAddStudentDialog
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
                                        'Roll No. ${student.rollNo}',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Delete student',
                                  icon: const Icon(
                                    Icons.delete_outline,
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
              onPressed: _showAddStudentDialog,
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
        onPressed: _showAddStudentDialog,
        icon: const Icon(Icons.person_add_alt_1_outlined),
        label: const Text('Add Student'),
      ),
    );
  }
}
