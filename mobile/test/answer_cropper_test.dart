import 'dart:io';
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

    test('zoom scale and pan math reaches every edge and expands back to 1.0x', () {
      const viewport = Size(390, 680);
      const safeBounds = Rect.fromLTRB(18, 18, 372, 662);
      // Portrait photo rotated +90° -> Landscape 1920 x 1080
      final oriented = orientedImageSize(1080, 1920, 1);
      final baseRect = computeFittedImageRect(viewport, oriented, padding: 18);

      // At 1.0x zoom, full image is visible -> visibleNorm == [0, 0, 1, 1]
      final disp1x = computeZoomedDisplayRect(baseRect, 1.0, Offset.zero);
      final vis1x = computeVisibleNormalizedRect(disp1x, safeBounds);
      expect(vis1x.left, closeTo(0.0, 1e-4));
      expect(vis1x.top, closeTo(0.0, 1e-4));
      expect(vis1x.right, closeTo(1.0, 1e-4));
      expect(vis1x.bottom, closeTo(1.0, 1e-4));

      // Scale to 3.0x: visible width shrinks to 1/3 (~0.3333)
      const zoom = 3.0;
      final size3x = Size(baseRect.width * zoom, baseRect.height * zoom);
      final disp3xCenter = computeZoomedDisplayRect(baseRect, zoom, Offset.zero);
      final vis3xCenter = computeVisibleNormalizedRect(disp3xCenter, safeBounds);
      expect(vis3xCenter.width, closeTo(1.0 / 3.0, 1e-3));

      // Panning all the way right (+infinity clamped) reaches the extreme left edge u = 0.0
      final panLeftEdge = clampZoomPanOffset(
        const Offset(9999, 0),
        safeBounds,
        size3x,
      );
      final dispLeft = computeZoomedDisplayRect(baseRect, zoom, panLeftEdge);
      final visLeft = computeVisibleNormalizedRect(dispLeft, safeBounds);
      expect(visLeft.left, closeTo(0.0, 1e-4));

      // Panning all the way left (-infinity clamped) reaches the extreme right edge u = 1.0
      final panRightEdge = clampZoomPanOffset(
        const Offset(-9999, 0),
        safeBounds,
        size3x,
      );
      final dispRight = computeZoomedDisplayRect(baseRect, zoom, panRightEdge);
      final visRight = computeVisibleNormalizedRect(dispRight, safeBounds);
      expect(visRight.right, closeTo(1.0, 1e-4));
    });

    testWidgets('AnswerCropperScreen supports 2-finger pinch scale, slider zoom, +90° rotation, and Reset',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('cropper_widget_');
      final portraitImg = await _makeTwoToneImage(300, 600);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AnswerCropperScreen(
              sourcePath: '${tempDir.path}/src.png',
              outputDirectory: tempDir,
              preloadedImage: portraitImg,
            ),
          ),
        );
        await tester.pump();

        // Initially 300 x 600 Portrait at 1.0x
        expect(find.textContaining('300 × 600 px · Portrait · 1.0×'), findsOneWidget);

        // Tap +90° -> immediately swaps to 600 x 300 Landscape at 1.0x (100% of photo!)
        await tester.tap(find.text('+90°'));
        await tester.pump();
        expect(find.textContaining('600 × 300 px · Landscape · 1.0×'), findsOneWidget);

        // Simulate 2-finger pinch-to-zoom spreading fingers apart on cropper canvas
        final canvasCenter =
            tester.getCenter(find.byKey(const Key('answer_cropper_canvas')));
        final finger1 = await tester.startGesture(canvasCenter - const Offset(40, 0));
        final finger2 = await tester.startGesture(canvasCenter + const Offset(40, 0));
        await tester.pump();
        await finger1.moveBy(const Offset(-20, 0));
        await finger2.moveBy(const Offset(20, 0));
        await tester.pump();
        await finger1.moveBy(const Offset(-60, 0));
        await finger2.moveBy(const Offset(60, 0));
        await tester.pump();
        await finger1.up();
        await finger2.up();
        await tester.pump();

        // Zoom factor increased > 1.0x and cropped width updated accordingly!
        expect(find.text('1.0×'), findsNothing);

        // Tap Reset -> returns cleanly to 600 x 300 Landscape at 1.0x
        await tester.tap(find.text('Reset'));
        await tester.pump();
        expect(find.textContaining('600 × 300 px · Landscape · 1.0×'), findsOneWidget);
      } finally {
        portraitImg.dispose();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    });

    test('renders non-90-degree fine straighten angle with clean paper-white corner fill', () async {
      final src = await _makeTwoToneImage(200, 200);
      final tilted = await renderRotatedCroppedUiImage(
        src,
        quarterTurns: 0,
        fineAngleDegrees: 12.5,
        normalizedCrop: const Rect.fromLTRB(0, 0, 1, 1),
      );
      expect(tilted.width, 200);
      expect(tilted.height, 200);

      final rgba = (await tilted.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      // Top-right corner (x=198, y=1) lies outside a +12.5° CW tilted square -> filled with white (255,255,255)
      final cornerOffset = (1 * 200 + 198) * 4;
      expect(rgba.getUint8(cornerOffset), 255);
      expect(rgba.getUint8(cornerOffset + 1), 255);
      expect(rgba.getUint8(cornerOffset + 2), 255);

      src.dispose();
      tilted.dispose();
    });

    testWidgets('AnswerCropperScreen fine-angle straighten slider rotates slightly and snaps back to 0°',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('cropper_fine_angle_');
      final img = await _makeTwoToneImage(400, 300);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AnswerCropperScreen(
              sourcePath: '${tempDir.path}/src.png',
              outputDirectory: tempDir,
              preloadedImage: img,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('0.0°'), findsOneWidget);

        // Drag the fine-angle straighten slider to the right (+angle)
        final sliderFinder = find.byKey(const Key('fine_angle_slider'));
        expect(sliderFinder, findsOneWidget);
        await tester.drag(sliderFinder, const Offset(80, 0));
        await tester.pump();

        // Angle readout updates from 0.0° to a positive degree badge in toolbar and AppBar subtitle
        expect(find.text('0.0°'), findsNothing);

        // Tap '0°' quick-snap button -> resets fine angle back to 0.0°
        await tester.tap(find.text('0°'));
        await tester.pump();
        expect(find.text('0.0°'), findsOneWidget);
      } finally {
        img.dispose();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    });
  });
}
