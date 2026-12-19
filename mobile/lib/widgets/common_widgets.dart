import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin,
    this.color = AppColors.surface,
    this.borderColor = AppColors.border,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color color;
  final Color borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    final content = Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: radius,
        border: Border.all(color: borderColor),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: padding,
            child: child,
          ),
        ),
      ),
    );
    if (margin != null) {
      return Padding(padding: margin!, child: content);
    }
    return content;
  }
}

class ServerStatusPill extends StatelessWidget {
  const ServerStatusPill({
    super.key,
    required this.isReachable,
    required this.checking,
    required this.serverUrl,
    this.modelsReady = true,
    this.device,
    this.onTap,
  });

  final bool isReachable;
  final bool checking;
  final String serverUrl;
  final bool modelsReady;
  final String? device;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color dotColor;
    final Color bgColor;
    final String text;

    if (checking) {
      dotColor = AppColors.amber;
      bgColor = AppColors.amberSoft;
      text = 'Checking server…';
    } else if (isReachable && !modelsReady) {
      dotColor = AppColors.amber;
      bgColor = AppColors.amberSoft;
      text = 'Server connected · loading AI models';
    } else if (isReachable) {
      dotColor = AppColors.green;
      bgColor = AppColors.greenSoft;
      final suffix = device != null && device!.isNotEmpty ? ' ($device)' : '';
      text = 'Server connected$suffix';
    } else {
      dotColor = AppColors.red;
      bgColor = AppColors.redSoft;
      text = 'Offline · $serverUrl';
    }

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: dotColor.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (checking)
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(dotColor),
                ),
              )
            else
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: dotColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ServerStatusBanner extends StatelessWidget {
  const ServerStatusBanner({
    super.key,
    this.onConfigureTap,
  });

  final VoidCallback? onConfigureTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (app.isServerReachable && app.queueCount == 0) {
      return const SizedBox.shrink();
    }

    final isOffline = !app.isServerReachable;
    final bg = isOffline ? AppColors.redSoft : AppColors.amberSoft;
    final fg = isOffline ? AppColors.red : AppColors.amber;
    final icon = isOffline ? Icons.cloud_off_rounded : Icons.cloud_upload_outlined;
    final label = isOffline
        ? 'Server unreachable — answers will be queued offline'
        : '${app.queueCount} queued answer${app.queueCount == 1 ? '' : 's'} waiting to sync';

    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
          if (onConfigureTap != null)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: fg,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 32),
              ),
              onPressed: onConfigureTap,
              child: Text(isOffline ? 'Settings' : 'Retry'),
            ),
        ],
      ),
    );
  }
}

class FlagChip extends StatelessWidget {
  const FlagChip({
    super.key,
    required this.code,
    this.compact = false,
  });

  final String code;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fg = flagColor(code);
    final bg = flagBgColor(code);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        flagLabel(code),
        style: TextStyle(
          color: fg,
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    required this.backgroundColor,
    this.icon,
  });

  final String label;
  final Color color;
  final Color backgroundColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class MarkBadge extends StatelessWidget {
  const MarkBadge({
    super.key,
    required this.awarded,
    required this.maxMarks,
    this.large = false,
  });

  final double awarded;
  final double maxMarks;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final ratio = maxMarks > 0 ? (awarded / maxMarks) : 0.0;
    final Color fg;
    final Color bg;
    if (ratio >= 0.99) {
      fg = AppColors.green;
      bg = AppColors.greenSoft;
    } else if (ratio > 0) {
      fg = AppColors.amber;
      bg = AppColors.amberSoft;
    } else {
      fg = AppColors.red;
      bg = AppColors.redSoft;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 14 : 9,
        vertical: large ? 8 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(large ? 10 : 7),
        border: Border.all(
          color: fg.withValues(alpha: 0.25),
        ),
      ),
      child: Text(
        '${formatMarks(awarded)} / ${formatMarks(maxMarks)}',
        style: TextStyle(
          color: fg,
          fontSize: large ? 22 : 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: const BoxDecoration(
                color: Color(0xFFE2E8F0),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 36, color: AppColors.navy),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: destructive ? AppColors.red : AppColors.navy,
            minimumSize: const Size(0, 42),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result == true;
}

/// Reusable dialog to configure laptop server URL (Wi-Fi LAN IP or USB adb reverse).
Future<void> showServerSettingsDialog(BuildContext context) async {
  final app = context.read<AppState>();
  final controller = TextEditingController(text: app.serverUrl);
  bool testing = false;
  String? statusText;
  bool? ok;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Laptop Server Connection'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Server URL',
                  hintText: 'http://192.168.43.1:8000',
                  prefixIcon: Icon(Icons.dns_outlined),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Connection tips:\n'
                '• USB cable: run adb reverse tcp:8000 tcp:8000 and use http://127.0.0.1:8000\n'
                '• Local Wi-Fi hotspot: use your laptop IP, e.g. http://192.168.43.1:8000',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('USB (127.0.0.1)'),
                    onPressed: () {
                      controller.text = 'http://127.0.0.1:8000';
                    },
                  ),
                  ActionChip(
                    label: const Text('Hotspot (192.168.43.1)'),
                    onPressed: () {
                      controller.text = 'http://192.168.43.1:8000';
                    },
                  ),
                ],
              ),
              if (statusText != null) ...[
                const SizedBox(height: 12),
                Text(
                  statusText!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: (ok == true) ? AppColors.green : AppColors.red,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: testing ? null : () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: testing
                ? null
                : () async {
                    setState(() {
                      testing = true;
                      statusText = 'Testing /health…';
                      ok = null;
                    });
                    final reachable = await app.updateServerUrl(controller.text);
                    if (!ctx.mounted) return;
                    setState(() {
                      testing = false;
                      ok = reachable;
                      statusText = reachable
                          ? 'Connected to server successfully.'
                          : 'Could not reach server at that URL.';
                    });
                  },
            child: testing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Save & Test'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
}

class PointMatchCard extends StatelessWidget {
  const PointMatchCard({super.key, required this.match});

  final PointMatch match;

  @override
  Widget build(BuildContext context) {
    final isNegOrDist =
        match.isDistractorTriggered || match.isNegationTriggered;
    final border = isNegOrDist
        ? AppColors.red
        : (match.isNearThreshold ? AppColors.amber : AppColors.border);
    final simColor = isNegOrDist
        ? AppColors.red
        : (match.similarity >= 0.65
            ? AppColors.green
            : (match.similarity >= 0.45 ? AppColors.amber : AppColors.red));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  match.pointText,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MarkBadge(
                awarded: match.awarded,
                maxMarks: match.pointMaxMarks,
              ),
            ],
          ),
          if (match.matchedSpan.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Matched: “${match.matchedSpan}”',
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: match.similarity.clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(simColor),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'sim ${match.similarity.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: simColor,
                ),
              ),
            ],
          ),
          if (match.isDistractorTriggered) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.redSoft,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.block_rounded,
                    size: 16,
                    color: AppColors.red,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      match.matchedDistractorText != null &&
                              match.matchedDistractorText!.isNotEmpty
                          ? 'Distractor matched: “${match.matchedDistractorText}” (0 marks)'
                          : 'Distractor matched — awarded 0 marks.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.red,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (match.isNegationTriggered) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.redSoft,
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.do_not_disturb_on_outlined,
                    size: 16,
                    color: AppColors.red,
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Explicit negation contradicts rubric concept — awarded 0 marks.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.red,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (match.isFlagged) ...[
            const SizedBox(height: 8),
            FlagChip(
              code: match.flagReason ?? 'near_threshold',
              compact: true,
            ),
          ],
        ],
      ),
    );
  }
}
