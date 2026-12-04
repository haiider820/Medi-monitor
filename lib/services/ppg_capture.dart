/// Camera PPG capture + the full estimation pipeline (plan §6 phase 1).
///
/// Real path: rear camera, torch on, finger on the lens; every frame's
/// mean Y-plane luminance becomes one PPG sample (~30 Hz). The capture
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
          : await _cameraWindow(onProgress, null, null);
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
              onProgress, onLiveHeartRate, onLivePulseStrength)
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
  ) async {
    final controller = _controller!;
    final ppg = <double>[];
    final trace = <double>[];
    final completer = Completer<void>();
    final startedAt = DateTime.now();
    var lastHrReport = DateTime.now();

    await controller.startImageStream((image) {
      if (completer.isCompleted) return;
      final elapsed = DateTime.now().difference(startedAt);
      final luminance = _meanLuminance(image);
      // Warm-up: don't count the frame in the measurement, but DO
      // show it in the live monitor — the user must see the light
      // level from second 1 (mean < 10 = darkness) and be able to
      // fix finger/flash placement before the window even starts,
      // instead of waiting 20 s for a rejection.
      if (elapsed < _warmUp) {
        trace.add(luminance);
        if (trace.length > 300) trace.removeAt(0);
        onProgress?.call(0.0, List.of(trace));
        return;
      }
      ppg.add(luminance);
      trace.add(luminance);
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
    );
  }

  /// Mean luminance of a YUV420 frame: the Y plane is the first
  /// plane, one byte per pixel. A 1-in-16 subsample keeps the per-frame
  /// cost trivial at 30 fps.
  double _meanLuminance(CameraImage image) {
    final plane = image.planes[0];
    final bytes = plane.bytes;
    var sum = 0;
    var count = 0;
    for (var i = 0; i < bytes.length; i += 16) {
      sum += bytes[i];
      count++;
    }
    return count == 0 ? 0 : sum / count;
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

CaptureOutcome evaluateCaptureWindow(
  CaptureWindow window,
  ActivityState state,
  CalibrationState calibration,
) {
  final sqi = const SqiCalculator().compute(window);
  if (!sqi.accepted) {
    return CaptureOutcome.rejected(
      RejectedReading(
        timestamp: DateTime.now(),
        sqi: sqi.combined,
        retryInstruction: sqi.retryInstruction,
        diagnostics: captureDiagnostics(window, sqi),
      ),
    );
  }
  final features =
      const FeatureExtractor().extract(window.ppg, window.sampleRateHz);
  if (features == null) {
    // A lit window with no beats means the pulse itself is missing
    // from the signal — light and finger are fine, so "press gently
    // on the lens" is the wrong advice. The usual cause is pressing
    // too hard (it squeezes the blood out of the fingertip) or the
    // flash not actually lighting the finger. Say that plainly
    // (phone bug, 2026-12-04 18:50 PKT: mean 62.8, contact 100,
    // periodicity 7%).
    final stats = ppgStats(window.ppg, window.sampleRateHz);
    final litNoPulse = stats.mean >= noLightMeanThreshold;
    return CaptureOutcome.rejected(
      RejectedReading(
        timestamp: DateTime.now(),
        sqi: sqi.combined,
        retryInstruction: litNoPulse
            ? 'No pulse visible even though light and finger are detected — press much more gently (hard pressure blocks blood flow) and make sure your fingertip covers the flash too, then try again.'
            : 'No clear pulse found — press your fingertip gently on the camera lens and try again.',
        diagnostics: captureDiagnostics(window, sqi),
      ),
    );
  }
  final base = const PopulationModel().estimate(features);
  final systolic = calibration.bias.correctSystolic(base.systolic);
  final diastolic = calibration.bias.correctDiastolic(base.diastolic);

  final drift = const DriftDetector().driftScore(calibration, features);
  final confidence = readingConfidence(
    sqi: sqi.combined,
    calibrationAgeDays: calibration.calibrationAgeDays(),
    calibrated: calibration.isCalibrated,
    driftPenalty: drift * 0.15,
  );

  return CaptureOutcome.reading(
    BpReading(
      timestamp: DateTime.now(),
      systolic: systolic,
      diastolic: diastolic,
      heartRate: features.heartRateBpm,
      confidence: confidence,
      sqi: sqi.combined,
      state: state,
      // -1 = never calibrated (UI shows "Not calibrated yet").
      calibrationAgeDays:
          calibration.isCalibrated ? calibration.calibrationAgeDays() : -1,
      lowConfidence: sqi.verdict == SqiVerdict.acceptedLow,
    ),
  );
}
