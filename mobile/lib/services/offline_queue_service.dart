import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'api_client.dart';

class QueueRetryOutcome {
  const QueueRetryOutcome({
    required this.uploaded,
    required this.stillQueued,
    required this.rejected,
    this.lastUploadedAnswer,
    this.lastError,
  });

  final int uploaded;
  final int stillQueued;
  final int rejected;
  final AnswerDetail? lastUploadedAnswer;
  final String? lastError;
}

class OfflineQueueService {
  OfflineQueueService({Directory? baseDirectory})
      : _baseDirectoryOverride = baseDirectory;

  final Directory? _baseDirectoryOverride;
  final List<QueuedSubmission> _items = [];
  bool _loaded = false;

  List<QueuedSubmission> get items => List.unmodifiable(_items);
  int get length => _items.length;
  int get retryableCount => _items.where((i) => !i.isRejected).length;

  static String encodeQueue(List<QueuedSubmission> queue) {
    return jsonEncode(queue.map((item) => item.toJson()).toList());
  }

  static List<QueuedSubmission> decodeQueue(String raw) {
    if (raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(QueuedSubmission.fromJson)
        .toList();
  }

  Future<Directory> _queueDir() async {
    final root = _baseDirectoryOverride ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(root.path, 'offline_queue'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _imagesDir() async {
    final qDir = await _queueDir();
    final dir = Directory(p.join(qDir.path, 'images'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _manifestFile() async {
    final qDir = await _queueDir();
    return File(p.join(qDir.path, 'queue.json'));
  }

  Future<List<QueuedSubmission>> load() async {
    final file = await _manifestFile();
    _items.clear();
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        _items.addAll(decodeQueue(raw));
      } catch (_) {
        // Leave queue empty if corrupted; avoid crashing startup.
      }
    }
    _loaded = true;
    return items;
  }

  Future<void> _persist() async {
    final file = await _manifestFile();
    await file.writeAsString(encodeQueue(_items), flush: true);
  }

  Future<QueuedSubmission> enqueue({
    int? examId,
    required int questionId,
    required String questionText,
    required int studentId,
    required String studentLabel,
    required String sourceImagePath,
    String? initialError,
  }) async {
    if (!_loaded) await load();

    final imagesDir = await _imagesDir();
    final id = 'q_${DateTime.now().microsecondsSinceEpoch}';
    final ext = p.extension(sourceImagePath).isNotEmpty
        ? p.extension(sourceImagePath)
        : '.jpg';
    final destPath = p.join(imagesDir.path, '$id$ext');
    final sourceFile = File(sourceImagePath);
    if (await sourceFile.exists()) {
      await sourceFile.copy(destPath);
    } else {
      throw const ApiException(message: 'Captured photo file could not be read.');
    }

    final item = QueuedSubmission(
      id: id,
      examId: examId,
      questionId: questionId,
      questionText: questionText,
      studentId: studentId,
      studentLabel: studentLabel,
      localImagePath: destPath,
      createdAt: DateTime.now().toIso8601String(),
      attempts: 0,
      lastError: initialError,
      isRejected: false,
    );

    _items.add(item);
    await _persist();
    return item;
  }

  Future<void> remove(String id, {bool deleteImage = true}) async {
    if (!_loaded) await load();
    final index = _items.indexWhere((e) => e.id == id);
    if (index == -1) return;
    final removed = _items.removeAt(index);
    if (deleteImage) {
      final file = File(removed.localImagePath);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
    await _persist();
  }

  Future<QueueRetryOutcome> retryOne(String id, ApiClient apiClient) async {
    if (!_loaded) await load();
    final index = _items.indexWhere((e) => e.id == id);
    if (index == -1) {
      return const QueueRetryOutcome(
        uploaded: 0,
        stillQueued: 0,
        rejected: 0,
        lastError: 'Queued item not found.',
      );
    }

    final item = _items[index];
    final imageFile = File(item.localImagePath);
    if (!await imageFile.exists()) {
      _items[index] = item.copyWith(
        attempts: item.attempts + 1,
        lastError: 'Local image file missing. Please remove and retake.',
        isRejected: true,
      );
      await _persist();
      return const QueueRetryOutcome(
        uploaded: 0,
        stillQueued: 0,
        rejected: 1,
        lastError: 'Local image file missing.',
      );
    }

    try {
      final detail = await apiClient.uploadAnswer(
        questionId: item.questionId,
        studentId: item.studentId,
        imagePath: item.localImagePath,
      );
      await remove(id, deleteImage: true);
      return QueueRetryOutcome(
        uploaded: 1,
        stillQueued: _items.length,
        rejected: 0,
        lastUploadedAnswer: detail,
      );
    } on ApiException catch (e) {
      if (e.isNetworkError) {
        _items[index] = item.copyWith(
          attempts: item.attempts + 1,
          lastError: e.message,
          isRejected: false,
        );
        await _persist();
        return QueueRetryOutcome(
          uploaded: 0,
          stillQueued: 1,
          rejected: 0,
          lastError: e.message,
        );
      }

      // 422 blur_rejected or other server validation error: mark rejected so
      // auto-retry does not loop forever on a bad photo.
      final reason = e.isBlurRejected
          ? 'Photo rejected as too blurry${e.laplacianVariance != null ? ' (score ${e.laplacianVariance!.toStringAsFixed(1)})' : ''}. Retake photo.'
          : e.message;
      _items[index] = item.copyWith(
        attempts: item.attempts + 1,
        lastError: reason,
        isRejected: true,
      );
      await _persist();
      return QueueRetryOutcome(
        uploaded: 0,
        stillQueued: 0,
        rejected: 1,
        lastError: reason,
      );
    }
  }

  Future<QueueRetryOutcome> retryAll(ApiClient apiClient) async {
    if (!_loaded) await load();
    final ids = _items.where((i) => !i.isRejected).map((i) => i.id).toList();
    int uploaded = 0;
    int rejected = 0;
    int stillQueued = 0;
    AnswerDetail? lastAnswer;
    String? lastError;

    for (final id in ids) {
      final result = await retryOne(id, apiClient);
      uploaded += result.uploaded;
      rejected += result.rejected;
      if (result.lastUploadedAnswer != null) {
        lastAnswer = result.lastUploadedAnswer;
      }
      if (result.lastError != null) {
        lastError = result.lastError;
      }
      // Stop early if server is still unreachable.
      if (result.uploaded == 0 && result.rejected == 0) {
        stillQueued = _items.where((i) => !i.isRejected).length;
        break;
      }
    }

    stillQueued = _items.where((i) => !i.isRejected).length;
    return QueueRetryOutcome(
      uploaded: uploaded,
      stillQueued: stillQueued,
      rejected: rejected,
      lastUploadedAnswer: lastAnswer,
      lastError: lastError,
    );
  }
}
