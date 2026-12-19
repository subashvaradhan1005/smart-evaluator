import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class StorageService {
  StorageService({
    FlutterSecureStorage? secureStorage,
  }) : _secure = secureStorage ?? const FlutterSecureStorage();

  static const String defaultServerUrl = 'http://127.0.0.1:8000';

  static const String _keyServerUrl = 'server_base_url';
  static const String _keySession = 'auth_session_json';
  static const String _keyExamsCache = 'cache_exams';
  static String _keyQuestionsCache(int examId) => 'cache_questions_$examId';
  static String _keyStudentsCache(int examId) => 'cache_students_$examId';

  final FlutterSecureStorage _secure;
  SharedPreferences? _prefs;

  Future<SharedPreferences> _getPrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  // ---- Server Base URL ----

  Future<String> loadServerUrl() async {
    final prefs = await _getPrefs();
    final saved = prefs.getString(_keyServerUrl);
    if (saved == null || saved.trim().isEmpty) return defaultServerUrl;
    return saved.trim();
  }

  Future<void> saveServerUrl(String url) async {
    final prefs = await _getPrefs();
    await prefs.setString(_keyServerUrl, url.trim());
  }

  // ---- Persistent Auth Session ----

  Future<AuthSession?> loadSession() async {
    final raw = await _secure.read(key: _keySession);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final session = AuthSession.fromJson(map);
      if (session.token.isEmpty) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(AuthSession session) async {
    await _secure.write(
      key: _keySession,
      value: jsonEncode(session.toJson()),
    );
  }

  Future<void> clearSession() async {
    await _secure.delete(key: _keySession);
  }

  // ---- Offline Metadata Cache (exams / questions / students) ----

  Future<void> cacheExams(List<Exam> exams) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyExamsCache,
      jsonEncode(exams.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<Exam>> loadCachedExams() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyExamsCache);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(Exam.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> cacheQuestions(int examId, List<Question> questions) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyQuestionsCache(examId),
      jsonEncode(questions.map((q) => q.toJson()).toList()),
    );
  }

  Future<List<Question>> loadCachedQuestions(int examId) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyQuestionsCache(examId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(Question.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> cacheStudents(int examId, List<Student> students) async {
    final prefs = await _getPrefs();
    await prefs.setString(
      _keyStudentsCache(examId),
      jsonEncode(students.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<Student>> loadCachedStudents(int examId) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_keyStudentsCache(examId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(Student.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
