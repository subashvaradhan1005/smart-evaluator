import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_evaluator/models/models.dart';
import 'package:smart_evaluator/screens/analytics_screen.dart';
import 'package:smart_evaluator/screens/login_screen.dart';
import 'package:smart_evaluator/screens/review_screen.dart';
import 'package:smart_evaluator/screens/rubric_editor_screen.dart';
import 'package:smart_evaluator/screens/student_script_screen.dart';
import 'package:smart_evaluator/screens/students_screen.dart';
import 'package:smart_evaluator/services/api_client.dart';
import 'package:smart_evaluator/services/offline_queue_service.dart';
import 'package:smart_evaluator/state/app_state.dart';
import 'package:smart_evaluator/theme/app_theme.dart';

Widget _wrapWithState(Widget child, MockClient mockHttp, Directory tempDir) {
  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:8000',
    token: 'test-token',
    httpClient: mockHttp,
  );
  final state = AppState(
    apiClient: api,
    queueService: OfflineQueueService(baseDirectory: tempDir),
  );
  return ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp(
      theme: AppTheme.light(),
      home: child,
    ),
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('widget_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets('LoginScreen validates empty inputs and shows server error',
      (tester) async {
    final mockHttp = MockClient((req) async {
      throw const SocketException('Connection refused');
    });

    await tester.pumpWidget(
      _wrapWithState(const LoginScreen(), mockHttp, tempDir),
    );

    expect(find.text('Smart Evaluator'), findsOneWidget);
    await tester.tap(find.text('Sign In'));
    await tester.pump();

    expect(find.text('Enter your teacher code'), findsOneWidget);
    expect(find.text('Enter your passcode'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Teacher Code'),
      'TEACHER01',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Passcode'),
      'smart1234',
    );
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();

    // Auto-expands server URL settings when server is unreachable
    expect(find.text('Save & Test Connection'), findsOneWidget);
  });

  testWidgets(
      'ReviewScreen auto-expands flagged evidence, guards unsaved transcript edits, and validates override',
      (tester) async {
    final mockHttp = MockClient((req) async {
      if (req.method == 'PATCH' && req.url.path.endsWith('/answers/42')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final overrideMark = (body['final_mark'] as num?)?.toDouble();
        return http.Response(
          jsonEncode({
            'answer_id': 42,
            'question_id': 1,
            'question_text': 'Define osmosis',
            'max_marks': 3.0,
            'student_id': 7,
            'student_roll_no': '17',
            'student_name': 'Ananya R',
            'image_url': '',
            'raw_transcript': 'water does not move across membrane',
            'corrected_transcript': body['corrected_transcript'],
            'ocr_confidence': 0.92,
            'line_count': 2,
            'flags': ['negation_mismatch'],
            'proposed_mark': 2.0,
            'final_mark': overrideMark ?? (body['accept'] == true ? 2.0 : null),
            'status': overrideMark != null
                ? 'overridden'
                : (body['accept'] == true ? 'confirmed' : 'pending_review'),
            'point_matches': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    const flaggedAnswer = AnswerDetail(
      answerId: 42,
      questionId: 1,
      questionText: 'Define osmosis',
      maxMarks: 3.0,
      studentId: 7,
      studentRollNo: '17',
      studentName: 'Ananya R',
      imageUrl: '',
      rawTranscript: 'water does not move across membrane',
      ocrConfidence: 0.92,
      lineCount: 2,
      flags: ['negation_mismatch'],
      proposedMark: 2.0,
      status: 'pending_review',
      pointMatches: [
        PointMatch(
          matchId: 1,
          pointId: 1,
          pointText: 'Movement of water or solvent',
          pointMaxMarks: 1.0,
          matchedSpan: 'water does not move',
          similarity: 0.70,
          awarded: 0.0,
          isFlagged: true,
          flagReason: 'negation_mismatch',
        ),
      ],
    );

    await tester.pumpWidget(
      _wrapWithState(
        const ReviewScreen(initialAnswer: flaggedAnswer),
        mockHttp,
        tempDir,
      ),
    );

    // Table 8: Flag banner and negation evidence auto-expanded
    expect(find.text('Review Recommended — Flagged'), findsOneWidget);
    expect(find.text('Negation mismatch'), findsWidgets);
    expect(
      find.text(
        'Explicit negation contradicts rubric concept — awarded 0 marks.',
      ),
      findsOneWidget,
    );

    // Scroll down the ListView to the auto-expanded Transcript TextField
    final transcriptField = find.byType(TextField);
    await tester.scrollUntilVisible(
      transcriptField,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(transcriptField, findsOneWidget);
    await tester.enterText(
      transcriptField,
      'water moves across a semi-permeable membrane',
    );
    await tester.tap(find.text('Accept 2'));
    await tester.pumpAndSettle();

    expect(find.text('Unsaved Transcript Edits'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Open Override dialog and verify max_marks validation + quick stepper chips
    await tester.tap(find.text('Override'));
    await tester.pumpAndSettle();
    expect(find.text('Override Final Mark'), findsOneWidget);

    final overrideInput = find.widgetWithText(TextFormField, 'Final Mark (0 to 3)');
    await tester.enterText(overrideInput, '5');
    await tester.tap(find.text('Save Override'));
    await tester.pump();
    expect(find.text('Cannot exceed 3'), findsOneWidget);

    await tester.tap(find.text('Max (3)'));
    await tester.pump();
    await tester.tap(find.text('-0.5'));
    await tester.pump();
    expect(find.text('2.5'), findsOneWidget);
  });

  testWidgets('AnalyticsScreen renders KPIs, distribution, and misconceptions',
      (tester) async {
    final mockHttp = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'exam_id': 1,
          'exam_title': 'Unit Test 1',
          'subject': 'Biology',
          'max_marks': 5.0,
          'student_count': 3,
          'graded_student_count': 3,
          'mean_score': 4.2,
          'median_score': 4.5,
          'highest_score': 5.0,
          'lowest_score': 3.0,
          'total_answers': 6,
          'confirmed_count': 6,
          'pending_count': 0,
          'overridden_count': 1,
          'mean_override_delta': 0.15,
          'score_buckets': [
            {'label': '75–100%', 'count': 3},
          ],
          'question_stats': [
            {
              'question_id': 1,
              'number': 1,
              'text': 'Define osmosis',
              'max_marks': 3.0,
              'graded_count': 3,
              'pending_count': 0,
              'average_mark': 2.5,
              'accuracy_ratio': 0.83,
            },
          ],
          'top_misconceptions': [
            {
              'question_number': 1,
              'label': 'From high to low solute concentration',
              'kind': 'distractor',
              'trigger_count': 2,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    const exam = Exam(
      examId: 1,
      subject: 'Biology',
      title: 'Unit Test 1',
      examDate: '2026-12-20',
    );

    await tester.pumpWidget(
      _wrapWithState(const AnalyticsScreen(exam: exam), mockHttp, tempDir),
    );
    await tester.pumpAndSettle();

    expect(find.text('Class Mean'), findsOneWidget);
    expect(find.text('4.2 / 5'), findsOneWidget);
    expect(find.text('Misconception Radar'), findsOneWidget);
    expect(
      find.text('From high to low solute concentration'),
      findsOneWidget,
    );
  });

  testWidgets(
      'StudentScriptScreen renders confirmed and uncaptured questions cleanly',
      (tester) async {
    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/questions')) {
        return http.Response(
          jsonEncode([
            {
              'question_id': 1,
              'exam_id': 1,
              'number': 1,
              'text': 'Define osmosis',
              'max_marks': 3.0,
            },
            {
              'question_id': 2,
              'exam_id': 1,
              'number': 2,
              'text': 'State Newton second law',
              'max_marks': 2.0,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.url.path.endsWith('/answers')) {
        return http.Response(
          jsonEncode([
            {
              'answer_id': 10,
              'exam_id': 1,
              'question_id': 1,
              'question_number': 1,
              'question_text': 'Define osmosis',
              'max_marks': 3.0,
              'student_id': 7,
              'student_roll_no': '17',
              'student_name': 'Ananya R',
              'proposed_mark': 3.0,
              'final_mark': 3.0,
              'status': 'confirmed',
              'flags': [],
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('[]', 200);
    });

    const exam = Exam(
      examId: 1,
      subject: 'Biology',
      title: 'Unit Test 1',
      examDate: '2026-12-20',
    );
    const student = Student(
      studentId: 7,
      examId: 1,
      rollNo: '17',
      name: 'Ananya R',
    );

    await tester.pumpWidget(
      _wrapWithState(
        const StudentScriptScreen(exam: exam, student: student),
        mockHttp,
        tempDir,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CONFIRMED'), findsOneWidget);
    expect(find.text('View / Re-grade'), findsOneWidget);
    expect(find.text('NOT CAPTURED'), findsOneWidget);
    expect(find.text('Capture Answer'), findsOneWidget);
  });

  testWidgets('StudentsScreen bulk CSV import dialog imports roster',
      (tester) async {
    var students = <Map<String, dynamic>>[];
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/students')) {
        return http.Response(
          jsonEncode(students),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.method == 'POST' && req.url.path.endsWith('/students/bulk')) {
        students = [
          {'student_id': 1, 'exam_id': 1, 'roll_no': '101', 'name': 'Aarav S'},
          {'student_id': 2, 'exam_id': 1, 'roll_no': '102', 'name': 'Diya P'},
        ];
        return http.Response(
          jsonEncode({
            'created_count': 2,
            'skipped_count': 0,
            'students': students,
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('[]', 200);
    });

    const exam = Exam(
      examId: 1,
      subject: 'Biology',
      title: 'Unit Test 1',
      examDate: '2026-12-20',
    );

    await tester.pumpWidget(
      _wrapWithState(const StudentsScreen(exam: exam), mockHttp, tempDir),
    );
    await tester.pumpAndSettle();

    expect(find.text('No students added'), findsOneWidget);
    await tester.tap(find.text('Bulk CSV'));
    await tester.pumpAndSettle();

    expect(find.text('Bulk Import Roster'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Roll No, Student Name'),
      '101, Aarav S\n102, Diya P',
    );
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(find.text('Aarav S'), findsOneWidget);
    expect(find.text('Diya P'), findsOneWidget);
  });

  testWidgets('RubricEditorScreen Test Rubric sandbox previews dry-run marks',
      (tester) async {
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/rubric')) {
        return http.Response(
          jsonEncode({
            'question': {
              'question_id': 1,
              'exam_id': 1,
              'number': 1,
              'text': 'Define osmosis',
              'max_marks': 3.0,
            },
            'rubric_points': [
              {
                'point_id': 10,
                'question_id': 1,
                'text': 'Movement of water or solvent',
                'marks': 3.0,
                'keywords': ['water'],
                'is_distractor': false,
              },
            ],
            'non_distractor_sum': 3.0,
            'exceeds_max': false,
            'warning': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.method == 'POST' && req.url.path.endsWith('/rubric/dry-run')) {
        return http.Response(
          jsonEncode({
            'question_id': 1,
            'max_marks': 3.0,
            'proposed_mark': 3.0,
            'raw_total': 3.0,
            'flags': [],
            'point_matches': [
              {
                'match_id': 1,
                'point_id': 10,
                'point_text': 'Movement of water or solvent',
                'point_max_marks': 3.0,
                'matched_span': 'water moves',
                'similarity': 0.88,
                'awarded': 3.0,
                'is_flagged': false,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    const question = Question(
      questionId: 1,
      examId: 1,
      number: 1,
      text: 'Define osmosis',
      maxMarks: 3.0,
    );

    await tester.pumpWidget(
      _wrapWithState(
        const RubricEditorScreen(question: question),
        mockHttp,
        tempDir,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BALANCED'), findsOneWidget);
    await tester.tap(find.text('Test Rubric'));
    await tester.pumpAndSettle();

    expect(find.text('Test Rubric Sandbox'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Sample Student Transcript'),
      'water moves across membrane',
    );
    await tester.tap(find.text('Run Preview'));
    await tester.pumpAndSettle();

    expect(find.text('Preview Proposed Mark:'), findsOneWidget);
    expect(find.text('sim 0.88'), findsOneWidget);
  });
}
