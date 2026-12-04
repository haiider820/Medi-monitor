// Regression tests for the phone bug of 2026-12-04: a real capture
// always ended in "No clear pulse found", while the synthetic
// waveform in the VM passed every time.
//
// A real camera-luminance trace is a huge DC level (~150) + a slow
// drift of several units (auto-exposure / breathing / hand movement)
// + a pulse of only ~1-2 units. The old extractor peak-found on the
// raw trace, so the drift set the threshold and real beats were
// never found. These tests build exactly that trace and require the
// pipeline to find the pulse in it.
import 'dart:math' as math;

import 'package:bp_estimation/core/calibration.dart';
import 'package:bp_estimation/core/features.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:bp_estimation/core/sqi.dart';
import 'package:bp_estimation/services/ppg_capture.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// A phone-like trace: synthetic pulse shape, scaled down to a
/// ~1–2 unit pulse on a DC of 150, plus a slow 0.1 Hz drift of
/// ±8 units (bigger than the pulse — this is what killed the old
/// code) and frame noise.
List<double> realisticPpg({double heartRateBpm = 72}) {
  final clean = SyntheticPpg.generate(
    heartRateBpm: heartRateBpm,
    sampleRateHz: testSampleRateHz,
    durationSeconds: 20,
    noise: 0.0,
  );
  final cleanMean =
      clean.reduce((a, b) => a + b) / clean.length;
  final random = math.Random(11);
  return List<double>.generate(clean.length, (i) {
    final t = i / testSampleRateHz;
    final pulse = (clean[i] - cleanMean) * 3.0;
    final drift = 8.0 * math.sin(2 * math.pi * 0.1 * t);
    final noise = (random.nextDouble() - 0.5) * 0.8;
    return 150.0 + drift + pulse + noise;
  });
}

CaptureWindow realisticWindow({double heartRateBpm = 72}) =>
    CaptureWindow(
      ppg: realisticPpg(heartRateBpm: heartRateBpm),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
    );

void main() {
  const extractor = FeatureExtractor();

  test('realistic phone trace (DC 150 + drift 8 + pulse ~2) yields ~72 bpm',
      () {
    final features =
        extractor.extract(realisticPpg(), testSampleRateHz);
    expect(features, isNotNull);
    expect(features!.heartRateBpm, closeTo(72, 4));
    expect(features.beatCount, greaterThanOrEqualTo(15));
  });

  test('realistic phone trace at 96 bpm yields ~96 bpm', () {
    final features = extractor.extract(
      realisticPpg(heartRateBpm: 96),
      testSampleRateHz,
    );
    expect(features, isNotNull);
    expect(features!.heartRateBpm, closeTo(96, 5));
  });

  test('realistic window passes SQI and produces a reading', () {
    final sqi = const SqiCalculator().compute(realisticWindow());
    expect(sqi.periodicity, greaterThan(0.3));
    expect(sqi.accepted, isTrue);
    final outcome = evaluateCaptureWindow(
      realisticWindow(),
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.heartRate, closeTo(72, 4));
  });

  test('saturated flat trace (luminance clipped at 255) yields no reading',
      () {
    final window = CaptureWindow(
      ppg: List.filled(600, 255.0),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isFalse);
    // …but the rejection now carries diagnostics, so the next phone
    // screenshot shows the flat trace instead of just "try again".
    expect(outcome.rejected!.diagnostics, isNotNull);
    expect(outcome.rejected!.diagnostics, contains('range 0.0'));
  });

  test('rejected realistic-noise window carries diagnostics', () {
    final random = math.Random(5);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (_) => 150 + random.nextDouble()),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isFalse);
    expect(outcome.rejected!.diagnostics, contains('frames 600'));
    expect(outcome.rejected!.diagnostics, contains('SQI'));
  });
}
