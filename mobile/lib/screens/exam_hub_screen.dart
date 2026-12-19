import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'analytics_screen.dart';
import 'capture_screen.dart';
import 'questions_screen.dart';
import 'queue_screen.dart';
import 'results_screen.dart';
import 'students_screen.dart';

class ExamHubScreen extends StatefulWidget {
  const ExamHubScreen({
    super.key,
    required this.exam,
    this.initialTab = 0,
  });

  final Exam exam;
  final int initialTab;

  @override
  State<ExamHubScreen> createState() => _ExamHubScreenState();
}

class _ExamHubScreenState extends State<ExamHubScreen> {
  late int _selectedIndex;
  int? _captureQuestionId;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTab;
  }

  void _jumpToCapture(Question q) {
    setState(() {
      _captureQuestionId = q.questionId;
      _selectedIndex = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();

    final rev = app.workspaceVersion;
    final screens = [
      CaptureScreen(
        exam: widget.exam,
        embedded: true,
        initialQuestionId: _captureQuestionId,
        workspaceVersion: rev,
      ),
      QuestionsScreen(
        exam: widget.exam,
        embedded: true,
        onCaptureQuestion: _jumpToCapture,
        workspaceVersion: rev,
      ),
      StudentsScreen(
        exam: widget.exam,
        embedded: true,
        workspaceVersion: rev,
      ),
      ResultsScreen(
        exam: widget.exam,
        embedded: true,
        workspaceVersion: rev,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.exam.title,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              widget.exam.subject,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: Color(0xFFCBD5E1),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Class Analytics',
            icon: const Icon(Icons.insights_rounded),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AnalyticsScreen(exam: widget.exam),
                ),
              );
            },
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Offline Queue',
                icon: const Icon(Icons.cloud_upload_outlined),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const QueueScreen()),
                  );
                },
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
            tooltip: 'Server Settings',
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
        ],
      ),
      body: Column(
        children: [
          ServerStatusBanner(
            onConfigureTap: app.isServerReachable
                ? () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const QueueScreen()),
                    );
                  }
                : () => showServerSettingsDialog(context),
          ),
          Expanded(
            child: IndexedStack(
              index: _selectedIndex,
              children: screens,
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        indicatorColor: AppColors.tealSoft,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.camera_alt_outlined),
            selectedIcon: Icon(Icons.camera_alt_rounded, color: AppColors.teal),
            label: 'Capture',
          ),
          NavigationDestination(
            icon: Icon(Icons.rule_outlined),
            selectedIcon: Icon(Icons.rule_rounded, color: AppColors.teal),
            label: 'Questions',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline_rounded),
            selectedIcon: Icon(Icons.people_rounded, color: AppColors.teal),
            label: 'Students',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart_rounded, color: AppColors.teal),
            label: 'Results',
          ),
        ],
      ),
    );
  }
}
