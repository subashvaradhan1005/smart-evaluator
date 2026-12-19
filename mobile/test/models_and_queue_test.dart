import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_evaluator/models/models.dart';
import 'package:smart_evaluator/services/api_client.dart';
import 'package:smart_evaluator/services/offline_queue_service.dart';
import 'package:smart_evaluator/theme/app_theme.dart';

void main() {
  group('Models JSON parsing', () {
    test('parses AnswerDetail with point_matches and flags', () {
      final json = <String, dynamic>{
        'answer_id': 42,
        'question_id': 7,
        'question_text': 'Define osmosis',
        'max_marks': 3.0,
        'student_id': 12,
        'student_roll_no': '17',
        'student_name': 'Ananya R',
        'image_url': '/api/v1/answers/42/image',
        'raw_transcript': 'water moves accross the membrain',
        'corrected_transcript': null,
        'ocr_confidence': 0.91,
        'line_count': 3,
        'flags': ['near_threshold', 'distractor_matched'],
        'proposed_mark': 1.5,
        'final_mark': null,
        'status': 'pending_review',
        'point_matches': [
          {
            'match_id': 1,
            'point_id': 10,
            'point_text': 'Movement of water or solvent',
            'point_max_marks': 1.0,
            'matched_span': 'water moves accross the membrain',
            'similarity': 0.79,
            'awarded': 1.0,
            'matched_distractor_id': null,
            'matched_distractor_text': null,
            'is_flagged': false,
            'flag_reason': null,
          },
          {
            'match_id': 2,
            'point_id': 11,
            'point_text': 'From high to low water concentration',
            'point_max_marks': 1.0,
            'matched_span': 'solute moves',
            'similarity': 0.58,
            'awarded': 0.0,
            'matched_distractor_id': 20,
            'matched_distractor_text': 'Movement of solute particles',
            'is_flagged': true,
            'flag_reason': 'distractor_matched',
          },
        ],
        'created_at': '2026-12-20T10:00:00Z',
        'confirmed_at': null,
      };

      final detail = AnswerDetail.fromJson(json);
      expect(detail.answerId, 42);
      expect(detail.studentRollNo, '17');
      expect(detail.hasFlags, isTrue);
      expect(detail.activeTranscript, 'water moves accross the membrain');
      expect(detail.effectiveMark, 1.5);
      expect(detail.pointMatches.length, 2);
      expect(detail.pointMatches[1].isDistractorTriggered, isTrue);
      expect(
        detail.pointMatches[1].matchedDistractorText,
        'Movement of solute particles',
      );
    });

    test('parses RubricBundle with distractor parent_point_id', () {
      final json = <String, dynamic>{
        'question': {
          'question_id': 1,
          'exam_id': 2,
          'number': 1,
          'text': 'Define osmosis',
          'max_marks': 3.0,
        },
        'rubric_points': [
          {
            'point_id': 10,
            'question_id': 1,
            'text': 'Movement of water or solvent',
            'marks': 1.0,
            'keywords': ['water', 'solvent'],
            'is_distractor': false,
            'parent_point_id': null,
          },
          {
            'point_id': 11,
            'question_id': 1,
            'text': 'Movement of solute particles',
            'marks': 0.0,
            'keywords': ['solute'],
            'is_distractor': true,
            'parent_point_id': 10,
          },
        ],
        'non_distractor_sum': 1.0,
        'exceeds_max': false,
        'warning': null,
      };

      final bundle = RubricBundle.fromJson(json);
      expect(bundle.question.maxMarks, 3.0);
      expect(bundle.rubricPoints.length, 2);
      expect(bundle.rubricPoints[0].keywords, ['water', 'solvent']);
      expect(bundle.rubricPoints[1].isDistractor, isTrue);
      expect(bundle.rubricPoints[1].parentPointId, 10);
      expect(bundle.exceedsMax, isFalse);
    });

    test('parses ExamResults from both wrapped object and raw list', () {
      final wrapped = ExamResults.fromDynamic({
        'exam_id': 5,
        'max_possible': 10.0,
        'results': [
          {
            'student_id': 1,
            'roll_no': '17',
            'name': 'Ananya R',
            'total_confirmed_marks': 8.5,
            'max_possible': 10.0,
            'confirmed_count': 3,
            'pending_count': 1,
            'override_count': 1,
          },
        ],
      });
      expect(wrapped.examId, 5);
      expect(wrapped.results.single.totalConfirmedMarks, 8.5);
      expect(wrapped.results.single.overrideCount, 1);

      final rawList = ExamResults.fromDynamic([
        {
          'student_id': 2,
          'roll_no': '18',
          'name': 'Ravi K',
          'total_confirmed_marks': 9.0,
          'max_marks': 10.0,
          'answers_confirmed': 4,
          'answers_pending': 0,
          'overridden_count': 0,
        },
      ], fallbackExamId: 9);
      expect(rawList.examId, 9);
      expect(rawList.results.single.confirmedCount, 4);
      expect(rawList.maxPossible, 10.0);
    });

    test('formatMarks renders clean classroom numbers', () {
      expect(formatMarks(3.0), '3');
      expect(formatMarks(1.5), '1.5');
      expect(formatMarks(0.25), '0.25');
    });

    test('parses ExamAnalytics, BulkStudentImportResult, and RubricDryRunResult', () {
      final analytics = ExamAnalytics.fromJson({
        'exam_id': 1,
        'exam_title': 'Unit Test 1',
        'subject': 'Biology',
        'max_marks': 5.0,
        'student_count': 3,
        'graded_student_count': 2,
        'mean_score': 4.0,
        'median_score': 4.0,
        'highest_score': 4.5,
        'lowest_score': 3.5,
        'total_answers': 4,
        'confirmed_count': 3,
        'pending_count': 1,
        'overridden_count': 1,
        'mean_override_delta': 0.25,
        'score_buckets': [
          {'label': '75–100%', 'count': 2},
        ],
        'question_stats': [
          {
            'question_id': 1,
            'number': 1,
            'text': 'Define osmosis',
            'max_marks': 3.0,
            'graded_count': 2,
            'pending_count': 1,
            'average_mark': 2.5,
            'accuracy_ratio': 0.8333,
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
      });
      expect(analytics.meanScore, 4.0);
      expect(analytics.scoreBuckets.single.count, 2);
      expect(analytics.questionStats.single.averageMark, 2.5);
      expect(analytics.topMisconceptions.single.triggerCount, 2);

      final bulk = BulkStudentImportResult.fromJson({
        'created_count': 2,
        'skipped_count': 1,
        'students': [
          {'student_id': 1, 'exam_id': 1, 'roll_no': '101', 'name': 'Aarav'},
          {'student_id': 2, 'exam_id': 1, 'roll_no': '102', 'name': 'Diya'},
        ],
      });
      expect(bulk.createdCount, 2);
      expect(bulk.skippedCount, 1);
      expect(bulk.students.length, 2);

      final dry = RubricDryRunResult.fromJson({
        'question_id': 1,
        'max_marks': 3.0,
        'proposed_mark': 2.0,
        'raw_total': 2.0,
        'flags': ['negation_mismatch'],
        'point_matches': [
          {
            'match_id': 1,
            'point_id': 1,
            'point_text': 'Movement of water',
            'point_max_marks': 1.0,
            'matched_span': 'water does not move',
            'similarity': 0.71,
            'awarded': 0.0,
            'is_flagged': true,
            'flag_reason': 'negation_mismatch',
          },
        ],
      });
      expect(dry.proposedMark, 2.0);
      expect(dry.pointMatches.single.isNegationTriggered, isTrue);
      expect(flagLabel('negation_mismatch'), 'Negation mismatch');
    });
  });

  group('ApiClient error distinction', () {
    test('normalizes server URL with trailing slash or /api/v1', () {
      expect(
        ApiClient.normalizeBaseUrl('http://192.168.43.1:8000/api/v1/'),
        'http://192.168.43.1:8000',
      );
      expect(
        ApiClient.normalizeBaseUrl('  http://127.0.0.1:8000/  '),
        'http://127.0.0.1:8000',
      );
    });

    test('422 blur_rejected is NOT treated as a network error', () async {
      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'blur_rejected',
            'detail': 'Image is too blurry.',
            'laplacian_variance': 42.3,
          }),
          422,
          headers: {'content-type': 'application/json'},
        );
      });

      final tempDir = Directory.systemTemp.createTempSync('blur_test_');
      final imgFile = File('${tempDir.path}/sample.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final client = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        token: 'abc',
        httpClient: mockHttp,
      );

      try {
        await client.uploadAnswer(
          questionId: 1,
          studentId: 1,
          imagePath: imgFile.path,
        );
        fail('Expected ApiException');
      } on ApiException catch (e) {
        expect(e.isBlurRejected, isTrue);
        expect(e.isNetworkError, isFalse);
        expect(e.statusCode, 422);
        expect(e.laplacianVariance, 42.3);
      } finally {
        client.dispose();
        tempDir.deleteSync(recursive: true);
      }
    });

    test('socket/client exception IS treated as a network error', () async {
      final mockHttp = MockClient((request) async {
        throw const SocketException('Connection refused');
      });

      final client = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        httpClient: mockHttp,
      );

      try {
        await client.checkHealth();
        fail('Expected ApiException');
      } on ApiException catch (e) {
        expect(e.isNetworkError, isTrue);
        expect(e.isBlurRejected, isFalse);
      } finally {
        client.dispose();
      }
    });
  });

  group('OfflineQueueService persistence and retry logic', () {
    late Directory tempDir;
    late File sampleImage;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('queue_test_');
      sampleImage = File('${tempDir.path}/answer.jpg')
        ..writeAsBytesSync([10, 20, 30, 40]);
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('encodes and decodes queue metadata cleanly', () {
      const item = QueuedSubmission(
        id: 'q_1',
        examId: 2,
        questionId: 5,
        questionText: 'Q1: Define osmosis',
        studentId: 8,
        studentLabel: '17 · Ananya R',
        localImagePath: '/tmp/q_1.jpg',
        createdAt: '2026-12-20T10:00:00Z',
        attempts: 2,
        lastError: 'Timed out',
      );
      final encoded = OfflineQueueService.encodeQueue([item]);
      final decoded = OfflineQueueService.decodeQueue(encoded);
      expect(decoded.length, 1);
      expect(decoded.single.id, 'q_1');
      expect(decoded.single.attempts, 2);
      expect(decoded.single.isRejected, isFalse);
    });

    test('persists copied photo and removes item after successful retry',
        () async {
      final queue = OfflineQueueService(baseDirectory: tempDir);
      final saved = await queue.enqueue(
        examId: 1,
        questionId: 3,
        questionText: 'Q1: Define osmosis',
        studentId: 7,
        studentLabel: '17 · Ananya R',
        sourceImagePath: sampleImage.path,
      );
      expect(File(saved.localImagePath).existsSync(), isTrue);
      expect(queue.length, 1);

      // Reload from disk into a fresh service instance.
      final reloaded = OfflineQueueService(baseDirectory: tempDir);
      await reloaded.load();
      expect(reloaded.length, 1);

      final mockOk = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'answer_id': 99,
            'question_id': 3,
            'question_text': 'Define osmosis',
            'max_marks': 3.0,
            'student_id': 7,
            'student_roll_no': '17',
            'student_name': 'Ananya R',
            'image_url': '/api/v1/answers/99/image',
            'raw_transcript': 'water moves',
            'ocr_confidence': 0.9,
            'line_count': 1,
            'flags': [],
            'proposed_mark': 2.0,
            'status': 'pending_review',
            'point_matches': [],
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        token: 'tok',
        httpClient: mockOk,
      );

      final outcome = await reloaded.retryAll(api);
      expect(outcome.uploaded, 1);
      expect(outcome.stillQueued, 0);
      expect(reloaded.length, 0);
      expect(File(saved.localImagePath).existsSync(), isFalse);
      api.dispose();
    });

    test('marks 422 blur_rejected as rejected instead of retrying forever',
        () async {
      final queue = OfflineQueueService(baseDirectory: tempDir);
      await queue.enqueue(
        questionId: 3,
        questionText: 'Q1',
        studentId: 7,
        studentLabel: '17 · Ananya R',
        sourceImagePath: sampleImage.path,
      );

      final mockBlur = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'blur_rejected',
            'detail': 'Too blurry',
            'laplacian_variance': 25.0,
          }),
          422,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        token: 'tok',
        httpClient: mockBlur,
      );

      final outcome = await queue.retryAll(api);
      expect(outcome.uploaded, 0);
      expect(outcome.rejected, 1);
      expect(queue.items.single.isRejected, isTrue);
      expect(queue.retryableCount, 0);
      expect(queue.items.single.lastError, contains('blurry'));
      api.dispose();
    });
  });
}
