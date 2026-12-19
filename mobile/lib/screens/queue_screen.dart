import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'review_screen.dart';

class QueueScreen extends StatefulWidget {
  const QueueScreen({super.key});

  @override
  State<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends State<QueueScreen> {
  Future<void> _retryAll() async {
    final app = context.read<AppState>();
    final outcome = await app.retryQueue();
    if (!mounted) return;
    final parts = <String>[];
    if (outcome.uploaded > 0) parts.add('${outcome.uploaded} uploaded');
    if (outcome.rejected > 0) parts.add('${outcome.rejected} rejected (retake)');
    if (outcome.stillQueued > 0) parts.add('${outcome.stillQueued} still queued');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          parts.isEmpty ? 'No retryable items.' : parts.join(' · '),
        ),
      ),
    );
  }

  Future<void> _retryOne(QueuedSubmission item) async {
    final app = context.read<AppState>();
    final outcome = await app.retryQueueItem(item.id);
    if (!mounted) return;
    if (outcome.uploaded > 0 && outcome.lastUploadedAnswer != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Answer evaluated! Opening review…')),
      );
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(
            initialAnswer: outcome.lastUploadedAnswer!,
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(outcome.lastError ?? 'Upload failed. Kept in queue.'),
        ),
      );
    }
  }

  Future<void> _removeItem(QueuedSubmission item) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove Queued Answer?',
      message:
          'Remove queued photo for ${item.studentLabel}? This deletes the local copy.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await context.read<AppState>().removeQueuedItem(item.id);
  }

  String _formatTime(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return DateFormat('d MMM, HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final items = app.queue;
    final hasRetryable = items.any((i) => !i.isRejected);

    return Scaffold(
      appBar: AppBar(
        title: Text('Offline Queue (${items.length})'),
        actions: [
          if (items.isNotEmpty)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: (app.retryingQueue || !hasRetryable) ? null : _retryAll,
              icon: app.retryingQueue
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.sync_rounded),
              label: const Text('Retry All'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (items.isNotEmpty)
            Container(
              width: double.infinity,
              color: app.isServerReachable
                  ? AppColors.greenSoft
                  : AppColors.amberSoft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    app.isServerReachable
                        ? Icons.check_circle_outline
                        : Icons.wifi_off_rounded,
                    size: 18,
                    color: app.isServerReachable
                        ? AppColors.green
                        : AppColors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      app.isServerReachable
                          ? 'Server is reachable. Tap Retry All to upload pending answers.'
                          : 'Waiting for laptop server (${app.serverUrl}).',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: app.isServerReachable
                            ? AppColors.green
                            : AppColors.amber,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: items.isEmpty
                ? const EmptyStateView(
                    icon: Icons.cloud_done_outlined,
                    title: 'Offline queue is empty',
                    subtitle:
                        'When the laptop server is unreachable during capture, photos are saved here automatically.',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final file = File(item.localImagePath);
                      return AppCard(
                        borderColor: item.isRejected
                            ? AppColors.red
                            : AppColors.border,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 72,
                                    height: 72,
                                    color: const Color(0xFFE2E8F0),
                                    child: file.existsSync()
                                        ? Image.file(file, fit: BoxFit.cover)
                                        : const Icon(
                                            Icons.broken_image_outlined,
                                            color: AppColors.textMuted,
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          StatusBadge(
                                            label: item.isRejected
                                                ? 'RETAKE NEEDED'
                                                : 'QUEUED',
                                            color: item.isRejected
                                                ? AppColors.red
                                                : AppColors.amber,
                                            backgroundColor: item.isRejected
                                                ? AppColors.redSoft
                                                : AppColors.amberSoft,
                                          ),
                                          const Spacer(),
                                          Text(
                                            _formatTime(item.createdAt),
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        item.studentLabel,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        item.questionText,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Attempts: ${item.attempts}'
                              '${item.lastError != null && item.lastError!.isNotEmpty ? ' · ${item.lastError}' : ''}',
                              style: TextStyle(
                                fontSize: 12,
                                color: item.isRejected
                                    ? AppColors.red
                                    : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.red,
                                  ),
                                  onPressed: () => _removeItem(item),
                                  icon: const Icon(Icons.delete_outline, size: 18),
                                  label: const Text('Remove'),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: app.retryingQueue
                                      ? null
                                      : () => _retryOne(item),
                                  icon: const Icon(Icons.upload_rounded, size: 18),
                                  label: const Text('Retry Now'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
