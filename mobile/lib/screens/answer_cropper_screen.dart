import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../theme/app_theme.dart';

class AnswerCropResult {
  const AnswerCropResult({
    required this.croppedFilePath,
    required this.quarterTurns,
    required this.normalizedCrop,
    required this.width,
    required this.height,
  });

  final String croppedFilePath;
  final int quarterTurns;
  final Rect normalizedCrop;
  final int width;
  final int height;
}

/// Returns the oriented width & height after [quarterTurns] clockwise 90° steps.
Size orientedImageSize(int srcWidth, int srcHeight, int quarterTurns) {
  final t = ((quarterTurns % 4) + 4) % 4;
  return t.isOdd
      ? Size(srcHeight.toDouble(), srcWidth.toDouble())
      : Size(srcWidth.toDouble(), srcHeight.toDouble());
}

/// Rotates a normalized `[0..1] x [0..1]` crop rectangle +90° clockwise.
Rect rotateNormalizedRectCw(Rect r) {
  final left = (1.0 - r.bottom).clamp(0.0, 1.0);
  final top = r.left.clamp(0.0, 1.0);
  final right = (1.0 - r.top).clamp(0.0, 1.0);
  final bottom = r.right.clamp(0.0, 1.0);
  return Rect.fromLTRB(
    math.min(left, right),
    math.min(top, bottom),
    math.max(left, right),
    math.max(top, bottom),
  );
}

/// Rotates a normalized `[0..1] x [0..1]` crop rectangle -90° counter-clockwise.
Rect rotateNormalizedRectCcw(Rect r) {
  final left = r.top.clamp(0.0, 1.0);
  final top = (1.0 - r.right).clamp(0.0, 1.0);
  final right = r.bottom.clamp(0.0, 1.0);
  final bottom = (1.0 - r.left).clamp(0.0, 1.0);
  return Rect.fromLTRB(
    math.min(left, right),
    math.min(top, bottom),
    math.max(left, right),
    math.max(top, bottom),
  );
}

/// Computes `BoxFit.contain` destination rect inside [viewport] with [padding] margin
/// so 100% of a portrait or landscape photo is always visible after any 90° rotation.
Rect computeFittedImageRect(
  Size viewport,
  Size orientedImage, {
  double padding = 20.0,
}) {
  final availW = math.max(1.0, viewport.width - padding * 2);
  final availH = math.max(1.0, viewport.height - padding * 2);
  if (orientedImage.width <= 0 || orientedImage.height <= 0) {
    return Rect.fromLTWH(padding, padding, availW, availH);
  }
  final scale = math.min(
    availW / orientedImage.width,
    availH / orientedImage.height,
  );
  final fittedW = orientedImage.width * scale;
  final fittedH = orientedImage.height * scale;
  final left = (viewport.width - fittedW) / 2.0;
  final top = (viewport.height - fittedH) / 2.0;
  return Rect.fromLTWH(left, top, fittedW, fittedH);
}

/// Applies [quarterTurns] clockwise 90° canvas transform mapping `src` into `[0, orientedW] x [0, orientedH]`.
void applyQuarterTurnsCanvasTransform(
  Canvas canvas,
  int quarterTurns,
  double orientedW,
  double orientedH,
) {
  final t = ((quarterTurns % 4) + 4) % 4;
  switch (t) {
    case 1:
      canvas.translate(orientedW, 0);
      canvas.rotate(math.pi / 2.0);
      break;
    case 2:
      canvas.translate(orientedW, orientedH);
      canvas.rotate(math.pi);
      break;
    case 3:
      canvas.translate(0, orientedH);
      canvas.rotate(-math.pi / 2.0);
      break;
    default:
      break;
  }
}

/// Hardware-accelerated rotation + crop renderer producing an exact [ui.Image].
Future<ui.Image> renderRotatedCroppedUiImage(
  ui.Image src, {
  required int quarterTurns,
  required Rect normalizedCrop,
  int maxOutputDimension = 2200,
}) async {
  final t = ((quarterTurns % 4) + 4) % 4;
  final oriented = orientedImageSize(src.width, src.height, t);
  final clamped = Rect.fromLTRB(
    normalizedCrop.left.clamp(0.0, 0.99),
    normalizedCrop.top.clamp(0.0, 0.99),
    normalizedCrop.right.clamp(0.01, 1.0),
    normalizedCrop.bottom.clamp(0.01, 1.0),
  );

  final cropX = clamped.left * oriented.width;
  final cropY = clamped.top * oriented.height;
  final cropW = math.max(1.0, clamped.width * oriented.width);
  final cropH = math.max(1.0, clamped.height * oriented.height);

  final longest = math.max(cropW, cropH);
  final outScale =
      (maxOutputDimension > 0 && longest > maxOutputDimension)
          ? (maxOutputDimension / longest)
          : 1.0;
  final outW = math.max(1, (cropW * outScale).round());
  final outH = math.max(1, (cropH * outScale).round());

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
  );

  canvas.scale(outScale, outScale);
  canvas.translate(-cropX, -cropY);
  applyQuarterTurnsCanvasTransform(
    canvas,
    t,
    oriented.width,
    oriented.height,
  );
  canvas.drawImage(
    src,
    Offset.zero,
    Paint()..filterQuality = FilterQuality.high,
  );

  final picture = recorder.endRecording();
  final rendered = await picture.toImage(outW, outH);
  picture.dispose();
  return rendered;
}

enum _DragHandle {
  none,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
  move,
}

class AnswerCropperScreen extends StatefulWidget {
  const AnswerCropperScreen({
    super.key,
    required this.sourcePath,
    this.initialQuarterTurns = 0,
    this.initialNormalizedCrop,
    this.outputDirectory,
  });

  final String sourcePath;
  final int initialQuarterTurns;
  final Rect? initialNormalizedCrop;
  final Directory? outputDirectory;

  @override
  State<AnswerCropperScreen> createState() => _AnswerCropperScreenState();
}

class _AnswerCropperScreenState extends State<AnswerCropperScreen> {
  ui.Image? _image;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  late int _quarterTurns;
  late Rect _cropNorm;

  _DragHandle _activeHandle = _DragHandle.none;
  Offset? _lastPanPos;
  Rect _lastImageRect = Rect.zero;

  static const Rect _defaultCrop = Rect.fromLTRB(0.03, 0.03, 0.97, 0.97);

  @override
  void initState() {
    super.initState();
    _quarterTurns = ((widget.initialQuarterTurns % 4) + 4) % 4;
    _cropNorm = widget.initialNormalizedCrop ?? _defaultCrop;
    _decodeSource();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decodeSource() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load photo for cropping: $e';
        _loading = false;
      });
    }
  }

  void _rotateCw() {
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      _cropNorm = rotateNormalizedRectCw(_cropNorm);
    });
  }

  void _rotateCcw() {
    setState(() {
      _quarterTurns = (_quarterTurns + 3) % 4;
      _cropNorm = rotateNormalizedRectCcw(_cropNorm);
    });
  }

  void _selectFullPhoto() {
    setState(() {
      _cropNorm = const Rect.fromLTRB(0.0, 0.0, 1.0, 1.0);
    });
  }

  _DragHandle _hitTestHandle(Offset pos, Rect cropScreen) {
    const cornerRadius = 30.0;
    const edgeSlop = 22.0;

    if ((pos - cropScreen.topLeft).distance <= cornerRadius) {
      return _DragHandle.topLeft;
    }
    if ((pos - cropScreen.topRight).distance <= cornerRadius) {
      return _DragHandle.topRight;
    }
    if ((pos - cropScreen.bottomLeft).distance <= cornerRadius) {
      return _DragHandle.bottomLeft;
    }
    if ((pos - cropScreen.bottomRight).distance <= cornerRadius) {
      return _DragHandle.bottomRight;
    }

    final withinX =
        pos.dx >= cropScreen.left - edgeSlop &&
        pos.dx <= cropScreen.right + edgeSlop;
    final withinY =
        pos.dy >= cropScreen.top - edgeSlop &&
        pos.dy <= cropScreen.bottom + edgeSlop;

    if (withinX && (pos.dy - cropScreen.top).abs() <= edgeSlop) {
      return _DragHandle.top;
    }
    if (withinX && (pos.dy - cropScreen.bottom).abs() <= edgeSlop) {
      return _DragHandle.bottom;
    }
    if (withinY && (pos.dx - cropScreen.left).abs() <= edgeSlop) {
      return _DragHandle.left;
    }
    if (withinY && (pos.dx - cropScreen.right).abs() <= edgeSlop) {
      return _DragHandle.right;
    }

    if (cropScreen.contains(pos)) {
      return _DragHandle.move;
    }
    return _DragHandle.none;
  }

  void _onPanStart(DragStartDetails details) {
    if (_lastImageRect.isEmpty) return;
    final cropScreen = Rect.fromLTRB(
      _lastImageRect.left + _cropNorm.left * _lastImageRect.width,
      _lastImageRect.top + _cropNorm.top * _lastImageRect.height,
      _lastImageRect.left + _cropNorm.right * _lastImageRect.width,
      _lastImageRect.top + _cropNorm.bottom * _lastImageRect.height,
    );
    _activeHandle = _hitTestHandle(details.localPosition, cropScreen);
    _lastPanPos = details.localPosition;
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_activeHandle == _DragHandle.none ||
        _lastPanPos == null ||
        _lastImageRect.width <= 1 ||
        _lastImageRect.height <= 1) {
      return;
    }
    final delta = details.localPosition - _lastPanPos!;
    _lastPanPos = details.localPosition;

    final dx = delta.dx / _lastImageRect.width;
    final dy = delta.dy / _lastImageRect.height;

    const minSize = 0.08;
    double l = _cropNorm.left;
    double t = _cropNorm.top;
    double r = _cropNorm.right;
    double b = _cropNorm.bottom;

    switch (_activeHandle) {
      case _DragHandle.topLeft:
        l = (l + dx).clamp(0.0, r - minSize);
        t = (t + dy).clamp(0.0, b - minSize);
        break;
      case _DragHandle.topRight:
        r = (r + dx).clamp(l + minSize, 1.0);
        t = (t + dy).clamp(0.0, b - minSize);
        break;
      case _DragHandle.bottomLeft:
        l = (l + dx).clamp(0.0, r - minSize);
        b = (b + dy).clamp(t + minSize, 1.0);
        break;
      case _DragHandle.bottomRight:
        r = (r + dx).clamp(l + minSize, 1.0);
        b = (b + dy).clamp(t + minSize, 1.0);
        break;
      case _DragHandle.top:
        t = (t + dy).clamp(0.0, b - minSize);
        break;
      case _DragHandle.bottom:
        b = (b + dy).clamp(t + minSize, 1.0);
        break;
      case _DragHandle.left:
        l = (l + dx).clamp(0.0, r - minSize);
        break;
      case _DragHandle.right:
        r = (r + dx).clamp(l + minSize, 1.0);
        break;
      case _DragHandle.move:
        final w = r - l;
        final h = b - t;
        l = (l + dx).clamp(0.0, 1.0 - w);
        t = (t + dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
        break;
      case _DragHandle.none:
        break;
    }

    setState(() {
      _cropNorm = Rect.fromLTRB(l, t, r, b);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    _activeHandle = _DragHandle.none;
    _lastPanPos = null;
  }

  Future<void> _applyCrop() async {
    final src = _image;
    if (src == null || _saving) return;

    setState(() => _saving = true);
    try {
      final rendered = await renderRotatedCroppedUiImage(
        src,
        quarterTurns: _quarterTurns,
        normalizedCrop: _cropNorm,
      );
      final byteData = await rendered.toByteData(
        format: ui.ImageByteFormat.png,
      );
      final outW = rendered.width;
      final outH = rendered.height;
      rendered.dispose();

      if (byteData == null) {
        throw StateError('Failed to encode cropped answer image.');
      }
      final Uint8List pngBytes = byteData.buffer.asUint8List();
      final dir = widget.outputDirectory ?? await getTemporaryDirectory();
      final outPath = p.join(
        dir.path,
        'crop_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await File(outPath).writeAsBytes(pngBytes, flush: true);

      if (!mounted) return;
      Navigator.of(context).pop(
        AnswerCropResult(
          croppedFilePath: outPath,
          quarterTurns: _quarterTurns,
          normalizedCrop: _cropNorm,
          width: outW,
          height: outH,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.red,
          content: Text('Could not crop photo: $e'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    Size? oriented;
    int estW = 0;
    int estH = 0;
    if (img != null) {
      oriented = orientedImageSize(img.width, img.height, _quarterTurns);
      estW = math.max(1, (_cropNorm.width * oriented.width).round());
      estH = math.max(1, (_cropNorm.height * oriented.height).round());
    }
    final isLandscape = estW >= estH;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close_rounded),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Rotate & Crop Answer'),
            if (oriented != null)
              Text(
                '$estW × $estH px · ${isLandscape ? 'Landscape' : 'Portrait'} · ${_quarterTurns * 90}°',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFCBD5E1),
                ),
              ),
          ],
        ),
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: AppColors.tealSoft),
            onPressed: (_loading || _saving || img == null) ? null : _applyCrop,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_rounded),
            label: const Text(
              'Done',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.tealSoft),
              )
            : _error != null || img == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error ?? 'Unable to open image.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final viewport = Size(
                              constraints.maxWidth,
                              constraints.maxHeight,
                            );
                            final orientedSz = orientedImageSize(
                              img.width,
                              img.height,
                              _quarterTurns,
                            );
                            _lastImageRect = computeFittedImageRect(
                              viewport,
                              orientedSz,
                              padding: 22.0,
                            );
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanStart: _onPanStart,
                              onPanUpdate: _onPanUpdate,
                              onPanEnd: _onPanEnd,
                              child: CustomPaint(
                                size: viewport,
                                painter: _CropCanvasPainter(
                                  image: img,
                                  quarterTurns: _quarterTurns,
                                  orientedSize: orientedSz,
                                  imageRect: _lastImageRect,
                                  cropNorm: _cropNorm,
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                      // Bottom rotation & reset controls
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        decoration: const BoxDecoration(
                          color: AppColors.navy,
                          border: Border(
                            top: BorderSide(color: AppColors.navyLight),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Drag corners or edges freely · Rotate 90° keeps full photo visible',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(
                                        color: Color(0xFF475569),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed: _saving ? null : _rotateCcw,
                                    icon: const Icon(
                                      Icons.rotate_90_degrees_ccw_rounded,
                                      size: 19,
                                    ),
                                    label: const Text('-90°'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(
                                        color: Color(0xFF475569),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed: _saving ? null : _rotateCw,
                                    icon: const Icon(
                                      Icons.rotate_90_degrees_cw_rounded,
                                      size: 19,
                                    ),
                                    label: const Text('+90°'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.tealSoft,
                                      side: const BorderSide(
                                        color: Color(0xFF475569),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed:
                                        _saving ? null : _selectFullPhoto,
                                    icon: const Icon(
                                      Icons.crop_free_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Full'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.teal,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                    ),
                                    onPressed: _saving ? null : _applyCrop,
                                    icon: const Icon(
                                      Icons.check_circle_outline,
                                      size: 19,
                                    ),
                                    label: const Text('Apply Crop'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

class _CropCanvasPainter extends CustomPainter {
  const _CropCanvasPainter({
    required this.image,
    required this.quarterTurns,
    required this.orientedSize,
    required this.imageRect,
    required this.cropNorm,
  });

  final ui.Image image;
  final int quarterTurns;
  final Size orientedSize;
  final Rect imageRect;
  final Rect cropNorm;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageRect.isEmpty ||
        orientedSize.width <= 0 ||
        orientedSize.height <= 0) {
      return;
    }

    // 1. Draw full oriented image fitted inside imageRect (0% clipping on any rotation)
    canvas.save();
    canvas.translate(imageRect.left, imageRect.top);
    final previewScale = imageRect.width / orientedSize.width;
    canvas.scale(previewScale, previewScale);
    applyQuarterTurnsCanvasTransform(
      canvas,
      quarterTurns,
      orientedSize.width,
      orientedSize.height,
    );
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();

    // 2. Darken outside crop box
    final cropRect = Rect.fromLTRB(
      imageRect.left + cropNorm.left * imageRect.width,
      imageRect.top + cropNorm.top * imageRect.height,
      imageRect.left + cropNorm.right * imageRect.width,
      imageRect.top + cropNorm.bottom * imageRect.height,
    );

    final outerPath = Path()..addRect(Offset.zero & size);
    final holePath = Path()..addRect(cropRect);
    final scrimPath = Path.combine(
      PathOperation.difference,
      outerPath,
      holePath,
    );
    canvas.drawPath(
      scrimPath,
      Paint()..color = Colors.black.withValues(alpha: 0.60),
    );

    // 3. Rule-of-thirds guide grid
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 1.0;
    for (int i = 1; i <= 2; i++) {
      final gx = cropRect.left + (cropRect.width * i / 3.0);
      final gy = cropRect.top + (cropRect.height * i / 3.0);
      canvas.drawLine(
        Offset(gx, cropRect.top),
        Offset(gx, cropRect.bottom),
        gridPaint,
      );
      canvas.drawLine(
        Offset(cropRect.left, gy),
        Offset(cropRect.right, gy),
        gridPaint,
      );
    }

    // 4. Crisp crop border
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // 5. Bold teal/white corner L-handles & edge pills
    final handlePaint = Paint()
      ..color = AppColors.tealSoft
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    final arm = math.min(20.0, math.min(cropRect.width, cropRect.height) * 0.35);

    // Top-left
    canvas.drawLine(
      cropRect.topLeft,
      cropRect.topLeft + Offset(arm, 0),
      handlePaint,
    );
    canvas.drawLine(
      cropRect.topLeft,
      cropRect.topLeft + Offset(0, arm),
      handlePaint,
    );
    // Top-right
    canvas.drawLine(
      cropRect.topRight,
      cropRect.topRight + Offset(-arm, 0),
      handlePaint,
    );
    canvas.drawLine(
      cropRect.topRight,
      cropRect.topRight + Offset(0, arm),
      handlePaint,
    );
    // Bottom-left
    canvas.drawLine(
      cropRect.bottomLeft,
      cropRect.bottomLeft + Offset(arm, 0),
      handlePaint,
    );
    canvas.drawLine(
      cropRect.bottomLeft,
      cropRect.bottomLeft + Offset(0, -arm),
      handlePaint,
    );
    // Bottom-right
    canvas.drawLine(
      cropRect.bottomRight,
      cropRect.bottomRight + Offset(-arm, 0),
      handlePaint,
    );
    canvas.drawLine(
      cropRect.bottomRight,
      cropRect.bottomRight + Offset(0, -arm),
      handlePaint,
    );

    // Mid-edge grip bars
    final pillPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    if (cropRect.width > 56) {
      canvas.drawLine(
        Offset(cropRect.center.dx - 12, cropRect.top),
        Offset(cropRect.center.dx + 12, cropRect.top),
        pillPaint,
      );
      canvas.drawLine(
        Offset(cropRect.center.dx - 12, cropRect.bottom),
        Offset(cropRect.center.dx + 12, cropRect.bottom),
        pillPaint,
      );
    }
    if (cropRect.height > 56) {
      canvas.drawLine(
        Offset(cropRect.left, cropRect.center.dy - 12),
        Offset(cropRect.left, cropRect.center.dy + 12),
        pillPaint,
      );
      canvas.drawLine(
        Offset(cropRect.right, cropRect.center.dy - 12),
        Offset(cropRect.right, cropRect.center.dy + 12),
        pillPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropCanvasPainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.quarterTurns != quarterTurns ||
        oldDelegate.imageRect != imageRect ||
        oldDelegate.cropNorm != cropNorm;
  }
}
