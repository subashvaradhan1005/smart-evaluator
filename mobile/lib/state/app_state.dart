import 'package:flutter/foundation.dart';

import '../models/models.dart';
import '../services/api_client.dart';
import '../services/offline_queue_service.dart';
import '../services/storage_service.dart';

class AppState extends ChangeNotifier {
  AppState({
    StorageService? storage,
    OfflineQueueService? queueService,
    ApiClient? apiClient,
  })  : _storage = storage ?? StorageService(),
        _queue = queueService ?? OfflineQueueService(),
        _api = apiClient ??
            ApiClient(baseUrl: StorageService.defaultServerUrl);

  final StorageService _storage;
  final OfflineQueueService _queue;
  final ApiClient _api;

  bool _initializing = true;
  bool _checkingHealth = false;
  bool _isServerReachable = false;
  bool _retryingQueue = false;
  bool _loadingExams = false;

  String _serverUrl = StorageService.defaultServerUrl;
  HealthStatus? _serverHealth;
  AuthSession? _session;
  List<Exam> _exams = const [];
  String? _lastError;
  int _workspaceVersion = 0;

  bool get initializing => _initializing;
  bool get checkingHealth => _checkingHealth;
  bool get isServerReachable => _isServerReachable;
  bool get retryingQueue => _retryingQueue;
  bool get loadingExams => _loadingExams;

  String get serverUrl => _serverUrl;
  HealthStatus? get serverHealth => _serverHealth;
  AuthSession? get session => _session;
  bool get isAuthenticated => _session != null && _session!.token.isNotEmpty;
  List<Exam> get exams => _exams;
  List<QueuedSubmission> get queue => _queue.items;
  int get queueCount => _queue.length;
  String? get lastError => _lastError;
  int get workspaceVersion => _workspaceVersion;

  void notifyWorkspaceChanged() {
    if (_api.baseUrl != _serverUrl) {
      _serverUrl = _api.baseUrl;
      _storage.saveServerUrl(_serverUrl);
    }
    _isServerReachable = true;
    _workspaceVersion++;
    notifyListeners();
  }

  ApiClient get api => _api;
  StorageService get storage => _storage;
  OfflineQueueService get queueService => _queue;

  Future<void> initialize() async {
    _initializing = true;
    notifyListeners();

    _serverUrl = await _storage.loadServerUrl();
    _api.baseUrl = _serverUrl;

    _session = await _storage.loadSession();
    _api.token = _session?.token;

    await _queue.load();
    _exams = await _storage.loadCachedExams();

    _initializing = false;
    notifyListeners();

    // Non-blocking health check + background queue retry on startup.
    final ok = await checkHealth();
    if (ok && isAuthenticated) {
      await loadExams(silent: true);
      if (_queue.retryableCount > 0) {
        await retryQueue();
      }
    }
  }

  Future<bool> updateServerUrl(String url) async {
    final normalized = ApiClient.normalizeBaseUrl(url);
    if (normalized.isEmpty) return false;
    _serverUrl = normalized;
    _api.baseUrl = normalized;
    await _storage.saveServerUrl(normalized);
    notifyListeners();
    final ok = await checkHealth();
    if (ok && isAuthenticated && _queue.retryableCount > 0) {
      await retryQueue();
    }
    return ok;
  }

  Future<bool> checkHealth() async {
    if (_checkingHealth) return _isServerReachable;
    _checkingHealth = true;
    notifyListeners();
    try {
      final health = await _api.checkHealth();
      if (_api.baseUrl != _serverUrl) {
        _serverUrl = _api.baseUrl;
        await _storage.saveServerUrl(_serverUrl);
      }
      _serverHealth = health;
      _isServerReachable = health.isOk;
      _lastError = null;
    } catch (_) {
      _serverHealth = null;
      _isServerReachable = false;
    } finally {
      _checkingHealth = false;
      notifyListeners();
    }
    return _isServerReachable;
  }

  Future<void> login({
    required String teacherCode,
    required String passcode,
  }) async {
    _lastError = null;
    final session = await _api.login(
      teacherCode: teacherCode,
      passcode: passcode,
    );
    _session = session;
    _api.token = session.token;
    await _storage.saveSession(session);
    _isServerReachable = true;
    notifyListeners();
    await loadExams(silent: true);
  }

  Future<void> logout() async {
    try {
      if (_isServerReachable) {
        await _api.logout();
      }
    } catch (_) {
      // Clear local session even if server is offline.
    }
    _session = null;
    _api.token = null;
    await _storage.clearSession();
    _exams = const [];
    notifyListeners();
  }

  Future<void> loadExams({bool silent = false}) async {
    if (!silent) {
      _loadingExams = true;
      _lastError = null;
      notifyListeners();
    }
    try {
      final list = await _api.getExams();
      if (_api.baseUrl != _serverUrl) {
        _serverUrl = _api.baseUrl;
        await _storage.saveServerUrl(_serverUrl);
      }
      _exams = list;
      _isServerReachable = true;
      _lastError = null;
      await _storage.cacheExams(list);
    } on ApiException catch (e) {
      if (e.isNetworkError) {
        _isServerReachable = false;
        _exams = await _storage.loadCachedExams();
      }
      _lastError = e.message;
      if (e.isUnauthorized) {
        await logout();
      }
    } finally {
      _loadingExams = false;
      notifyListeners();
    }
  }

  Future<Exam> createExam({
    required String subject,
    required String title,
    required String examDate,
  }) async {
    final created = await _api.createExam(
      subject: subject,
      title: title,
      examDate: examDate,
    );
    await loadExams(silent: true);
    return created;
  }

  Future<Exam> updateExam({
    required int examId,
    String? subject,
    String? title,
    String? examDate,
  }) async {
    final updated = await _api.updateExam(
      examId: examId,
      subject: subject,
      title: title,
      examDate: examDate,
    );
    await loadExams(silent: true);
    return updated;
  }

  Future<void> deleteExam(int examId) async {
    await _api.deleteExam(examId);
    await loadExams(silent: true);
  }

  Future<QueuedSubmission> enqueueOfflineSubmission({
    int? examId,
    required int questionId,
    required String questionText,
    required int studentId,
    required String studentLabel,
    required String sourceImagePath,
    String? initialError,
  }) async {
    final item = await _queue.enqueue(
      examId: examId,
      questionId: questionId,
      questionText: questionText,
      studentId: studentId,
      studentLabel: studentLabel,
      sourceImagePath: sourceImagePath,
      initialError: initialError,
    );
    _isServerReachable = false;
    notifyListeners();
    return item;
  }

  Future<void> removeQueuedItem(String id) async {
    await _queue.remove(id);
    notifyListeners();
  }

  Future<QueueRetryOutcome> retryQueueItem(String id) async {
    _retryingQueue = true;
    notifyListeners();
    try {
      final outcome = await _queue.retryOne(id, _api);
      if (outcome.uploaded > 0) {
        _isServerReachable = true;
        _workspaceVersion++;
        await loadExams(silent: true);
      }
      return outcome;
    } finally {
      _retryingQueue = false;
      notifyListeners();
    }
  }

  Future<QueueRetryOutcome> retryQueue() async {
    if (_retryingQueue || _queue.retryableCount == 0) {
      return QueueRetryOutcome(
        uploaded: 0,
        stillQueued: _queue.retryableCount,
        rejected: _queue.items.where((i) => i.isRejected).length,
      );
    }
    _retryingQueue = true;
    notifyListeners();
    try {
      final outcome = await _queue.retryAll(_api);
      if (outcome.uploaded > 0) {
        _isServerReachable = true;
        _workspaceVersion++;
        await loadExams(silent: true);
      }
      return outcome;
    } finally {
      _retryingQueue = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }
}
