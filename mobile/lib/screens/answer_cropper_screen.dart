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
    this.fineAngleDegrees = 0.0,
  });

  final String croppedFilePath;
  final int quarterTurns;
  final double fineAngleDegrees;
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
/// so 100% of a portrait or landscape photo is visible at `1.0x` zoom.
Rect computeFittedImageRect(
  Size viewport,
  Size orientedImage, {
  double padding = 18.0,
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

/// Clamps [rawPan] so the scaled image of [displaySize] can reach every edge inside
/// [safeBounds] without drifting off-screen, snapping to 0 on axes smaller than [safeBounds].
Offset clampZoomPanOffset(
  Offset rawPan,
  Rect safeBounds,
  Size displaySize,
) {
  final maxPanX = displaySize.width > safeBounds.width
      ? (displaySize.width - safeBounds.width) / 2.0
      : 0.0;
  final maxPanY = displaySize.height > safeBounds.height
      ? (displaySize.height - safeBounds.height) / 2.0
      : 0.0;
  return Offset(
    rawPan.dx.clamp(-maxPanX, maxPanX),
    rawPan.dy.clamp(-maxPanY, maxPanY),
  );
}

/// Computes the zoomed & panned screen-space display rect of the oriented image.
Rect computeZoomedDisplayRect(
  Rect baseRect,
  double zoom,
  Offset panOffset,
) {
  return Rect.fromCenter(
    center: baseRect.center + panOffset,
    width: baseRect.width * zoom,
    height: baseRect.height * zoom,
  );
}

/// Maps a normalized `[0..1]` rect into screen coordinates on [displayRect].
Rect normalizedToScreenRect(Rect norm, Rect displayRect) {
  return Rect.fromLTRB(
    displayRect.left + norm.left * displayRect.width,
    displayRect.top + norm.top * displayRect.height,
    displayRect.left + norm.right * displayRect.width,
    displayRect.top + norm.bottom * displayRect.height,
  );
}

/// Maps a screen-space rect back into normalized `[0..1]` image coordinates on [displayRect].
Rect screenToNormalizedRect(Rect screenRect, Rect displayRect) {
  if (displayRect.width <= 0 || displayRect.height <= 0) {
    return const Rect.fromLTRB(0, 0, 1, 1);
  }
  final l = ((screenRect.left - displayRect.left) / displayRect.width)
      .clamp(0.0, 0.99);
  final t = ((screenRect.top - displayRect.top) / displayRect.height)
      .clamp(0.0, 0.99);
  final r = ((screenRect.right - displayRect.left) / displayRect.width)
      .clamp(l + 0.01, 1.0);
  final b = ((screenRect.bottom - displayRect.top) / displayRect.height)
      .clamp(t + 0.01, 1.0);
  return Rect.fromLTRB(l, t, r, b);
}

/// Computes the normalized `[0..1]` portion of [displayRect] currently visible inside [safeBounds].
Rect computeVisibleNormalizedRect(Rect displayRect, Rect safeBounds) {
  final visibleScreen = displayRect.intersect(safeBounds);
  if (visibleScreen.width <= 0 || visibleScreen.height <= 0) {
    return const Rect.fromLTRB(0, 0, 1, 1);
  }
  return screenToNormalizedRect(visibleScreen, displayRect);
}

/// Fits [candidate] inside [bounds] (translating first to preserve size, then clamping).
Rect fitScreenRectInsideBounds(
  Rect candidate,
  Rect bounds, {
  double minDimension = 40.0,
}) {
  final w = candidate.width
      .clamp(math.min(minDimension, bounds.width), bounds.width)
      .toDouble();
  final h = candidate.height
      .clamp(math.min(minDimension, bounds.height), bounds.height)
      .toDouble();
  final left = candidate.left.clamp(bounds.left, bounds.right - w).toDouble();
  final top = candidate.top.clamp(bounds.top, bounds.bottom - h).toDouble();
  return Rect.fromLTWH(left, top, w, h);
}

/// Applies [fineAngleDegrees] slight tilt around `([orientedW]/2, [orientedH]/2)` followed by
/// [quarterTurns] clockwise 90° canvas transform mapping `src` into `[0, orientedW] x [0, orientedH]`.
void applyQuarterTurnsCanvasTransform(
  Canvas canvas,
  int quarterTurns,
  double orientedW,
  double orientedH, {
  double fineAngleDegrees = 0.0,
}) {
  if (fineAngleDegrees.abs() > 1e-4) {
    final cx = orientedW / 2.0;
    final cy = orientedH / 2.0;
    canvas.translate(cx, cy);
    canvas.rotate(fineAngleDegrees * math.pi / 180.0);
    canvas.translate(-cx, -cy);
  }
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

/// Hardware-accelerated rotation (+90°/-90° + fine straighten angle) + crop renderer producing an exact [ui.Image].
Future<ui.Image> renderRotatedCroppedUiImage(
  ui.Image src, {
  required int quarterTurns,
  required Rect normalizedCrop,
  double fineAngleDegrees = 0.0,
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

  // Fill backdrop with paper-white so tilted corners never introduce dark triangles for OCR thresholding.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    Paint()..color = const Color(0xFFFFFFFF),
  );

  canvas.scale(outScale, outScale);
  canvas.translate(-cropX, -cropY);
  applyQuarterTurnsCanvasTransform(
    canvas,
    t,
    oriented.width,
    oriented.height,
    fineAngleDegrees: fineAngleDegrees,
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
  interior,
  pinchScalePan,
}

class AnswerCropperScreen extends StatefulWidget {
  const AnswerCropperScreen({
    super.key,
    required this.sourcePath,
    this.initialQuarterTurns = 0,
    this.initialFineAngleDegrees = 0.0,
    this.initialNormalizedCrop,
    this.outputDirectory,
    this.preloadedImage,
  });

  final String sourcePath;
  final int initialQuarterTurns;
  final double initialFineAngleDegrees;
  final Rect? initialNormalizedCrop;
  final Directory? outputDirectory;
  final ui.Image? preloadedImage;

  @override
  State<AnswerCropperScreen> createState() => _AnswerCropperScreenState();
}

class _AnswerCropperScreenState extends State<AnswerCropperScreen> {
  static const double _viewportPadding = 18.0;
  static const double _minZoom = 1.0;
  static const double _maxZoom = 6.0;
  static const double _minFineAngle = -30.0;
  static const double _maxFineAngle = 30.0;
  static const Rect _fullNorm = Rect.fromLTRB(0.0, 0.0, 1.0, 1.0);

  ui.Image? _image;
  bool _ownsImage = true;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  late int _quarterTurns;
  late double _fineAngleDegrees;
  late Rect _cropNorm;
  late bool _customSubCrop;

  double _zoom = 1.0;
  Offset _panOffset = Offset.zero;

  _DragHandle _activeHandle = _DragHandle.none;
  double _gestureStartZoom = 1.0;
  Offset? _lastFocalPoint;

  Size _lastViewport = Size.zero;
  Rect _lastSafeBounds = Rect.zero;
  Rect _lastBaseRect = Rect.zero;
  Rect _lastDisplayRect = Rect.zero;

  @override
  void initState() {
    super.initState();
    _quarterTurns = ((widget.initialQuarterTurns % 4) + 4) % 4;
    _fineAngleDegrees = widget.initialFineAngleDegrees
        .clamp(_minFineAngle, _maxFineAngle)
        .toDouble();
    if (widget.initialNormalizedCrop != null) {
      _cropNorm = widget.initialNormalizedCrop!;
      final c = _cropNorm;
      _customSubCrop =
          c.left > 0.01 || c.top > 0.01 || c.right < 0.99 || c.bottom < 0.99;
    } else {
      _cropNorm = _fullNorm;
      _customSubCrop = false;
    }
    if (widget.preloadedImage != null) {
      _image = widget.preloadedImage;
      _ownsImage = false;
      _loading = false;
    } else {
      _decodeSource();
    }
  }

  @override
  void dispose() {
    if (_ownsImage) {
      _image?.dispose();
    }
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
      _zoom = 1.0;
      _panOffset = Offset.zero;
      _cropNorm = _customSubCrop ? rotateNormalizedRectCw(_cropNorm) : _fullNorm;
    });
  }

  void _rotateCcw() {
    setState(() {
      _quarterTurns = (_quarterTurns + 3) % 4;
      _zoom = 1.0;
      _panOffset = Offset.zero;
      _cropNorm =
          _customSubCrop ? rotateNormalizedRectCcw(_cropNorm) : _fullNorm;
    });
  }

  void _resetZoomAndFullCrop() {
    setState(() {
      _zoom = 1.0;
      _fineAngleDegrees = 0.0;
      _panOffset = Offset.zero;
      _customSubCrop = false;
      _cropNorm = _fullNorm;
    });
  }

  String _formatFineAngle(double deg) {
    if (deg.abs() < 0.05) return '0.0°';
    return '${deg > 0 ? '+' : ''}${deg.toStringAsFixed(1)}°';
  }

  /// Zooms to [targetZoom] keeping [anchorScreenPoint] stationary over the same image pixel,
  /// and keeps the crop frame visible inside `_lastSafeBounds`.
  void _applyZoomAnchored(double targetZoom, Offset anchorScreenPoint) {
    if (_lastBaseRect.isEmpty || _lastDisplayRect.isEmpty) {
      setState(() => _zoom = targetZoom.clamp(_minZoom, _maxZoom));
      return;
    }

    final newZoom = targetZoom.clamp(_minZoom, _maxZoom);
    final oldDisp = _lastDisplayRect;
    final prevScreenCrop = normalizedToScreenRect(_cropNorm, oldDisp);

    final u = ((anchorScreenPoint.dx - oldDisp.left) / oldDisp.width)
        .clamp(0.0, 1.0);
    final v = ((anchorScreenPoint.dy - oldDisp.top) / oldDisp.height)
        .clamp(0.0, 1.0);

    final newW = _lastBaseRect.width * newZoom;
    final newH = _lastBaseRect.height * newZoom;
    final newLeft = anchorScreenPoint.dx - u * newW;
    final newTop = anchorScreenPoint.dy - v * newH;
    final rawPan =
        Offset(newLeft + newW / 2.0, newTop + newH / 2.0) - _lastBaseRect.center;
    final clampedPan = clampZoomPanOffset(
      rawPan,
      _lastSafeBounds,
      Size(newW, newH),
    );
    final newDisp = computeZoomedDisplayRect(
      _lastBaseRect,
      newZoom,
      clampedPan,
    );

    Rect nextCropNorm;
    if (!_customSubCrop) {
      nextCropNorm = computeVisibleNormalizedRect(newDisp, _lastSafeBounds);
    } else {
      final visibleBounds = newDisp.intersect(_lastSafeBounds);
      final fittedScreen = fitScreenRectInsideBounds(
        prevScreenCrop,
        visibleBounds,
      );
      nextCropNorm = screenToNormalizedRect(fittedScreen, newDisp);
    }

    setState(() {
      _zoom = newZoom;
      _panOffset = clampedPan;
      _cropNorm = nextCropNorm;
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

    return _DragHandle.interior;
  }

  void _onScaleStart(ScaleStartDetails details) {
    if (_lastDisplayRect.isEmpty) return;
    _gestureStartZoom = _zoom;
    _lastFocalPoint = details.localFocalPoint;

    if (details.pointerCount >= 2) {
      _activeHandle = _DragHandle.pinchScalePan;
      return;
    }
    final cropScreen = normalizedToScreenRect(_cropNorm, _lastDisplayRect);
    _activeHandle = _hitTestHandle(details.localFocalPoint, cropScreen);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_lastBaseRect.isEmpty ||
        _lastDisplayRect.isEmpty ||
        _lastFocalPoint == null) {
      return;
    }

    final prevFocal = _lastFocalPoint!;
    final curFocal = details.localFocalPoint;
    _lastFocalPoint = curFocal;

    // 1. Multi-touch pinch-to-zoom + 2-finger pan
    if (details.pointerCount >= 2 ||
        _activeHandle == _DragHandle.pinchScalePan) {
      _activeHandle = _DragHandle.pinchScalePan;
      final newZoom =
          (_gestureStartZoom * details.scale).clamp(_minZoom, _maxZoom);
      final oldDisp = _lastDisplayRect;
      final prevScreenCrop = normalizedToScreenRect(_cropNorm, oldDisp);

      final u = ((prevFocal.dx - oldDisp.left) / oldDisp.width).clamp(0.0, 1.0);
      final v = ((prevFocal.dy - oldDisp.top) / oldDisp.height).clamp(0.0, 1.0);

      final newW = _lastBaseRect.width * newZoom;
      final newH = _lastBaseRect.height * newZoom;
      final newLeft = curFocal.dx - u * newW;
      final newTop = curFocal.dy - v * newH;
      final rawPan = Offset(newLeft + newW / 2.0, newTop + newH / 2.0) -
          _lastBaseRect.center;
      final clampedPan = clampZoomPanOffset(
        rawPan,
        _lastSafeBounds,
        Size(newW, newH),
      );
      final newDisp = computeZoomedDisplayRect(
        _lastBaseRect,
        newZoom,
        clampedPan,
      );

      Rect nextCropNorm;
      if (!_customSubCrop) {
        nextCropNorm = computeVisibleNormalizedRect(newDisp, _lastSafeBounds);
      } else {
        final visBounds = newDisp.intersect(_lastSafeBounds);
        final fittedScreen = fitScreenRectInsideBounds(
          prevScreenCrop,
          visBounds,
        );
        nextCropNorm = screenToNormalizedRect(fittedScreen, newDisp);
      }

      setState(() {
        _zoom = newZoom;
        _panOffset = clampedPan;
        _cropNorm = nextCropNorm;
      });
      return;
    }

    // 2. Single-finger drag
    final delta = curFocal - prevFocal;
    final oldDisp = _lastDisplayRect;
    final visScreen = oldDisp.intersect(_lastSafeBounds);
    if (visScreen.width <= 4 || visScreen.height <= 4) return;

    if (_activeHandle == _DragHandle.interior) {
      if (_zoom > 1.01) {
        // Pan the zoomed photo smoothly underneath the crop frame!
        final prevScreenCrop = normalizedToScreenRect(_cropNorm, oldDisp);
        final newPan = clampZoomPanOffset(
          _panOffset + delta,
          _lastSafeBounds,
          oldDisp.size,
        );
        final newDisp = computeZoomedDisplayRect(
          _lastBaseRect,
          _zoom,
          newPan,
        );
        final nextCropNorm = !_customSubCrop
            ? computeVisibleNormalizedRect(newDisp, _lastSafeBounds)
            : screenToNormalizedRect(
                fitScreenRectInsideBounds(
                  prevScreenCrop,
                  newDisp.intersect(_lastSafeBounds),
                ),
                newDisp,
              );
        setState(() {
          _panOffset = newPan;
          _cropNorm = nextCropNorm;
        });
      } else if (_customSubCrop) {
        // At 1.0x zoom with a custom sub-crop box, slide the crop box over the photo.
        final curScreen = normalizedToScreenRect(_cropNorm, oldDisp);
        final shifted = fitScreenRectInsideBounds(
          curScreen.shift(delta),
          visScreen,
        );
        setState(() {
          _cropNorm = screenToNormalizedRect(shifted, oldDisp);
        });
      }
      return;
    }

    // 3. Single-finger corner / edge handle resize (in screen pixels within visible photo bounds)
    final cur = normalizedToScreenRect(_cropNorm, oldDisp);
    final minBox = math.min(44.0, math.min(visScreen.width, visScreen.height) * 0.5);
    double l = cur.left;
    double t = cur.top;
    double r = cur.right;
    double b = cur.bottom;

    switch (_activeHandle) {
      case _DragHandle.topLeft:
        l = (l + delta.dx).clamp(visScreen.left, r - minBox);
        t = (t + delta.dy).clamp(visScreen.top, b - minBox);
        break;
      case _DragHandle.topRight:
        r = (r + delta.dx).clamp(l + minBox, visScreen.right);
        t = (t + delta.dy).clamp(visScreen.top, b - minBox);
        break;
      case _DragHandle.bottomLeft:
        l = (l + delta.dx).clamp(visScreen.left, r - minBox);
        b = (b + delta.dy).clamp(t + minBox, visScreen.bottom);
        break;
      case _DragHandle.bottomRight:
        r = (r + delta.dx).clamp(l + minBox, visScreen.right);
        b = (b + delta.dy).clamp(t + minBox, visScreen.bottom);
        break;
      case _DragHandle.top:
        t = (t + delta.dy).clamp(visScreen.top, b - minBox);
        break;
      case _DragHandle.bottom:
        b = (b + delta.dy).clamp(t + minBox, visScreen.bottom);
        break;
      case _DragHandle.left:
        l = (l + delta.dx).clamp(visScreen.left, r - minBox);
        break;
      case _DragHandle.right:
        r = (r + delta.dx).clamp(l + minBox, visScreen.right);
        break;
      case _DragHandle.interior:
      case _DragHandle.pinchScalePan:
      case _DragHandle.none:
        break;
    }

    setState(() {
      _customSubCrop = true;
      _cropNorm = screenToNormalizedRect(Rect.fromLTRB(l, t, r, b), oldDisp);
    });
  }

  void _onScaleEnd(ScaleEndDetails _) {
    _activeHandle = _DragHandle.none;
    _lastFocalPoint = null;
  }

  Future<void> _applyCrop() async {
    final src = _image;
    if (src == null || _saving) return;

    setState(() => _saving = true);
    try {
      final rendered = await renderRotatedCroppedUiImage(
        src,
        quarterTurns: _quarterTurns,
        fineAngleDegrees: _fineAngleDegrees,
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
          fineAngleDegrees: _fineAngleDegrees,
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
            const Text('Rotate, Scale & Crop'),
            if (oriented != null)
              Text(
                '$estW × $estH px · ${isLandscape ? 'Landscape' : 'Portrait'} · ${_zoom.toStringAsFixed(1)}×'
                '${_fineAngleDegrees.abs() >= 0.05 ? ' · ${_formatFineAngle(_fineAngleDegrees)}' : ''}',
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
                            _lastViewport = viewport;
                            _lastSafeBounds = Rect.fromLTRB(
                              _viewportPadding,
                              _viewportPadding,
                              math.max(
                                _viewportPadding + 1,
                                viewport.width - _viewportPadding,
                              ),
                              math.max(
                                _viewportPadding + 1,
                                viewport.height - _viewportPadding,
                              ),
                            );
                            _lastBaseRect = computeFittedImageRect(
                              viewport,
                              orientedSz,
                              padding: _viewportPadding,
                            );
                            final clampedPan = clampZoomPanOffset(
                              _panOffset,
                              _lastSafeBounds,
                              Size(
                                _lastBaseRect.width * _zoom,
                                _lastBaseRect.height * _zoom,
                              ),
                            );
                            _lastDisplayRect = computeZoomedDisplayRect(
                              _lastBaseRect,
                              _zoom,
                              clampedPan,
                            );

                            return ClipRect(
                              child: GestureDetector(
                                key: const Key('answer_cropper_canvas'),
                                behavior: HitTestBehavior.opaque,
                                onScaleStart: _onScaleStart,
                                onScaleUpdate: _onScaleUpdate,
                                onScaleEnd: _onScaleEnd,
                                child: CustomPaint(
                                  size: viewport,
                                  painter: _CropCanvasPainter(
                                    image: img,
                                    quarterTurns: _quarterTurns,
                                    fineAngleDegrees: _fineAngleDegrees,
                                    orientedSize: orientedSz,
                                    displayRect: _lastDisplayRect,
                                    cropNorm: _cropNorm,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                      // Bottom Scale Slider + Rotation + Reset Controls
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                        decoration: const BoxDecoration(
                          color: AppColors.navy,
                          border: Border(
                            top: BorderSide(color: AppColors.navyLight),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Fine-Angle Straighten Slider (-30° to +30°, 0.5° precision, tap angle badge to snap 0°)
                            Row(
                              children: [
                                const Icon(
                                  Icons.straighten_rounded,
                                  size: 18,
                                  color: Color(0xFFCBD5E1),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  key: const Key('fine_angle_reset_badge'),
                                  borderRadius: BorderRadius.circular(4),
                                  onTap: _saving
                                      ? null
                                      : () => setState(
                                            () => _fineAngleDegrees = 0.0,
                                          ),
                                  child: SizedBox(
                                    width: 46,
                                    child: Text(
                                      _formatFineAngle(_fineAngleDegrees),
                                      style: TextStyle(
                                        fontSize: 12.0,
                                        fontWeight: FontWeight.w700,
                                        color: _fineAngleDegrees.abs() >= 0.05
                                            ? AppColors.tealSoft
                                            : Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      activeTrackColor: AppColors.tealSoft,
                                      inactiveTrackColor:
                                          const Color(0xFF334155),
                                      thumbColor: Colors.white,
                                      overlayShape:
                                          const RoundSliderOverlayShape(
                                        overlayRadius: 14,
                                      ),
                                      trackHeight: 3.0,
                                    ),
                                    child: Slider(
                                      key: const Key('fine_angle_slider'),
                                      value: _fineAngleDegrees.clamp(
                                        _minFineAngle,
                                        _maxFineAngle,
                                      ),
                                      min: _minFineAngle,
                                      max: _maxFineAngle,
                                      divisions: 120,
                                      onChanged: _saving
                                          ? null
                                          : (val) {
                                              // Snap within ±0.35° of 0° for effortless horizontal alignment
                                              final snapped =
                                                  val.abs() < 0.35
                                                      ? 0.0
                                                      : (val * 2).round() / 2.0;
                                              setState(
                                                () =>
                                                    _fineAngleDegrees = snapped,
                                              );
                                            },
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 46,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor:
                                          _fineAngleDegrees.abs() >= 0.05
                                              ? AppColors.tealSoft
                                              : const Color(0xFF64748B),
                                      minimumSize: const Size(0, 28),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                    ),
                                    onPressed: (_saving ||
                                            _fineAngleDegrees.abs() < 0.05)
                                        ? null
                                        : () => setState(
                                              () => _fineAngleDegrees = 0.0,
                                            ),
                                    child: const Text(
                                      '0°',
                                      style: TextStyle(
                                        fontSize: 12.0,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            // 1-Handed Scale / Zoom Slider
                            Row(
                              children: [
                                const Icon(
                                  Icons.zoom_in_rounded,
                                  size: 18,
                                  color: Color(0xFFCBD5E1),
                                ),
                                const SizedBox(width: 6),
                                SizedBox(
                                  width: 42,
                                  child: Text(
                                    '${_zoom.toStringAsFixed(1)}×',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      activeTrackColor: AppColors.tealSoft,
                                      inactiveTrackColor:
                                          const Color(0xFF334155),
                                      thumbColor: Colors.white,
                                      overlayShape:
                                          const RoundSliderOverlayShape(
                                        overlayRadius: 14,
                                      ),
                                      trackHeight: 3.5,
                                    ),
                                    child: Slider(
                                      key: const Key('zoom_scale_slider'),
                                      value: _zoom.clamp(_minZoom, _maxZoom),
                                      min: _minZoom,
                                      max: _maxZoom,
                                      onChanged: _saving
                                          ? null
                                          : (val) {
                                              final anchor =
                                                  !_lastDisplayRect.isEmpty
                                                      ? normalizedToScreenRect(
                                                          _cropNorm,
                                                          _lastDisplayRect,
                                                        ).center
                                                      : Offset(
                                                          _lastViewport.width /
                                                              2,
                                                          _lastViewport.height /
                                                              2,
                                                        );
                                              _applyZoomAnchored(val, anchor);
                                            },
                                    ),
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.tealSoft,
                                    minimumSize: const Size(0, 32),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  onPressed:
                                      _saving ? null : _resetZoomAndFullCrop,
                                  child: const Text(
                                    'Reset',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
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
    required this.fineAngleDegrees,
    required this.orientedSize,
    required this.displayRect,
    required this.cropNorm,
  });

  final ui.Image image;
  final int quarterTurns;
  final double fineAngleDegrees;
  final Size orientedSize;
  final Rect displayRect;
  final Rect cropNorm;

  @override
  void paint(Canvas canvas, Size size) {
    if (displayRect.isEmpty ||
        orientedSize.width <= 0 ||
        orientedSize.height <= 0) {
      return;
    }

    // 1. Draw oriented, fine-tilted & zoomed image into displayRect
    canvas.save();
    canvas.translate(displayRect.left, displayRect.top);
    final previewScale = displayRect.width / orientedSize.width;
    canvas.scale(previewScale, previewScale);
    applyQuarterTurnsCanvasTransform(
      canvas,
      quarterTurns,
      orientedSize.width,
      orientedSize.height,
      fineAngleDegrees: fineAngleDegrees,
    );
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();

    // 2. Darken everything outside the active crop frame
    final cropRect = normalizedToScreenRect(cropNorm, displayRect);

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

    // 3. Rule-of-thirds guide grid (+ fine horizontal straighten guides when tilted)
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
    if (fineAngleDegrees.abs() >= 0.05) {
      final fineGuidePaint = Paint()
        ..color = AppColors.tealSoft.withValues(alpha: 0.35)
        ..strokeWidth = 0.8;
      for (int i = 1; i <= 5; i++) {
        final gy = cropRect.top + (cropRect.height * i / 6.0);
        canvas.drawLine(
          Offset(cropRect.left, gy),
          Offset(cropRect.right, gy),
          fineGuidePaint,
        );
      }
    }

    // 4. Crisp crop border
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // 5. Bold teal/white corner L-handles & edge grip bars
    final handlePaint = Paint()
      ..color = AppColors.tealSoft
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    final arm =
        math.min(22.0, math.min(cropRect.width, cropRect.height) * 0.35);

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
        Offset(cropRect.center.dx - 14, cropRect.top),
        Offset(cropRect.center.dx + 14, cropRect.top),
        pillPaint,
      );
      canvas.drawLine(
        Offset(cropRect.center.dx - 14, cropRect.bottom),
        Offset(cropRect.center.dx + 14, cropRect.bottom),
        pillPaint,
      );
    }
    if (cropRect.height > 56) {
      canvas.drawLine(
        Offset(cropRect.left, cropRect.center.dy - 14),
        Offset(cropRect.left, cropRect.center.dy + 14),
        pillPaint,
      );
      canvas.drawLine(
        Offset(cropRect.right, cropRect.center.dy - 14),
        Offset(cropRect.right, cropRect.center.dy + 14),
        pillPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropCanvasPainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.quarterTurns != quarterTurns ||
        oldDelegate.fineAngleDegrees != fineAngleDegrees ||
        oldDelegate.displayRect != displayRect ||
        oldDelegate.cropNorm != cropNorm;
  }
}
