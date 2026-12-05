/// Camera PPG capture + the full estimation pipeline (plan §6 phase 1).
///
/// Real path: rear camera, torch on, finger on the lens; every frame's
/// mean red-channel value becomes one PPG sample (~30 Hz). The capture
/// runs for [captureDuration] while [SensorSampler] logs motion, light
/// and proximity in parallel.
///
/// Simulated path: where there is no camera (VM, emulator, desktop),
/// or when the user taps "Simulate", a synthetic PPG waveform is
/// generated instead — the rest of the pipeline (SQI → features →
/// model → reading) runs identically, so the app is fully demoable
/// without hardware.
///
/// A low-SQI window never reaches the model: it returns a
/// [CaptureOutcome.rejected] and the UI shows a retry prompt.
///
/// That rule changed 2026-12-05: the finger gate is now the only
/// hard gate. When a finger IS detected the pipeline always returns
/// a number — a window with no beats yields a weak-signal estimate
/// (see [evaluateCaptureWindow]), never a bare rejection. Only a
/// window with no finger on the lens returns no number at all.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/calibration.dart';
import '../core/features.dart';
import '../core/model.dart';
import '../core/ppg_signal.dart';
import '../core/reading.dart';
import '../core/sqi.dart';
import 'sensor_sampler.dart';

/// How long one measurement runs. 20 s gives ~15–25 beats at rest —
/// enough for a stable HR/HRV estimate and a clean waveform.
const captureDuration = Duration(seconds: 20);

/// Result of one capture attempt.
class CaptureOutcome {
  const CaptureOutcome._({this.reading, this.rejected});

  factory CaptureOutcome.reading(BpReading reading) =>
      CaptureOutcome._(reading: reading);

  factory CaptureOutcome.rejected(RejectedReading rejected) =>
      CaptureOutcome._(rejected: rejected);

  final BpReading? reading;
  final RejectedReading? rejected;

  bool get isReading => reading != null;
}

class PpgCaptureService {
  PpgCaptureService({
    SensorSampler? sampler,
    CalibrationState? calibration,
  })  : _sampler = sampler ?? SensorSampler(),
        _calibration = calibration ?? CalibrationState.empty();

  final SensorSampler _sampler;
  CalibrationState _calibration;

  CameraController? _controller;
  bool _capturing = false;

  /// The most recent capture window + SQI, kept so the rejection
  /// screen can export the raw trace for diagnosis (see
  /// trace_export.dart). Null until the first capture finishes.
  CaptureWindow? _lastWindow;
  SqiResult? _lastSqi;

  CaptureWindow? get lastWindow => _lastWindow;
  SqiResult? get lastSqi => _lastSqi;

  bool get isSimulated => _controller == null;

  void updateCalibration(CalibrationState calibration) {
    _calibration = calibration;
  }

  /// True when a rear camera exists and camera permission is granted.
  Future<bool> get canUseCamera async {
    try {
      final cameras = await availableCameras();
      if (!cameras.any((c) => c.lensDirection == CameraLensDirection.back)) {
        return false;
      }
      final status = await Permission.camera.status;
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Requests camera permission. Returns true when granted.
  Future<bool> requestCameraPermission() async {
    final status = await Permission.camera.request();
    return status.isGranted;
  }

  /// Opens the rear camera with the torch on and starts the image
  /// stream. Call before [capture]; call [closeCamera] when done.
  /// Returns false when no usable camera exists (caller falls back
  /// to simulated capture).
  Future<bool> openCamera() async {
    try {
      final cameras = await availableCameras();
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      _controller = CameraController(
        back,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await _controller!.initialize();
      await _controller!.setFlashMode(FlashMode.torch);
      // Lock the camera down before any frame is counted (phone bug,
      // 2026-12-04). With auto-exposure left on, the camera fights
      // the pulse: it dims the frame as blood volume rises and
      // brightens it as it falls, cancelling the very signal PPG
      // needs. So let auto-exposure settle with the torch on, then
      // lock exposure + focus at whatever it chose.
      //
      // Deliberately NO manual exposure offset any more (removed
      // 2026-12-04): the -1.0 stop from the previous fix can only
      // darken the frame, never brighten it, and it is a suspect in
      // the dark traces (mean 1.8, then 4.8) — auto-exposure already
      // compensates for a bright fingertip before the lock, so the
      // offset bought clipping protection at the price of darkness.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      try {
        await _controller!.setExposureMode(ExposureMode.locked);
      } catch (_) {}
      try {
        await _controller!.setFocusMode(FocusMode.locked);
      } catch (_) {}
      return true;
    } catch (e) {
      debugPrint('Camera open failed, using simulated capture: $e');
      _controller = null;
      return false;
    }
  }

  Future<void> closeCamera() async {
    try {
      await _controller?.setFlashMode(FlashMode.off);
    } catch (_) {}
    await _controller?.dispose();
    _controller = null;
  }

  /// Runs one capture for calibration pairing and returns the base
  /// (population-model) estimate plus the extracted features, or null
  /// when the window is rejected / has no pulse. The caller pairs
  /// these with the cuff reading the user typed in.
  Future<({BaseEstimate base, PpgFeatures features, double sqi})?>
      captureForCalibration({
    bool simulate = false,
    void Function(double progress, List<double> trace)? onProgress,
  }) async {
    if (_capturing) {
      throw StateError('A capture is already running.');
    }
    _capturing = true;
    try {
      await _sampler.start();
      final window = simulate || _controller == null
          ? await _simulatedWindow(onProgress, null)
          : await _cameraWindow(onProgress, null, null, null);
      final sqi = const SqiCalculator().compute(window);
      if (!sqi.accepted) return null;
      final features =
          const FeatureExtractor().extract(window.ppg, window.sampleRateHz);
      if (features == null) return null;
      return (
        base: const PopulationModel().estimate(features),
        features: features,
        sqi: sqi.combined,
      );
    } finally {
      _capturing = false;
    }
  }

  /// Runs one full measurement.
  ///
  /// * [simulate] forces the synthetic waveform (VM / demo).
  /// * [onProgress] receives 0–1 as the window fills, plus the live
  ///   luminance trace for the waveform view.
  /// * [onLiveHeartRate] receives a running HR estimate each second.
  Future<CaptureOutcome> capture({
    bool simulate = false,
    void Function(double progress, List<double> trace)? onProgress,
    void Function(double heartRateBpm)? onLiveHeartRate,
    void Function(double pulseStrength)? onLivePulseStrength,
    void Function(double redness)? onLiveRedness,
    ActivityState activityState = ActivityState.resting,
  }) async {
    if (_capturing) {
      throw StateError('A capture is already running.');
    }
    _capturing = true;
    try {
      await _sampler.start();
      final isRealCamera = !simulate && _controller != null;
      final window = isRealCamera
          ? await _cameraWindow(
              onProgress, onLiveHeartRate, onLivePulseStrength,
              onLiveRedness)
          : await _simulatedWindow(onProgress, onLiveHeartRate);
      // Keep the window for trace export (rejection screen).
      _lastWindow = window;
      _lastSqi = const SqiCalculator().compute(window);
      // No-light abort (phone bug, 2026-12-04: mean 1.8, range 0.2):
      // a real-camera window that is still dark cannot contain a
      // pulse, whatever SQI says. Say so plainly instead of the
      // generic "no clear pulse" message after a full 20 seconds.
      // Simulated windows are on a 0–1 scale and never take this path.
      if (isRealCamera && isNoLightWindow(window)) {
        final sqi = const SqiCalculator().compute(window);
        return CaptureOutcome.rejected(
          RejectedReading(
            timestamp: DateTime.now(),
            sqi: sqi.combined,
            retryInstruction:
                'No light is reaching the camera — check the torch is on and your fingertip covers the lens AND the flash, then try again.',
            diagnostics: captureDiagnostics(window, sqi),
          ),
        );
      }
      return _evaluate(window, activityState);
    } finally {
      _capturing = false;
    }
  }

  /// Frames from the first seconds after the torch comes on are
  /// exposure-settling garbage (brightness ramping while the camera
  /// adapts). They used to be counted as part of the 20 s window,
  /// so the drift they carry poisoned peak finding from the start.
  static const _warmUp = Duration(seconds: 2);

  Future<CaptureWindow> _cameraWindow(
    void Function(double, List<double>)? onProgress,
    void Function(double)? onLiveHeartRate,
    void Function(double)? onLivePulseStrength,
    void Function(double)? onLiveRedness,
  ) async {
    final controller = _controller!;
    final ppg = <double>[];
    final redness = <double>[];
    final trace = <double>[];
    final completer = Completer<void>();
    final startedAt = DateTime.now();
    var lastHrReport = DateTime.now();

    await controller.startImageStream((image) {
      if (completer.isCompleted) return;
      final elapsed = DateTime.now().difference(startedAt);
      final light = frameLight(image);
      final red = light.red;
      // Live redness for the finger badge, from the first second:
      // the badge must say "No finger detected" for a TV screen
      // (lit, not red) before the window even starts.
      onLiveRedness?.call(light.redness);
      // Warm-up: don't count the frame in the measurement, but DO
      // show it in the live monitor — the user must see the light
      // level from second 1 (mean < 10 = darkness) and be able to
      // fix finger/flash placement before the window even starts,
      // instead of waiting 20 s for a rejection.
      if (elapsed < _warmUp) {
        trace.add(red);
        if (trace.length > 300) trace.removeAt(0);
        onProgress?.call(0.0, List.of(trace));
        return;
      }
      ppg.add(red);
      redness.add(light.redness);
      trace.add(red);
      if (trace.length > 300) trace.removeAt(0);
      final measured = elapsed - _warmUp;
      onProgress?.call(
        (measured.inMilliseconds / captureDuration.inMilliseconds)
            .clamp(0.0, 1.0),
        List.of(trace),
      );
      if (DateTime.now().difference(lastHrReport).inSeconds >= 1 &&
          ppg.length > 90) {
        lastHrReport = DateTime.now();
        // Live HR uses the *measured* frame rate, not a hardcoded
        // 30 fps — on low preset the stream can run slower, and
        // extracting at the wrong rate shifts every beat interval.
        final fps = ppg.length / (measured.inMilliseconds / 1000);
        final features =
            const FeatureExtractor().extract(ppg, fps);
        if (features != null) onLiveHeartRate?.call(features.heartRateBpm);
        // Live pulse strength: the same autocorrelation the
        // extractor gates on, reported even when it is too weak to
        // yield beats — so the user can ease finger pressure while
        // measuring instead of waiting 20 s for a rejection.
        // Needs >= 4 s of data (pulseStrength returns 0 before that).
        if (ppg.length > 120) {
          onLivePulseStrength?.call(
            FeatureExtractor.pulseStrength(ppg, fps),
          );
        }
      }
      // Early no-light abort: 3 seconds of darkness is enough to
      // know this window can never yield a pulse. Stop at ~5 s
      // total instead of wasting the full 20 s. Checked once a
      // second (every ~30 frames) so the per-frame cost stays nil.
      if (measured.inSeconds >= 3 &&
          ppg.length % 30 == 0 &&
          ppg.isNotEmpty) {
        final mean =
            ppg.reduce((a, b) => a + b) / ppg.length;
        if (mean < noLightMeanThreshold) completer.complete();
      }
      if (measured >= captureDuration) completer.complete();
    });
    // Re-assert the torch after the stream starts: on some devices
    // starting the image stream resets the flash mode, so a torch
    // set only in openCamera() can silently go out — the camera
    // then records darkness (mean ~2–5) for the whole window.
    try {
      await controller.setFlashMode(FlashMode.torch);
    } catch (_) {}
    // Re-lock exposure + focus after the torch re-assert: on some
    // devices changing the flash mode resets auto-exposure, silently
    // unlocking the lock set in openCamera(). The camera then hunts
    // exposure in steps for the whole window — the steps bury the
    // pulse (the 2026-12-04 phone trace: lit, still, periodicity
    // 7%) while the mean stays lit, so nothing aborts early. The
    // 2 s warm-up discards the re-lock settle frames.
    try {
      await controller.setExposureMode(ExposureMode.locked);
    } catch (_) {}
    try {
      await controller.setFocusMode(FocusMode.locked);
    } catch (_) {}

    // Sensor sampling runs alongside the image stream.
    final sensorFuture =
        _sampler.sampleFor(captureDuration + _warmUp);
    await completer.future;
    await controller.stopImageStream();
    // If the window ended early (no-light abort), don't wait out
    // the rest of the sensor window.
    _sampler.requestStop();
    final sensor = await sensorFuture;

    return CaptureWindow(
      ppg: ppg,
      sampleRateHz: ppg.length / captureDuration.inSeconds,
      sensorSamples: sensor.samples,
      redness: redness.isEmpty
          ? neutralRedness
          : redness.reduce((a, b) => a + b) / redness.length,
    );
  }

  Future<CaptureWindow> _simulatedWindow(
    void Function(double, List<double>)? onProgress,
    void Function(double)? onLiveHeartRate,
  ) async {
    const sampleRateHz = 30.0;
    const heartRateBpm = 72.0;
    final ppg = SyntheticPpg.generate(
      heartRateBpm: heartRateBpm,
      sampleRateHz: sampleRateHz,
      durationSeconds: captureDuration.inSeconds.toDouble(),
      noise: 0.015,
    );
    // Play the window back in real time so the UI (waveform, SQI
    // meter, beating heart) behaves exactly like a real capture.
    final sensorFuture = _sampler.sampleFor(captureDuration);
    for (var i = 0; i < ppg.length; i += 15) {
      onProgress?.call(
        i / ppg.length,
        ppg.sublist(0, math.min(i + 15, ppg.length)),
      );
      if (i % 90 == 0) onLiveHeartRate?.call(heartRateBpm);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    onProgress?.call(1.0, ppg);
    final sensor = await sensorFuture;
    // Simulated sensors: phone still on the table, finger on the
    // lens, steady light — a clean window.
    final simulatedSensors = List<SensorSample>.generate(
      sensor.samples.length,
      (i) => SensorSample(
        timestampMs: DateTime.now().millisecondsSinceEpoch + i * 50,
        accelX: 0.0,
        accelY: 0.0,
        accelZ: 9.81,
        gyroX: 0.0,
        gyroY: 0.0,
        gyroZ: 0.0,
        lux: 120.0,
        proximityCm: 0.0,
      ),
    );
    return CaptureWindow(
      ppg: ppg,
      sampleRateHz: sampleRateHz,
      sensorSamples:
          simulatedSensors.isEmpty ? sensor.samples : simulatedSensors,
      // Simulated finger on the lens: red, like a real one.
      redness: 190.0,
    );
  }

  /// SQI → features → model → reading (or rejection). Pure logic —
  /// unit-tested without any camera.
  CaptureOutcome _evaluate(CaptureWindow window, ActivityState state) =>
      evaluateCaptureWindow(window, state, _calibration);

  Future<void> dispose() async {
    await closeCamera();
    await _sampler.dispose();
  }
}

/// Light of a YUV420 frame: mean luminance (Y plane), mean redness
/// (V/Cr plane) and mean red-channel value R = Y + 1.402 * (V - 128).
///
/// The PPG signal is the RED channel (2026-12-05): in
/// finger-transmission mode the flash's red light is what survives
/// the fingertip, so R carries a much larger pulse than Y
/// (green-weighted luminance) does. R is computed per sampled pixel
/// from the Y and V samples at the same position, then averaged.
///
/// BUG FIX, 2026-12-05: the previous version read the V plane's
/// width/height from the plane itself — but on Android those are
/// ALWAYS null (the camera plugin documents Plane.width/height as
/// "will be null on Android"; the CameraX plugin never sets them),
/// so both fell back to 0, the V loop never ran, and redness was
/// ALWAYS exactly 128.0. fingerPresent() then returned false for
/// every frame: the live badge said "No finger detected" even with
/// a real fingertip on the lens (Haider, 2026-12-05 10:24 PKT) and
/// SQI contact scored 0.1 on every lit window. Chroma geometry now
/// comes from the image (width/height are required on CameraImage):
/// the V plane is quarter-resolution (w/2 x h/2) with its own
/// row/pixel stride.
///
/// Interleaved chroma: when pixelStride is 2 the U and V samples
/// share one buffer. Android positions each plane's buffer at its
/// own first sample, so the V buffer starts at V and even-offset
/// sampling reads V (the plugin's own NV21 conversion relies on
/// the same). The parity guard covers a device that does not: if
/// the U plane's even-offset mean equals the V plane's even-offset
/// mean, the two buffers are un-offset duplicates and V sits at
/// odd offsets instead.
({double luminance, double redness, double red}) frameLight(
  CameraImage image,
) {
  final yPlane = image.planes[0];
  final yBytes = yPlane.bytes;
  final yRowStride = yPlane.bytesPerRow;
  final width = image.width;
  final height = image.height;
  // Grid step in full-resolution pixels: the same sample density
  // the old linear 1-in-16 scan had, but aligned to rows so the Y
  // and V samples come from the same pixel (the red channel needs
  // both at once).
  const step = 16;

  // --- V plane geometry + parity guard --------------------------
  Uint8List? vBytes;
  var vRowStride = 0;
  var vPixelStride = 1;
  var vParity = 0;
  if (image.planes.length > 2) {
    final vPlane = image.planes[2];
    vBytes = vPlane.bytes;
    vRowStride = vPlane.bytesPerRow;
    vPixelStride = vPlane.bytesPerPixel ?? 1;
    if (vPixelStride == 2 && image.planes.length > 1) {
      final uPlane = image.planes[1];
      final uMean = _chromaMean(
        uPlane.bytes,
        uPlane.bytesPerRow,
        uPlane.bytesPerPixel ?? 1,
        0,
        width,
        height,
      );
      final vEvenMean =
          _chromaMean(vBytes, vRowStride, vPixelStride, 0, width, height);
      // Identical even-offset means = the two buffers are the same
      // un-offset interleaved buffer, so V is at odd offsets.
      if ((vEvenMean - uMean).abs() < 5) vParity = 1;
    }
  }

  // --- grid sample: Y, V and R at the same pixel ----------------
  var ySum = 0;
  var vSum = 0;
  var rSum = 0.0;
  var count = 0;
  for (var y = 0; y < height; y += step) {
    final yRowStart = y * yRowStride;
    final vRowStart = (y ~/ 2) * vRowStride;
    for (var x = 0; x < width; x += step) {
      final yIdx = yRowStart + x;
      if (yIdx < 0 || yIdx >= yBytes.length) continue;
      final yVal = yBytes[yIdx];
      ySum += yVal;
      if (vBytes != null) {
        final vIdx = vRowStart + (x ~/ 2) * vPixelStride + vParity;
        final vVal =
            (vIdx >= 0 && vIdx < vBytes.length) ? vBytes[vIdx] : 128;
        vSum += vVal;
        var r = yVal + 1.402 * (vVal - 128);
        if (r < 0) r = 0;
        if (r > 255) r = 255;
        rSum += r;
      } else {
        // No chroma plane: red falls back to luminance and redness
        // stays neutral — no colour proof, so no finger claim.
        rSum += yVal.toDouble();
      }
      count++;
    }
  }
  if (count == 0) {
    return (luminance: 0.0, redness: neutralRedness, red: 0.0);
  }
  return (
    luminance: ySum / count,
    redness: vBytes == null ? neutralRedness : vSum / count,
    red: rSum / count,
  );
}

/// Mean of one chroma plane sampled on the chroma grid (step 8 in
/// chroma pixels ≈ step 16 full-resolution), at the given parity
/// offset inside the pixel stride. Used by the parity guard in
/// [frameLight].
double _chromaMean(
  Uint8List bytes,
  int rowStride,
  int pixelStride,
  int parity,
  int width,
  int height,
) {
  final cw = width ~/ 2;
  final ch = height ~/ 2;
  var sum = 0;
  var count = 0;
  for (var y = 0; y < ch; y += 8) {
    final rowStart = y * rowStride;
    for (var x = 0; x < cw; x += 8) {
      final idx = rowStart + x * pixelStride + parity;
      if (idx >= 0 && idx < bytes.length) {
        sum += bytes[idx];
        count++;
      }
    }
  }
  return count == 0 ? neutralRedness : sum / count;
}

/// True when a window is darkness, not a fingertip on a lit lens:
/// mean luminance below [noLightMeanThreshold]. Only call this for
/// real-camera windows — simulated / normalised (0–1) traces have
/// a mean below 10 by construction, so [PpgCaptureService.capture]
/// guards this with `isRealCamera` and never calls it for them.
/// (A dark real trace is mean ~1.8, range ~0.2; a lit fingertip
/// is mean ~100–220.)
bool isNoLightWindow(CaptureWindow window) {
  if (window.ppg.isEmpty) return false;
  final stats = ppgStats(window.ppg, window.sampleRateHz);
  return stats.mean < noLightMeanThreshold;
}

/// True when a fingertip is on the lens for this whole window — the
/// finger gate (2026-12-05). It is the ONLY hard gate in the
/// pipeline: a window with a finger always yields a number (a real
/// measurement when beats are found, a weak-signal estimate when
/// they are not); a window without one yields no number at all.
///
/// Scale-aware: simulated / normalised (0–1) traces carry no
/// absolute light level, so redness alone is the finger proof there
/// (the simulated path sets redness 190 for a finger on the lens).
/// A dark real trace (max <= 2) has neutral redness, so it still
/// fails this test — darkness can never claim a finger.
bool windowHasFinger(CaptureWindow window) {
  if (window.ppg.isEmpty) return false;
  final stats = ppgStats(window.ppg, window.sampleRateHz);
  if (stats.max <= 2.0) return window.redness >= fingerRednessThreshold;
  return fingerPresent(stats.mean, window.redness);
}

/// Human-readable diagnostics for a rejected capture, so a phone
/// screenshot of the rejection screen carries the numbers needed to
/// tell saturation / flat trace / drift apart.
String captureDiagnostics(CaptureWindow window, SqiResult sqi) {
  final stats = ppgStats(window.ppg, window.sampleRateHz);
  return '${stats.summary}\n'
      'SQI ${(sqi.combined * 100).round()}% '
      '(motion ${(sqi.motion * 100).round()} · '
      'contact ${(sqi.contact * 100).round()} · '
      'light ${(sqi.light * 100).round()} · '
      'periodicity ${(sqi.periodicity * 100).round()})'
      '${sqi.missingSensors.isEmpty ? '' : '\nmissing: ${sqi.missingSensors.join(', ')}'}';
}

/// SQI → features → model → reading. Pure logic — unit-tested
/// without any camera.
///
/// Finger gate (2026-12-05, Haider's rule): a finger on the lens
/// ALWAYS yields a number. When beats are found it is a real
/// measurement; when they are not, the pipeline first retries the
/// extraction with relaxed gates — a weak, irregular pulse still
/// carries information, so the estimate comes from the measured
/// signal and varies per capture. Only when even the relaxed
/// extraction finds nothing does the number become the fixed
/// population average (118/76 before calibration). Both estimate
/// kinds are flagged [BpReading.isEstimate] — the population
/// average, labelled as an estimate, never presented as a
/// measurement. Only a window with no finger returns no number
/// at all.
///
/// SQI no longer rejects by itself: a low-SQI window with a finger
/// still yields a number, at low confidence. Motion, light and
/// periodicity only lower the confidence now — the finger gate is
/// the accuracy guard, because a number from a window with no
/// finger on the lens is meaningless, while a number from a weak
/// finger window is at least the population prior, honestly labelled.
CaptureOutcome evaluateCaptureWindow(
  CaptureWindow window,
  ActivityState state,
  CalibrationState calibration,
) {
  final sqi = const SqiCalculator().compute(window);
  if (!windowHasFinger(window)) {
    return CaptureOutcome.rejected(
      RejectedReading(
        timestamp: DateTime.now(),
        sqi: sqi.combined,
        retryInstruction:
            'Finger not detected on the camera — cover the lens and flash fully with your fingertip and try again.',
        diagnostics: captureDiagnostics(window, sqi),
      ),
    );
  }
  final features =
      const FeatureExtractor().extract(window.ppg, window.sampleRateHz);
  // No reliable beats — try once more with relaxed gates before
  // falling back to the population average (2026-12-05): a weak,
  // irregular pulse still carries information, and the number must
  // come from the measured signal, varying per capture — never from
  // added randomness, which would be a fabricated health reading.
  // Only when even the relaxed extraction finds nothing does the
  // number become the fixed population average (118/76).
  // Trace #2 (2026-12-05) proved a lit, still, finger-detected
  // window can carry no regular pulse at all — showing a bare
  // rejection for that hid the problem; showing the estimate with
  // its weak-signal label is honest about what the app knows.
  final relaxedFeatures = features == null
      ? const FeatureExtractor()
          .extract(window.ppg, window.sampleRateHz, relaxed: true)
      : null;
  final isEstimate = features == null;
  final isPopulationAverage = features == null && relaxedFeatures == null;
  final effectiveFeatures =
      features ?? relaxedFeatures ?? PpgFeatures.neutral();
  final base = const PopulationModel().estimate(effectiveFeatures);
  final systolic = calibration.bias.correctSystolic(base.systolic);
  final diastolic = calibration.bias.correctDiastolic(base.diastolic);

  final drift =
      const DriftDetector().driftScore(calibration, effectiveFeatures);
  var confidence = readingConfidence(
    sqi: sqi.combined,
    calibrationAgeDays: calibration.calibrationAgeDays(),
    calibrated: calibration.isCalibrated,
    driftPenalty: drift * 0.15,
  );
  // An estimate carries no pulse information at all — cap its
  // confidence well below any measured reading, whatever SQI says.
  if (isEstimate) confidence = math.min(confidence, 0.30);

  return CaptureOutcome.reading(
    BpReading(
      timestamp: DateTime.now(),
      systolic: systolic,
      diastolic: diastolic,
      heartRate: effectiveFeatures.heartRateBpm,
      confidence: confidence,
      sqi: sqi.combined,
      state: state,
      // -1 = never calibrated (UI shows "Not calibrated yet").
      calibrationAgeDays:
          calibration.isCalibrated ? calibration.calibrationAgeDays() : -1,
      lowConfidence: isEstimate || sqi.verdict != SqiVerdict.acceptedHigh,
      isEstimate: isEstimate,
      isPopulationAverage: isPopulationAverage,
    ),
  );
}
