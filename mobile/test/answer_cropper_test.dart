import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_evaluator/screens/answer_cropper_screen.dart';

/// Builds a test [ui.Image] of [width] x [height] where the top half is pure Red
/// and the bottom half is pure Blue.
Future<ui.Image> _makeTwoToneImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  final halfH = height / 2.0;
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), halfH),
    Paint()..color = const Color(0xFFFF0000),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, halfH, width.toDouble(), height - halfH),
    Paint()..color = const Color(0xFF0000FF),
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  picture.dispose();
  return img;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AnswerCropperScreen 90-degree portrait & landscape geometry', () {
    test('swaps portrait and landscape dimensions on 90-degree quarter turns', () {
      expect(orientedImageSize(1080, 1920, 0), const Size(1080, 1920));
      expect(orientedImageSize(1080, 1920, 1), const Size(1920, 1080));
      expect(orientedImageSize(1080, 1920, 2), const Size(1080, 1920));
      expect(orientedImageSize(1080, 1920, 3), const Size(1920, 1080));
    });

    test('fits 100% of portrait and rotated landscape photos inside phone viewport', () {
      const phoneViewport = Size(390, 680);

      // 1. Portrait photo (1080 x 1920) at 0°
      final p0 = computeFittedImageRect(
        phoneViewport,
        orientedImageSize(1080, 1920, 0),
        padding: 20,
      );
      expect(p0.left >= 20 - 1e-6 && p0.right <= 370 + 1e-6, isTrue);
      expect(p0.top >= 20 - 1e-6 && p0.bottom <= 660 + 1e-6, isTrue);
      expect(p0.width / p0.height, closeTo(1080 / 1920, 1e-4));

      // 2. Same portrait photo rotated +90° -> now landscape (1920 x 1080)
      final p90 = computeFittedImageRect(
        phoneViewport,
        orientedImageSize(1080, 1920, 1),
        padding: 20,
      );
      expect(p90.left >= 20 - 1e-6 && p90.right <= 370 + 1e-6, isTrue);
      expect(p90.top >= 20 - 1e-6 && p90.bottom <= 660 + 1e-6, isTrue);
      expect(p90.width / p90.height, closeTo(1920 / 1080, 1e-4));

      // 3. Landscape photo (1920 x 1080) rotated +90° -> now portrait (1080 x 1920)
      final l90 = computeFittedImageRect(
        phoneViewport,
        orientedImageSize(1920, 1080, 1),
        padding: 20,
      );
      expect(l90.width / l90.height, closeTo(1080 / 1920, 1e-4));
    });

    test('rotating normalized crop rect CW/CCW preserves full-page and sub-region selection', () {
      const fullInset = Rect.fromLTRB(0.03, 0.03, 0.97, 0.97);
      final cw = rotateNormalizedRectCw(fullInset);
      expect(cw.left, closeTo(0.03, 1e-6));
      expect(cw.top, closeTo(0.03, 1e-6));
      expect(cw.right, closeTo(0.97, 1e-6));
      expect(cw.bottom, closeTo(0.97, 1e-6));

      // Asymmetric sub-region: CW followed by CCW restores exact original crop
      const sub = Rect.fromLTRB(0.10, 0.20, 0.80, 0.55);
      final roundTrip = rotateNormalizedRectCcw(rotateNormalizedRectCw(sub));
      expect(roundTrip.left, closeTo(sub.left, 1e-6));
      expect(roundTrip.top, closeTo(sub.top, 1e-6));
      expect(roundTrip.right, closeTo(sub.right, 1e-6));
      expect(roundTrip.bottom, closeTo(sub.bottom, 1e-6));
    });

    test('renders full rotated portrait->landscape and landscape->portrait pixels accurately', () async {
      // Portrait 120 x 240: top half Red, bottom half Blue
      final portraitSrc = await _makeTwoToneImage(120, 240);
      final rotatedCw = await renderRotatedCroppedUiImage(
        portraitSrc,
        quarterTurns: 1,
        normalizedCrop: const Rect.fromLTRB(0, 0, 1, 1),
      );
      // After +90° CW: dimensions must be 240 x 120 (landscape!), left half Blue, right half Red
      expect(rotatedCw.width, 240);
      expect(rotatedCw.height, 120);

      final rgba = (await rotatedCw.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      int pixelR(int x, int y) => rgba.getUint8((y * 240 + x) * 4);
      int pixelB(int x, int y) => rgba.getUint8((y * 240 + x) * 4 + 2);

      // Left side (x=40, y=60) came from old bottom (Blue)
      expect(pixelB(40, 60), greaterThan(200));
      expect(pixelR(40, 60), lessThan(30));
      // Right side (x=200, y=60) came from old top (Red)
      expect(pixelR(200, 60), greaterThan(200));
      expect(pixelB(200, 60), lessThan(30));

      // Now crop only the right half (Red) of the rotated landscape image
      final rightCrop = await renderRotatedCroppedUiImage(
        portraitSrc,
        quarterTurns: 1,
        normalizedCrop: const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0),
      );
      expect(rightCrop.width, 120);
      expect(rightCrop.height, 120);

      // Landscape 240 x 120 rotated -90° CCW (quarterTurns=3) -> 120 x 240 portrait!
      final landscapeSrc = await _makeTwoToneImage(240, 120);
      final rotatedCcw = await renderRotatedCroppedUiImage(
        landscapeSrc,
        quarterTurns: 3,
        normalizedCrop: const Rect.fromLTRB(0, 0, 1, 1),
      );
      expect(rotatedCcw.width, 120);
      expect(rotatedCcw.height, 240);

      portraitSrc.dispose();
      rotatedCw.dispose();
      rightCrop.dispose();
      landscapeSrc.dispose();
      rotatedCcw.dispose();
    });
  });
}
