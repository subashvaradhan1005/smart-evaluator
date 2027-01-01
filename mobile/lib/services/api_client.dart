import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/models.dart';

class ApiException implements Exception {
  const ApiException({
    required this.message,
    this.statusCode,
    this.code,
    this.isNetworkError = false,
    this.laplacianVariance,
  });

  final String message;
  final int? statusCode;
  final String? code;
  final bool isNetworkError;
  final double? laplacianVariance;

  bool get isBlurRejected => statusCode == 422 && code == 'blur_rejected';
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({
    required String baseUrl,
    this.token,
    http.Client? httpClient,
    List<String>? fallbackBaseUrls,
  })  : _baseUrl = normalizeBaseUrl(baseUrl),
        _client = httpClient ?? http.Client(),
        _fallbackBaseUrls = (fallbackBaseUrls ??
                (httpClient == null ? _defaultFallbackUrls() : const <String>[]))
            .map(normalizeBaseUrl)
            .where((u) => u.isNotEmpty)
            .toList();

  static const String _compiledLanUrl =
      String.fromEnvironment('FALLBACK_LAN_URL', defaultValue: '');

  static List<String> _defaultFallbackUrls() => <String>[
        if (_compiledLanUrl.isNotEmpty) _compiledLanUrl,
        'http://172.20.10.14:8000',
        'http://127.0.0.1:8000',
      ];

  String _baseUrl;
  String? token;
  final http.Client _client;
  final List<String> _fallbackBaseUrls;

  static const Duration healthTimeout = Duration(seconds: 4);
  static const Duration defaultTimeout = Duration(seconds: 12);
  static const Duration uploadTimeout = Duration(seconds: 90);
  static const Duration reevalTimeout = Duration(seconds: 30);

  String get baseUrl => _baseUrl;

  set baseUrl(String value) {
    _baseUrl = normalizeBaseUrl(value);
  }

  /// Strips trailing slashes and any accidental `/api/v1` suffix so callers
  /// always configure the server origin (e.g. `http://192.168.43.1:8000`).
  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.endsWith('/api/v1')) {
      trimmed = trimmed.substring(0, trimmed.length - '/api/v1'.length);
    }
    return trimmed;
  }

  Uri _apiUri(String path, [Map<String, String>? queryParameters]) =>
      _apiUriFor(_baseUrl, path, queryParameters);

  Uri _apiUriFor(
    String origin,
    String path, [
    Map<String, String>? queryParameters,
  ]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$origin/api/v1$normalizedPath')
        .replace(queryParameters: queryParameters);
  }

  /// Resolves a relative `/api/v1/...` or full image URL without leaking bearer tokens in query params.
  String resolveImageUrl(String relativeOrFullUrl) {
    if (relativeOrFullUrl.startsWith('http://') ||
        relativeOrFullUrl.startsWith('https://')) {
      return relativeOrFullUrl;
    }
    return '$_baseUrl${relativeOrFullUrl.startsWith('/') ? '' : '/'}$relativeOrFullUrl';
  }

  /// HTTP headers for authenticated `Image.network` requests.
  Map<String, String> get imageAuthHeaders => {
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  /// Legacy helper (kept for compatibility). Prefer `resolveImageUrl` + `imageAuthHeaders`.
  String authenticatedImageUrl(String relativeOrFullUrl) {
    final base = resolveImageUrl(relativeOrFullUrl);
    final uri = Uri.parse(base);
    if (token == null || token!.isEmpty) return uri.toString();
    final qp = Map<String, String>.from(uri.queryParameters);
    qp['token'] = token!;
    return uri.replace(queryParameters: qp).toString();
  }

  Map<String, String> _headers({bool jsonBody = false}) {
    final headers = <String, String>{
      'Accept': 'application/json',
    };
    if (jsonBody) {
      headers['Content-Type'] = 'application/json';
    }
    if (token != null && token!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Never _wrapNetworkError(Object error) {
    if (error is TimeoutException) {
      throw const ApiException(
        message: 'Server timed out. Check Wi-Fi hotspot or USB connection.',
        isNetworkError: true,
      );
    }
    if (error is SocketException) {
      throw const ApiException(
        message: 'Cannot reach server. Check server IP and ensure laptop server is running.',
        isNetworkError: true,
      );
    }
    if (error is HttpException || error is http.ClientException) {
      throw ApiException(
        message: 'Network error communicating with server: $error',
        isNetworkError: true,
      );
    }
    throw ApiException(
      message: 'Unexpected connection error: $error',
      isNetworkError: true,
    );
  }

  dynamic _parseResponse(http.Response response) {
    if (response.statusCode == 204) return null;

    dynamic body;
    if (response.body.isNotEmpty) {
      try {
        body = jsonDecode(response.body);
      } catch (_) {
        body = response.body;
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return body;
    }

    String? code;
    String message = 'Request failed (${response.statusCode})';
    double? laplacian;

    if (body is Map<String, dynamic>) {
      if (body['code'] != null) code = body['code'].toString();
      if (body['laplacian_variance'] is num) {
        laplacian = (body['laplacian_variance'] as num).toDouble();
      }
      final detail = body['detail'];
      if (detail is Map<String, dynamic>) {
        if (detail['code'] != null) code = detail['code'].toString();
        if (detail['laplacian_variance'] is num) {
          laplacian = (detail['laplacian_variance'] as num).toDouble();
        }
        message = (detail['detail'] ?? detail['message'] ?? message).toString();
      } else if (detail != null) {
        message = detail.toString();
      } else if (body['message'] != null) {
        message = body['message'].toString();
      }
    } else if (body is String && body.trim().isNotEmpty) {
      message = body.trim();
    }

    throw ApiException(
      message: message,
      statusCode: response.statusCode,
      code: code,
      isNetworkError: false,
      laplacianVariance: laplacian,
    );
  }

  Future<String?> _probeWorkingFallback() async {
    for (final candidate in _fallbackBaseUrls) {
      if (candidate == _baseUrl || candidate.isEmpty) continue;
      try {
        final probe = await _client
            .get(
              _apiUriFor(candidate, '/health'),
              headers: const {'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 2));
        if (probe.statusCode >= 200 && probe.statusCode < 300) {
          _baseUrl = candidate;
          return candidate;
        }
      } catch (_) {}
    }
    return null;
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function(String origin) buildCall,
    Duration timeout,
  ) async {
    try {
      return await buildCall(_baseUrl).timeout(timeout);
    } on ApiException {
      rethrow;
    } catch (firstError) {
      final switched = await _probeWorkingFallback();
      if (switched != null) {
        try {
          return await buildCall(switched).timeout(timeout);
        } on ApiException {
          rethrow;
        } catch (secondError) {
          _wrapNetworkError(secondError);
        }
      }
      _wrapNetworkError(firstError);
    }
  }

  // ---- Health & Auth ----

  Future<HealthStatus> checkHealth() async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/health'), headers: {'Accept': 'application/json'}),
      healthTimeout,
    );
    final data = _parseResponse(res) as Map<String, dynamic>;
    return HealthStatus.fromJson(data);
  }

  Future<AuthSession> login({
    required String teacherCode,
    required String passcode,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/auth/login'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'teacher_code': teacherCode.trim(),
          'passcode': passcode,
        }),
      ),
      defaultTimeout,
    );
    final data = _parseResponse(res) as Map<String, dynamic>;
    return AuthSession.fromJson(data);
  }

  Future<void> logout() async {
    final res = await _sendRequest(
      (o) => _client.post(_apiUriFor(o, '/auth/logout'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  Future<Map<String, dynamic>> getMe() async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/auth/me'), headers: _headers()),
      defaultTimeout,
    );
    return _parseResponse(res) as Map<String, dynamic>;
  }

  // ---- Exams, Questions & Students ----

  Future<List<Exam>> getExams() async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/exams'), headers: _headers()),
      defaultTimeout,
    );
    final data = _parseResponse(res);
    final list = data is List
        ? data
        : (data is Map<String, dynamic> ? (data['exams'] as List? ?? []) : []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(Exam.fromJson)
        .toList();
  }

  Future<Exam> createExam({
    required String subject,
    required String title,
    required String examDate,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/exams'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'subject': subject.trim(),
          'title': title.trim(),
          'exam_date': examDate.trim(),
        }),
      ),
      defaultTimeout,
    );
    return Exam.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<Exam> updateExam({
    required int examId,
    String? subject,
    String? title,
    String? examDate,
  }) async {
    final payload = <String, dynamic>{};
    if (subject != null) payload['subject'] = subject.trim();
    if (title != null) payload['title'] = title.trim();
    if (examDate != null) payload['exam_date'] = examDate.trim();
    final res = await _sendRequest(
      (o) => _client.patch(
        _apiUriFor(o, '/exams/$examId'),
        headers: _headers(jsonBody: true),
        body: jsonEncode(payload),
      ),
      defaultTimeout,
    );
    return Exam.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<void> deleteExam(int examId) async {
    final res = await _sendRequest(
      (o) => _client.delete(_apiUriFor(o, '/exams/$examId'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  Future<List<Question>> getQuestions(int examId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/exams/$examId/questions'), headers: _headers()),
      defaultTimeout,
    );
    final data = _parseResponse(res);
    final list = data is List
        ? data
        : (data is Map<String, dynamic> ? (data['questions'] as List? ?? []) : []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(Question.fromJson)
        .toList();
  }

  Future<Question> createQuestion({
    required int examId,
    required int number,
    required String text,
    required double maxMarks,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/exams/$examId/questions'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'number': number,
          'text': text.trim(),
          'max_marks': maxMarks,
        }),
      ),
      defaultTimeout,
    );
    return Question.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<Question> updateQuestion({
    required int questionId,
    int? number,
    String? text,
    double? maxMarks,
  }) async {
    final payload = <String, dynamic>{};
    if (number != null) payload['number'] = number;
    if (text != null) payload['text'] = text.trim();
    if (maxMarks != null) payload['max_marks'] = maxMarks;
    final res = await _sendRequest(
      (o) => _client.patch(
        _apiUriFor(o, '/questions/$questionId'),
        headers: _headers(jsonBody: true),
        body: jsonEncode(payload),
      ),
      defaultTimeout,
    );
    return Question.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<void> deleteQuestion(int questionId) async {
    final res = await _sendRequest(
      (o) => _client.delete(_apiUriFor(o, '/questions/$questionId'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  Future<List<Student>> getStudents(int examId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/exams/$examId/students'), headers: _headers()),
      defaultTimeout,
    );
    final data = _parseResponse(res);
    final list = data is List
        ? data
        : (data is Map<String, dynamic> ? (data['students'] as List? ?? []) : []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(Student.fromJson)
        .toList();
  }

  Future<Student> createStudent({
    required int examId,
    required String rollNo,
    required String name,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/exams/$examId/students'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'roll_no': rollNo.trim(),
          'name': name.trim(),
        }),
      ),
      defaultTimeout,
    );
    return Student.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<BulkStudentImportResult> bulkImportStudents({
    required int examId,
    required String csvText,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/exams/$examId/students/bulk'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({'csv_text': csvText}),
      ),
      defaultTimeout,
    );
    return BulkStudentImportResult.fromJson(
      _parseResponse(res) as Map<String, dynamic>,
    );
  }

  Future<Student> updateStudent({
    required int studentId,
    String? rollNo,
    String? name,
  }) async {
    final payload = <String, dynamic>{};
    if (rollNo != null) payload['roll_no'] = rollNo.trim();
    if (name != null) payload['name'] = name.trim();
    final res = await _sendRequest(
      (o) => _client.patch(
        _apiUriFor(o, '/students/$studentId'),
        headers: _headers(jsonBody: true),
        body: jsonEncode(payload),
      ),
      defaultTimeout,
    );
    return Student.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<void> deleteStudent(int studentId) async {
    final res = await _sendRequest(
      (o) => _client.delete(_apiUriFor(o, '/students/$studentId'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  // ---- Rubric Points & Distractors ----

  Future<RubricBundle> getRubric(int questionId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/questions/$questionId/rubric'), headers: _headers()),
      defaultTimeout,
    );
    return RubricBundle.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> createRubricPoint({
    required int questionId,
    required String text,
    required double marks,
    required List<String> keywords,
    required bool isDistractor,
    int? parentPointId,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/questions/$questionId/rubric'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'text': text.trim(),
          'marks': isDistractor ? 0.0 : marks,
          'keywords': keywords,
          'is_distractor': isDistractor,
          'parent_point_id': isDistractor ? parentPointId : null,
        }),
      ),
      reevalTimeout,
    );
    return _parseResponse(res) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateRubricPoint({
    required int pointId,
    required String text,
    required double marks,
    required List<String> keywords,
    required bool isDistractor,
    int? parentPointId,
  }) async {
    final res = await _sendRequest(
      (o) => _client.patch(
        _apiUriFor(o, '/rubric/$pointId'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({
          'text': text.trim(),
          'marks': isDistractor ? 0.0 : marks,
          'keywords': keywords,
          'is_distractor': isDistractor,
          'parent_point_id': isDistractor ? parentPointId : null,
        }),
      ),
      reevalTimeout,
    );
    return _parseResponse(res) as Map<String, dynamic>;
  }

  Future<RubricDryRunResult> dryRunRubric({
    required int questionId,
    required String transcript,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/questions/$questionId/rubric/dry-run'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({'transcript': transcript}),
      ),
      reevalTimeout,
    );
    return RubricDryRunResult.fromJson(
      _parseResponse(res) as Map<String, dynamic>,
    );
  }

  Future<void> deleteRubricPoint(int pointId) async {
    final res = await _sendRequest(
      (o) => _client.delete(_apiUriFor(o, '/rubric/$pointId'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  // ---- Answers ----

  Future<AnswerDetail> uploadAnswer({
    required int questionId,
    required int studentId,
    required String imagePath,
  }) async {
    final response = await _sendRequest(
      (o) async {
        final request = http.MultipartRequest('POST', _apiUriFor(o, '/answers'));
        if (token != null && token!.isNotEmpty) {
          request.headers['Authorization'] = 'Bearer $token';
        }
        request.headers['Accept'] = 'application/json';
        request.fields['question_id'] = questionId.toString();
        request.fields['student_id'] = studentId.toString();
        request.files.add(await http.MultipartFile.fromPath('image', imagePath));
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      },
      uploadTimeout,
    );
    final data = _parseResponse(response) as Map<String, dynamic>;
    return AnswerDetail.fromJson(data);
  }

  Future<List<AnswerSummary>> getAnswers({
    int? examId,
    int? questionId,
    int? studentId,
    String? status,
  }) async {
    final qp = <String, String>{};
    if (examId != null) qp['exam_id'] = examId.toString();
    if (questionId != null) qp['question_id'] = questionId.toString();
    if (studentId != null) qp['student_id'] = studentId.toString();
    if (status != null && status.isNotEmpty) qp['status'] = status;

    final res = await _sendRequest(
      (o) => _client.get(
        _apiUriFor(o, '/answers', qp.isEmpty ? null : qp),
        headers: _headers(),
      ),
      defaultTimeout,
    );
    final data = _parseResponse(res);
    final list = data is List
        ? data
        : (data is Map<String, dynamic> ? (data['answers'] as List? ?? []) : []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(AnswerSummary.fromJson)
        .toList();
  }

  Future<AnswerDetail> getAnswer(int answerId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/answers/$answerId'), headers: _headers()),
      defaultTimeout,
    );
    return AnswerDetail.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<AnswerDetail> patchAnswer({
    required int answerId,
    String? correctedTranscript,
    bool? resetTranscript,
    double? finalMark,
    bool? accept,
  }) async {
    final payload = <String, dynamic>{};
    if (correctedTranscript != null) {
      payload['corrected_transcript'] = correctedTranscript;
    }
    if (resetTranscript != null) {
      payload['reset_transcript'] = resetTranscript;
    }
    if (finalMark != null) {
      payload['final_mark'] = finalMark;
    }
    if (accept != null) {
      payload['accept'] = accept;
    }

    final res = await _sendRequest(
      (o) => _client.patch(
        _apiUriFor(o, '/answers/$answerId'),
        headers: _headers(jsonBody: true),
        body: jsonEncode(payload),
      ),
      reevalTimeout,
    );
    return AnswerDetail.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<void> deleteAnswer(int answerId) async {
    final res = await _sendRequest(
      (o) => _client.delete(_apiUriFor(o, '/answers/$answerId'), headers: _headers()),
      defaultTimeout,
    );
    _parseResponse(res);
  }

  Future<AnswerDetail> reevaluateAnswer(int answerId) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/answers/$answerId/reevaluate'),
        headers: _headers(),
      ),
      reevalTimeout,
    );
    return AnswerDetail.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  // ---- Results & Export ----

  Future<ExamResults> getExamResults(int examId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/exams/$examId/results'), headers: _headers()),
      defaultTimeout,
    );
    final data = _parseResponse(res);
    return ExamResults.fromDynamic(data, fallbackExamId: examId);
  }

  Future<ExamAnalytics> getExamAnalytics(int examId) async {
    final res = await _sendRequest(
      (o) => _client.get(_apiUriFor(o, '/exams/$examId/analytics'), headers: _headers()),
      defaultTimeout,
    );
    return ExamAnalytics.fromJson(_parseResponse(res) as Map<String, dynamic>);
  }

  Future<BatchConfirmResult> batchConfirmExam({
    required int examId,
    double minOcrConfidence = 0.70,
  }) async {
    final res = await _sendRequest(
      (o) => _client.post(
        _apiUriFor(o, '/exams/$examId/batch-confirm'),
        headers: _headers(jsonBody: true),
        body: jsonEncode({'min_ocr_confidence': minOcrConfidence}),
      ),
      defaultTimeout,
    );
    return BatchConfirmResult.fromJson(
      _parseResponse(res) as Map<String, dynamic>,
    );
  }

  Future<String> exportExamCsv(int examId, {String format = 'summary'}) async {
    final res = await _sendRequest(
      (o) => _client.get(
        _apiUriFor(o, '/exams/$examId/export', {'format': format}),
        headers: {
          if (token != null && token!.isNotEmpty)
            'Authorization': 'Bearer $token',
          'Accept': 'text/csv',
        },
      ),
      defaultTimeout,
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return res.body;
    }
    _parseResponse(res);
    throw const ApiException(message: 'Failed to export CSV');
  }

  void dispose() {
    _client.close();
  }
}
