import 'dart:typed_data';

import 'package:bp_estimation/core/ppg_signal.dart';
import 'package:bp_estimation/services/ppg_capture.dart';
import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake YUV420 frame in the exact shape the real CameraX plugin
/// delivers on Android: planes WITHOUT width/height (null on
/// Android — the 2026-12-05 bug was reading them, so the V loop
/// never ran and redness was always exactly 128), Y plane with its
/// row stride, chroma planes with their own row/pixel stride.
CameraImage fakeFrame({
  int width = 320,
  int height = 240,
  int yValue = 100,
  int vValue = 190,
  int uValue = 100,
  int vPixelStride = 2,
  bool vAtEvenOffset = true,
  bool includeChroma = true,
  int yRowStride = 0, // 0 = width (no padding)
  int chromaRowStride = 0, // 0 = chroma width * pixel stride
}) {
  final yStride = yRowStride == 0 ? width : yRowStride;
  final yBytes = Uint8List(height * yStride);
  for (var row = 0; row < height; row++) {
    for (var col = 0; col < width; col++) {
      yBytes[row * yStride + col] = yValue;
    }
    // Padding bytes (if any) stay 0 — the reader must not count them.
  }
  final planes = <CameraImagePlane>[
    CameraImagePlane(bytes: yBytes, bytesPerRow: yStride),
  ];
  if (includeChroma) {
    final cw = width ~/ 2;
    final ch = height ~/ 2;
    final cStride =
        chromaRowStride == 0 ? cw * vPixelStride : chromaRowStride;
    // U plane buffer: starts at U in both layouts.
    final uBytes = Uint8List(ch * cStride);
    // V plane buffer: starts at V when the device offsets the
    // buffer, at U when it does not (an un-offset duplicate of the
    // U buffer).
    final vBytes = Uint8List(ch * cStride);
    for (var row = 0; row < ch; row++) {
      for (var col = 0; col < cw; col++) {
        final idx = row * cStride + col * vPixelStride;
        if (vPixelStride == 1) {
          uBytes[idx] = uValue;
          vBytes[idx] = vValue;
        } else {
          uBytes[idx] = uValue;
          uBytes[idx + 1] = vValue;
          if (vAtEvenOffset) {
            vBytes[idx] = vValue;
            vBytes[idx + 1] = uValue;
          } else {
            vBytes[idx] = uValue;
            vBytes[idx + 1] = vValue;
          }
        }
      }
    }
    planes.add(
      CameraImagePlane(
        bytes: uBytes,
        bytesPerRow: cStride,
        bytesPerPixel: vPixelStride,
      ),
    );
    planes.add(
      CameraImagePlane(
        bytes: vBytes,
        bytesPerRow: cStride,
        bytesPerPixel: vPixelStride,
      ),
    );
  }
  return CameraImage.fromPlatformInterface(
    CameraImageData(
      format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
      planes: planes,
      height: height,
      width: width,
    ),
  );
}

void main() {
  group('frameLight — 2026-12-05: plane width/height are null on Android',
      () {
    test('finger, interleaved V at even offsets: red ~190, red ~187', () {
      final light = frameLight(fakeFrame());
      expect(light.luminance, closeTo(100, 0.5));
      expect(light.redness, closeTo(190, 1.0));
      // R = Y + 1.402 * (V - 128) = 100 + 1.402 * 62 = 186.9
      expect(light.red, closeTo(186.9, 1.0));
      expect(fingerPresent(light.red, light.redness), isTrue);
    });

    test('finger, un-offset interleaved V (V at odd offsets): still red',
        () {
      final light = frameLight(fakeFrame(vAtEvenOffset: false));
      expect(light.redness, closeTo(190, 1.0));
      expect(light.red, closeTo(186.9, 1.0));
      expect(fingerPresent(light.red, light.redness), isTrue);
    });

    test('finger, planar V (stride 1): red', () {
      final light = frameLight(fakeFrame(vPixelStride: 1));
      expect(light.redness, closeTo(190, 1.0));
      expect(fingerPresent(light.red, light.redness), isTrue);
    });

    test('neutral TV frame: lit but not red', () {
      final light =
          frameLight(fakeFrame(yValue: 150, vValue: 128, uValue: 128));
      expect(light.redness, closeTo(128, 1.0));
      expect(light.red, closeTo(150, 1.0));
      expect(fingerPresent(light.red, light.redness), isFalse);
    });

    test('blue scene is not a finger (reads V, not max of U/V)', () {
      final light =
          frameLight(fakeFrame(yValue: 120, vValue: 100, uValue: 180));
      expect(light.redness, closeTo(100, 1.0));
      expect(fingerPresent(light.red, light.redness), isFalse);
    });

    test('no chroma planes: red falls back to luminance, redness neutral',
        () {
      final light = frameLight(fakeFrame(includeChroma: false));
      expect(light.redness, neutralRedness);
      expect(light.red, closeTo(light.luminance, 0.001));
      expect(fingerPresent(light.red, light.redness), isFalse);
    });

    test('dark frame: red near zero', () {
      final light =
          frameLight(fakeFrame(yValue: 2, vValue: 128, uValue: 128));
      expect(light.red, lessThan(noLightMeanThreshold));
      expect(fingerPresent(light.red, light.redness), isFalse);
    });

    test('Y row padding does not drag the mean down', () {
      final light = frameLight(fakeFrame(yRowStride: 320 + 32));
      expect(light.luminance, closeTo(100, 0.5));
    });
  });
}
