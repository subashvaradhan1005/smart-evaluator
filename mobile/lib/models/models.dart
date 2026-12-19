int _asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

int? _asNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

double _asDouble(dynamic value, [double fallback = 0.0]) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

double? _asNullableDouble(dynamic value) {
  if (value == null) return null;
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

bool _asBool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final lower = value.toLowerCase();
    if (lower == 'true' || lower == '1') return true;
    if (lower == 'false' || lower == '0') return false;
  }
  return fallback;
}

List<String> _asStringList(dynamic value) {
  if (value is List) {
    return value.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
  }
  return const [];
}

class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.ocrModel,
    required this.ocrLoaded,
    required this.embedderModel,
    required this.embedderLoaded,
    required this.device,
  });

  final String status;
  final String ocrModel;
  final bool ocrLoaded;
  final String embedderModel;
  final bool embedderLoaded;
  final String device;

  bool get isOk => status.toLowerCase() == 'ok';
  bool get modelsReady => ocrLoaded && embedderLoaded;

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    return HealthStatus(
      status: (json['status'] ?? 'unknown').toString(),
      ocrModel: (json['ocr_model'] ?? '').toString(),
      ocrLoaded: _asBool(json['ocr_loaded']),
      embedderModel: (json['embedder_model'] ?? '').toString(),
      embedderLoaded: _asBool(json['embedder_loaded']),
      device: (json['device'] ?? 'cpu').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'ocr_model': ocrModel,
        'ocr_loaded': ocrLoaded,
        'embedder_model': embedderModel,
        'embedder_loaded': embedderLoaded,
        'device': device,
      };
}

class AuthSession {
  const AuthSession({
    required this.token,
    required this.teacherId,
    required this.teacherCode,
    this.expiresAt,
  });

  final String token;
  final int teacherId;
  final String teacherCode;
  final String? expiresAt;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      token: (json['token'] ?? '').toString(),
      teacherId: _asInt(json['teacher_id']),
      teacherCode: (json['teacher_code'] ?? '').toString(),
      expiresAt: json['expires_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'token': token,
        'teacher_id': teacherId,
        'teacher_code': teacherCode,
        'expires_at': expiresAt,
      };
}

class Exam {
  const Exam({
    required this.examId,
    required this.subject,
    required this.title,
    required this.examDate,
    this.questionCount = 0,
    this.studentCount = 0,
    this.answerCount = 0,
    this.confirmedCount = 0,
  });

  final int examId;
  final String subject;
  final String title;
  final String examDate;
  final int questionCount;
  final int studentCount;
  final int answerCount;
  final int confirmedCount;

  factory Exam.fromJson(Map<String, dynamic> json) {
    return Exam(
      examId: _asInt(json['exam_id'] ?? json['id']),
      subject: (json['subject'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      examDate: (json['exam_date'] ?? '').toString(),
      questionCount: _asInt(json['question_count']),
      studentCount: _asInt(json['student_count']),
      answerCount: _asInt(json['answer_count']),
      confirmedCount: _asInt(json['confirmed_count']),
    );
  }

  Map<String, dynamic> toJson() => {
        'exam_id': examId,
        'subject': subject,
        'title': title,
        'exam_date': examDate,
        'question_count': questionCount,
        'student_count': studentCount,
        'answer_count': answerCount,
        'confirmed_count': confirmedCount,
      };
}

class Question {
  const Question({
    required this.questionId,
    required this.examId,
    required this.number,
    required this.text,
    required this.maxMarks,
    this.rubricSum = 0.0,
    this.rubricExceedsMax = false,
    this.rubricCount = 0,
    this.distractorCount = 0,
  });

  final int questionId;
  final int examId;
  final int number;
  final String text;
  final double maxMarks;
  final double rubricSum;
  final bool rubricExceedsMax;
  final int rubricCount;
  final int distractorCount;

  factory Question.fromJson(Map<String, dynamic> json) {
    return Question(
      questionId: _asInt(json['question_id'] ?? json['id']),
      examId: _asInt(json['exam_id']),
      number: _asInt(json['number'], 1),
      text: (json['text'] ?? '').toString(),
      maxMarks: _asDouble(json['max_marks']),
      rubricSum: _asDouble(json['rubric_sum']),
      rubricExceedsMax: _asBool(json['rubric_exceeds_max']),
      rubricCount: _asInt(json['rubric_count']),
      distractorCount: _asInt(json['distractor_count']),
    );
  }

  Map<String, dynamic> toJson() => {
        'question_id': questionId,
        'exam_id': examId,
        'number': number,
        'text': text,
        'max_marks': maxMarks,
        'rubric_sum': rubricSum,
        'rubric_exceeds_max': rubricExceedsMax,
        'rubric_count': rubricCount,
        'distractor_count': distractorCount,
      };
}

class Student {
  const Student({
    required this.studentId,
    required this.examId,
    required this.rollNo,
    required this.name,
  });

  final int studentId;
  final int examId;
  final String rollNo;
  final String name;

  String get displayLabel => '$rollNo · $name';

  factory Student.fromJson(Map<String, dynamic> json) {
    return Student(
      studentId: _asInt(json['student_id'] ?? json['id']),
      examId: _asInt(json['exam_id']),
      rollNo: (json['roll_no'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'student_id': studentId,
        'exam_id': examId,
        'roll_no': rollNo,
        'name': name,
      };
}

class RubricPoint {
  const RubricPoint({
    required this.pointId,
    required this.questionId,
    required this.text,
    required this.marks,
    this.keywords = const [],
    this.isDistractor = false,
    this.parentPointId,
  });

  final int pointId;
  final int questionId;
  final String text;
  final double marks;
  final List<String> keywords;
  final bool isDistractor;
  final int? parentPointId;

  factory RubricPoint.fromJson(Map<String, dynamic> json) {
    return RubricPoint(
      pointId: _asInt(json['point_id'] ?? json['id']),
      questionId: _asInt(json['question_id']),
      text: (json['text'] ?? '').toString(),
      marks: _asDouble(json['marks']),
      keywords: _asStringList(json['keywords']),
      isDistractor: _asBool(json['is_distractor']),
      parentPointId: _asNullableInt(json['parent_point_id']),
    );
  }

  Map<String, dynamic> toJson() => {
        'point_id': pointId,
        'question_id': questionId,
        'text': text,
        'marks': marks,
        'keywords': keywords,
        'is_distractor': isDistractor,
        'parent_point_id': parentPointId,
      };
}

class RubricBundle {
  const RubricBundle({
    required this.question,
    required this.rubricPoints,
    required this.nonDistractorSum,
    required this.exceedsMax,
    this.warning,
  });

  final Question question;
  final List<RubricPoint> rubricPoints;
  final double nonDistractorSum;
  final bool exceedsMax;
  final String? warning;

  factory RubricBundle.fromJson(Map<String, dynamic> json) {
    final questionMap = json['question'] is Map<String, dynamic>
        ? json['question'] as Map<String, dynamic>
        : <String, dynamic>{};
    final pointsRaw = json['rubric_points'];
    final points = pointsRaw is List
        ? pointsRaw
            .whereType<Map<String, dynamic>>()
            .map(RubricPoint.fromJson)
            .toList()
        : <RubricPoint>[];
    return RubricBundle(
      question: Question.fromJson(questionMap),
      rubricPoints: points,
      nonDistractorSum: _asDouble(json['non_distractor_sum']),
      exceedsMax: _asBool(json['exceeds_max']),
      warning: json['warning']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'question': question.toJson(),
        'rubric_points': rubricPoints.map((p) => p.toJson()).toList(),
        'non_distractor_sum': nonDistractorSum,
        'exceeds_max': exceedsMax,
        'warning': warning,
      };
}

class PointMatch {
  const PointMatch({
    required this.matchId,
    required this.pointId,
    required this.pointText,
    required this.pointMaxMarks,
    required this.matchedSpan,
    required this.similarity,
    required this.awarded,
    this.matchedDistractorId,
    this.matchedDistractorText,
    this.isFlagged = false,
    this.flagReason,
  });

  final int matchId;
  final int pointId;
  final String pointText;
  final double pointMaxMarks;
  final String matchedSpan;
  final double similarity;
  final double awarded;
  final int? matchedDistractorId;
  final String? matchedDistractorText;
  final bool isFlagged;
  final String? flagReason;

  bool get isDistractorTriggered =>
      matchedDistractorId != null ||
      (flagReason ?? '').contains('distractor');

  bool get isNegationTriggered =>
      (flagReason ?? '').contains('negation');

  bool get isNearThreshold => (flagReason ?? '').contains('near_threshold');

  factory PointMatch.fromJson(Map<String, dynamic> json) {
    return PointMatch(
      matchId: _asInt(json['match_id'] ?? json['id']),
      pointId: _asInt(json['point_id']),
      pointText: (json['point_text'] ?? '').toString(),
      pointMaxMarks: _asDouble(json['point_max_marks']),
      matchedSpan: (json['matched_span'] ?? '').toString(),
      similarity: _asDouble(json['similarity']).clamp(0.0, 1.0),
      awarded: _asDouble(json['awarded']),
      matchedDistractorId: _asNullableInt(json['matched_distractor_id']),
      matchedDistractorText: json['matched_distractor_text']?.toString(),
      isFlagged: _asBool(json['is_flagged']),
      flagReason: json['flag_reason']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'match_id': matchId,
        'point_id': pointId,
        'point_text': pointText,
        'point_max_marks': pointMaxMarks,
        'matched_span': matchedSpan,
        'similarity': similarity,
        'awarded': awarded,
        'matched_distractor_id': matchedDistractorId,
        'matched_distractor_text': matchedDistractorText,
        'is_flagged': isFlagged,
        'flag_reason': flagReason,
      };
}

class AnswerSummary {
  const AnswerSummary({
    required this.answerId,
    this.examId = 0,
    required this.questionId,
    this.questionNumber = 0,
    required this.questionText,
    required this.maxMarks,
    required this.studentId,
    required this.studentRollNo,
    required this.studentName,
    this.ocrConfidence = 0.0,
    required this.proposedMark,
    this.finalMark,
    required this.status,
    this.flags = const [],
    this.createdAt,
    this.confirmedAt,
  });

  final int answerId;
  final int examId;
  final int questionId;
  final int questionNumber;
  final String questionText;
  final double maxMarks;
  final int studentId;
  final String studentRollNo;
  final String studentName;
  final double ocrConfidence;
  final double proposedMark;
  final double? finalMark;
  final String status;
  final List<String> flags;
  final String? createdAt;
  final String? confirmedAt;

  double get effectiveMark => finalMark ?? proposedMark;
  bool get isConfirmed => status == 'confirmed' || status == 'overridden';
  bool get isOverridden => status == 'overridden';

  factory AnswerSummary.fromJson(Map<String, dynamic> json) {
    return AnswerSummary(
      answerId: _asInt(json['answer_id'] ?? json['id']),
      examId: _asInt(json['exam_id']),
      questionId: _asInt(json['question_id']),
      questionNumber: _asInt(json['question_number']),
      questionText: (json['question_text'] ?? '').toString(),
      maxMarks: _asDouble(json['max_marks']),
      studentId: _asInt(json['student_id']),
      studentRollNo: (json['student_roll_no'] ?? '').toString(),
      studentName: (json['student_name'] ?? '').toString(),
      ocrConfidence: _asDouble(json['ocr_confidence']).clamp(0.0, 1.0),
      proposedMark: _asDouble(json['proposed_mark']),
      finalMark: _asNullableDouble(json['final_mark']),
      status: (json['status'] ?? 'pending_review').toString(),
      flags: _asStringList(json['flags']),
      createdAt: json['created_at']?.toString(),
      confirmedAt: json['confirmed_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'answer_id': answerId,
        'exam_id': examId,
        'question_id': questionId,
        'question_number': questionNumber,
        'question_text': questionText,
        'max_marks': maxMarks,
        'student_id': studentId,
        'student_roll_no': studentRollNo,
        'student_name': studentName,
        'ocr_confidence': ocrConfidence,
        'proposed_mark': proposedMark,
        'final_mark': finalMark,
        'status': status,
        'flags': flags,
        'created_at': createdAt,
        'confirmed_at': confirmedAt,
      };
}

class AnswerDetail {
  const AnswerDetail({
    required this.answerId,
    required this.questionId,
    required this.questionText,
    required this.maxMarks,
    required this.studentId,
    required this.studentRollNo,
    required this.studentName,
    required this.imageUrl,
    required this.rawTranscript,
    this.correctedTranscript,
    required this.ocrConfidence,
    required this.lineCount,
    this.flags = const [],
    required this.proposedMark,
    this.finalMark,
    required this.status,
    this.pointMatches = const [],
    this.createdAt,
    this.confirmedAt,
  });

  final int answerId;
  final int questionId;
  final String questionText;
  final double maxMarks;
  final int studentId;
  final String studentRollNo;
  final String studentName;
  final String imageUrl;
  final String rawTranscript;
  final String? correctedTranscript;
  final double ocrConfidence;
  final int lineCount;
  final List<String> flags;
  final double proposedMark;
  final double? finalMark;
  final String status;
  final List<PointMatch> pointMatches;
  final String? createdAt;
  final String? confirmedAt;

  String get activeTranscript =>
      (correctedTranscript != null && correctedTranscript!.trim().isNotEmpty)
          ? correctedTranscript!
          : rawTranscript;

  double get effectiveMark => finalMark ?? proposedMark;
  bool get hasFlags =>
      flags.isNotEmpty || pointMatches.any((m) => m.isFlagged);
  bool get isOverridden => status == 'overridden';
  bool get isConfirmed => status == 'confirmed';

  factory AnswerDetail.fromJson(Map<String, dynamic> json) {
    final matchesRaw = json['point_matches'];
    final matches = matchesRaw is List
        ? matchesRaw
            .whereType<Map<String, dynamic>>()
            .map(PointMatch.fromJson)
            .toList()
        : <PointMatch>[];
    return AnswerDetail(
      answerId: _asInt(json['answer_id'] ?? json['id']),
      questionId: _asInt(json['question_id']),
      questionText: (json['question_text'] ?? '').toString(),
      maxMarks: _asDouble(json['max_marks']),
      studentId: _asInt(json['student_id']),
      studentRollNo: (json['student_roll_no'] ?? '').toString(),
      studentName: (json['student_name'] ?? '').toString(),
      imageUrl: (json['image_url'] ?? '').toString(),
      rawTranscript: (json['raw_transcript'] ?? '').toString(),
      correctedTranscript: json['corrected_transcript']?.toString(),
      ocrConfidence: _asDouble(json['ocr_confidence']).clamp(0.0, 1.0),
      lineCount: _asInt(json['line_count']),
      flags: _asStringList(json['flags']),
      proposedMark: _asDouble(json['proposed_mark']),
      finalMark: _asNullableDouble(json['final_mark']),
      status: (json['status'] ?? 'pending_review').toString(),
      pointMatches: matches,
      createdAt: json['created_at']?.toString(),
      confirmedAt: json['confirmed_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'answer_id': answerId,
        'question_id': questionId,
        'question_text': questionText,
        'max_marks': maxMarks,
        'student_id': studentId,
        'student_roll_no': studentRollNo,
        'student_name': studentName,
        'image_url': imageUrl,
        'raw_transcript': rawTranscript,
        'corrected_transcript': correctedTranscript,
        'ocr_confidence': ocrConfidence,
        'line_count': lineCount,
        'flags': flags,
        'proposed_mark': proposedMark,
        'final_mark': finalMark,
        'status': status,
        'point_matches': pointMatches.map((m) => m.toJson()).toList(),
        'created_at': createdAt,
        'confirmed_at': confirmedAt,
      };
}

class StudentResult {
  const StudentResult({
    required this.studentId,
    required this.rollNo,
    required this.name,
    required this.totalConfirmedMarks,
    required this.maxPossible,
    required this.confirmedCount,
    required this.pendingCount,
    required this.overrideCount,
  });

  final int studentId;
  final String rollNo;
  final String name;
  final double totalConfirmedMarks;
  final double maxPossible;
  final int confirmedCount;
  final int pendingCount;
  final int overrideCount;

  factory StudentResult.fromJson(Map<String, dynamic> json) {
    return StudentResult(
      studentId: _asInt(json['student_id'] ?? json['id']),
      rollNo: (json['roll_no'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      totalConfirmedMarks: _asDouble(
        json['total_confirmed_marks'] ?? json['confirmed_marks'] ?? json['total_marks'],
      ),
      maxPossible: _asDouble(json['max_possible'] ?? json['max_marks']),
      confirmedCount: _asInt(json['confirmed_count'] ?? json['answers_confirmed']),
      pendingCount: _asInt(json['pending_count'] ?? json['answers_pending']),
      overrideCount: _asInt(json['override_count'] ?? json['overridden_count']),
    );
  }

  Map<String, dynamic> toJson() => {
        'student_id': studentId,
        'roll_no': rollNo,
        'name': name,
        'total_confirmed_marks': totalConfirmedMarks,
        'max_possible': maxPossible,
        'confirmed_count': confirmedCount,
        'pending_count': pendingCount,
        'override_count': overrideCount,
      };
}

class ExamResults {
  const ExamResults({
    required this.examId,
    required this.results,
    this.maxPossible = 0.0,
  });

  final int examId;
  final List<StudentResult> results;
  final double maxPossible;

  factory ExamResults.fromDynamic(dynamic data, {int fallbackExamId = 0}) {
    if (data is List) {
      final list = data
          .whereType<Map<String, dynamic>>()
          .map(StudentResult.fromJson)
          .toList();
      final maxP = list.isNotEmpty ? list.first.maxPossible : 0.0;
      return ExamResults(
        examId: fallbackExamId,
        results: list,
        maxPossible: maxP,
      );
    }
    if (data is Map<String, dynamic>) {
      return ExamResults.fromJson(data);
    }
    return ExamResults(examId: fallbackExamId, results: const []);
  }

  factory ExamResults.fromJson(Map<String, dynamic> json) {
    final raw = json['results'] ?? json['students'] ?? const [];
    final list = raw is List
        ? raw
            .whereType<Map<String, dynamic>>()
            .map(StudentResult.fromJson)
            .toList()
        : <StudentResult>[];
    final maxP = _asDouble(
      json['max_possible'] ?? json['max_marks'],
      list.isNotEmpty ? list.first.maxPossible : 0.0,
    );
    return ExamResults(
      examId: _asInt(json['exam_id']),
      results: list,
      maxPossible: maxP,
    );
  }

  Map<String, dynamic> toJson() => {
        'exam_id': examId,
        'results': results.map((r) => r.toJson()).toList(),
        'max_possible': maxPossible,
      };
}

class QueuedSubmission {
  const QueuedSubmission({
    required this.id,
    this.examId,
    required this.questionId,
    required this.questionText,
    required this.studentId,
    required this.studentLabel,
    required this.localImagePath,
    required this.createdAt,
    this.attempts = 0,
    this.lastError,
    this.isRejected = false,
  });

  final String id;
  final int? examId;
  final int questionId;
  final String questionText;
  final int studentId;
  final String studentLabel;
  final String localImagePath;
  final String createdAt;
  final int attempts;
  final String? lastError;
  final bool isRejected;

  QueuedSubmission copyWith({
    int? attempts,
    String? lastError,
    bool clearLastError = false,
    bool? isRejected,
  }) {
    return QueuedSubmission(
      id: id,
      examId: examId,
      questionId: questionId,
      questionText: questionText,
      studentId: studentId,
      studentLabel: studentLabel,
      localImagePath: localImagePath,
      createdAt: createdAt,
      attempts: attempts ?? this.attempts,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      isRejected: isRejected ?? this.isRejected,
    );
  }

  factory QueuedSubmission.fromJson(Map<String, dynamic> json) {
    return QueuedSubmission(
      id: (json['id'] ?? '').toString(),
      examId: _asNullableInt(json['exam_id']),
      questionId: _asInt(json['question_id']),
      questionText: (json['question_text'] ?? '').toString(),
      studentId: _asInt(json['student_id']),
      studentLabel: (json['student_label'] ?? '').toString(),
      localImagePath: (json['local_image_path'] ?? '').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      attempts: _asInt(json['attempts']),
      lastError: json['last_error']?.toString(),
      isRejected: _asBool(json['is_rejected']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'exam_id': examId,
        'question_id': questionId,
        'question_text': questionText,
        'student_id': studentId,
        'student_label': studentLabel,
        'local_image_path': localImagePath,
        'created_at': createdAt,
        'attempts': attempts,
        'last_error': lastError,
        'is_rejected': isRejected,
      };
}

class BulkStudentImportResult {
  const BulkStudentImportResult({
    required this.createdCount,
    required this.skippedCount,
    required this.students,
  });

  final int createdCount;
  final int skippedCount;
  final List<Student> students;

  factory BulkStudentImportResult.fromJson(Map<String, dynamic> json) {
    final raw = json['students'];
    final list = raw is List
        ? raw.whereType<Map<String, dynamic>>().map(Student.fromJson).toList()
        : <Student>[];
    return BulkStudentImportResult(
      createdCount: _asInt(json['created_count']),
      skippedCount: _asInt(json['skipped_count']),
      students: list,
    );
  }
}

class RubricDryRunResult {
  const RubricDryRunResult({
    required this.questionId,
    required this.maxMarks,
    required this.proposedMark,
    required this.rawTotal,
    required this.flags,
    required this.pointMatches,
  });

  final int questionId;
  final double maxMarks;
  final double proposedMark;
  final double rawTotal;
  final List<String> flags;
  final List<PointMatch> pointMatches;

  factory RubricDryRunResult.fromJson(Map<String, dynamic> json) {
    final raw = json['point_matches'];
    final matches = raw is List
        ? raw.whereType<Map<String, dynamic>>().map(PointMatch.fromJson).toList()
        : <PointMatch>[];
    return RubricDryRunResult(
      questionId: _asInt(json['question_id']),
      maxMarks: _asDouble(json['max_marks']),
      proposedMark: _asDouble(json['proposed_mark']),
      rawTotal: _asDouble(json['raw_total']),
      flags: _asStringList(json['flags']),
      pointMatches: matches,
    );
  }
}

class BatchConfirmResult {
  const BatchConfirmResult({
    required this.confirmedCount,
    required this.skippedCount,
  });

  final int confirmedCount;
  final int skippedCount;

  factory BatchConfirmResult.fromJson(Map<String, dynamic> json) {
    return BatchConfirmResult(
      confirmedCount: _asInt(json['confirmed_count']),
      skippedCount: _asInt(json['skipped_count']),
    );
  }
}

class ScoreBucket {
  const ScoreBucket({
    required this.label,
    required this.count,
  });

  final String label;
  final int count;

  factory ScoreBucket.fromJson(Map<String, dynamic> json) {
    return ScoreBucket(
      label: (json['label'] ?? '').toString(),
      count: _asInt(json['count']),
    );
  }
}

class QuestionAnalytics {
  const QuestionAnalytics({
    required this.questionId,
    required this.number,
    required this.text,
    required this.maxMarks,
    required this.gradedCount,
    required this.pendingCount,
    required this.averageMark,
    required this.accuracyRatio,
  });

  final int questionId;
  final int number;
  final String text;
  final double maxMarks;
  final int gradedCount;
  final int pendingCount;
  final double averageMark;
  final double accuracyRatio;

  factory QuestionAnalytics.fromJson(Map<String, dynamic> json) {
    return QuestionAnalytics(
      questionId: _asInt(json['question_id']),
      number: _asInt(json['number'], 1),
      text: (json['text'] ?? '').toString(),
      maxMarks: _asDouble(json['max_marks']),
      gradedCount: _asInt(json['graded_count']),
      pendingCount: _asInt(json['pending_count']),
      averageMark: _asDouble(json['average_mark']),
      accuracyRatio: _asDouble(json['accuracy_ratio']).clamp(0.0, 1.0),
    );
  }
}

class MisconceptionAnalytics {
  const MisconceptionAnalytics({
    required this.questionNumber,
    required this.label,
    required this.kind,
    required this.triggerCount,
  });

  final int questionNumber;
  final String label;
  final String kind;
  final int triggerCount;

  factory MisconceptionAnalytics.fromJson(Map<String, dynamic> json) {
    return MisconceptionAnalytics(
      questionNumber: _asInt(json['question_number'], 1),
      label: (json['label'] ?? '').toString(),
      kind: (json['kind'] ?? 'distractor').toString(),
      triggerCount: _asInt(json['trigger_count']),
    );
  }
}

class ExamAnalytics {
  const ExamAnalytics({
    required this.examId,
    required this.examTitle,
    required this.subject,
    required this.maxMarks,
    required this.studentCount,
    required this.gradedStudentCount,
    required this.meanScore,
    required this.medianScore,
    required this.highestScore,
    required this.lowestScore,
    required this.totalAnswers,
    required this.confirmedCount,
    required this.pendingCount,
    required this.overriddenCount,
    required this.meanOverrideDelta,
    required this.scoreBuckets,
    required this.questionStats,
    required this.topMisconceptions,
  });

  final int examId;
  final String examTitle;
  final String subject;
  final double maxMarks;
  final int studentCount;
  final int gradedStudentCount;
  final double meanScore;
  final double medianScore;
  final double highestScore;
  final double lowestScore;
  final int totalAnswers;
  final int confirmedCount;
  final int pendingCount;
  final int overriddenCount;
  final double meanOverrideDelta;
  final List<ScoreBucket> scoreBuckets;
  final List<QuestionAnalytics> questionStats;
  final List<MisconceptionAnalytics> topMisconceptions;

  factory ExamAnalytics.fromJson(Map<String, dynamic> json) {
    final bucketsRaw = json['score_buckets'];
    final qRaw = json['question_stats'];
    final mRaw = json['top_misconceptions'];
    return ExamAnalytics(
      examId: _asInt(json['exam_id']),
      examTitle: (json['exam_title'] ?? '').toString(),
      subject: (json['subject'] ?? '').toString(),
      maxMarks: _asDouble(json['max_marks']),
      studentCount: _asInt(json['student_count']),
      gradedStudentCount: _asInt(json['graded_student_count']),
      meanScore: _asDouble(json['mean_score']),
      medianScore: _asDouble(json['median_score']),
      highestScore: _asDouble(json['highest_score']),
      lowestScore: _asDouble(json['lowest_score']),
      totalAnswers: _asInt(json['total_answers']),
      confirmedCount: _asInt(json['confirmed_count']),
      pendingCount: _asInt(json['pending_count']),
      overriddenCount: _asInt(json['overridden_count']),
      meanOverrideDelta: _asDouble(json['mean_override_delta']),
      scoreBuckets: bucketsRaw is List
          ? bucketsRaw.whereType<Map<String, dynamic>>().map(ScoreBucket.fromJson).toList()
          : const [],
      questionStats: qRaw is List
          ? qRaw.whereType<Map<String, dynamic>>().map(QuestionAnalytics.fromJson).toList()
          : const [],
      topMisconceptions: mRaw is List
          ? mRaw
              .whereType<Map<String, dynamic>>()
              .map(MisconceptionAnalytics.fromJson)
              .toList()
          : const [],
    );
  }
}
