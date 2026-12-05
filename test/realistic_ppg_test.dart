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
import 'package:bp_estimation/core/ppg_signal.dart';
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
      // A real fingertip backlit by the flash: red (~190).
      redness: 190.0,
    );

/// Gaussian white noise (Box-Muller, fixed seed → deterministic).
List<double> gaussianNoise(double std, int seed) {
  final random = math.Random(seed);
  return List<double>.generate(600, (_) {
    final u1 = 1.0 - random.nextDouble();
    final u2 = random.nextDouble();
    return std * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  });
}

/// Pulse component scaled to a [peakAmp] peak amplitude (units of
/// luminance), at [heartRateBpm].
List<double> pulseComponent(double peakAmp, {double heartRateBpm = 72}) {
  final clean = SyntheticPpg.generate(
    heartRateBpm: heartRateBpm,
    sampleRateHz: testSampleRateHz,
    durationSeconds: 20,
    noise: 0.0,
  );
  final mean = clean.reduce((a, b) => a + b) / clean.length;
  return clean.map((v) => (v - mean) * (peakAmp / 0.4)).toList();
}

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

  test('saturated flat trace (luminance clipped at 255) yields a weak-signal estimate',
      () {
    final window = CaptureWindow(
      ppg: List.filled(600, 255.0),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    // Finger on the lens, no pulse: a weak-signal estimate, not a
    // rejection (2026-12-05). The flat trace is still diagnosable
    // from the numbers, via captureDiagnostics directly.
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
    final sqi = const SqiCalculator().compute(window);
    expect(captureDiagnostics(window, sqi), contains('range 0.0'));
  });

  test('bright real-scale window scores contact high despite far proximity',
      () {
    // The phone bug of 2026-12-04: proximity is on the FRONT, so it
    // reads far (5 cm) while a finger is on the REAR camera. Contact
    // must come from the lit trace, not from proximity.
    final window = CaptureWindow(
      ppg: realisticPpg(),
      sampleRateHz: testSampleRateHz,
      redness: 190.0,
      sensorSamples: List<SensorSample>.generate(
        400,
        (i) => SensorSample(
          timestampMs: i * 50,
          accelX: 0.0,
          accelY: 0.0,
          accelZ: 9.81,
          gyroX: 0.0,
          gyroY: 0.0,
          gyroZ: 0.0,
          lux: 120.0,
          proximityCm: 5.0, // front sensor: far, finger is on the back
        ),
      ),
    );
    final sqi = const SqiCalculator().compute(window);
    expect(sqi.contact, greaterThanOrEqualTo(0.9));
    expect(sqi.accepted, isTrue);
  });

  test('dark real-scale window is a no-light window', () {
    // Exactly the phone screenshot of 2026-12-04 17:40 PKT:
    // mean 1.8, range 0.2, std 0.1, 600 frames at 30 fps.
    final window = CaptureWindow(
      ppg: List<double>.generate(
        600,
        (i) => 1.8 + (i % 2 == 0 ? 0.1 : -0.1),
      ),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
    );
    expect(isNoLightWindow(window), isTrue);
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isFalse);
    expect(outcome.rejected!.diagnostics, contains('mean 1.8'));
  });

  test('bright real-scale window is not a no-light window', () {
    expect(isNoLightWindow(realisticWindow()), isFalse);
  });

  test('luminance state classifies dark / saturated / flat / ok', () {
    expect(luminanceState(1.8, 0.2), LuminanceState.noLight);
    expect(luminanceState(252.0, 1.0), LuminanceState.saturated);
    expect(luminanceState(150.0, 0.2), LuminanceState.flat);
    expect(luminanceState(150.0, 2.0), LuminanceState.ok);
  });

  test('weak-signal estimate still carries diagnostics', () {
    final random = math.Random(5);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (_) => 150 + random.nextDouble()),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
    final sqi = const SqiCalculator().compute(window);
    expect(captureDiagnostics(window, sqi), contains('frames 600'));
    expect(captureDiagnostics(window, sqi), contains('SQI'));
  });

  test('Haider 2026-12-04 18:50 screenshot: noise-only at DC 62.8 scores ~7% periodicity and yields a weak-signal estimate',
      () {
    // Exact screenshot stats: frames 602, mean 62.8, range 8.9,
    // std 1.5, SQI periodicity 7%. Pure white noise reproduces
    // them — a lit, still window carrying no pulse at all.
    final noise = gaussianNoise(1.5, 5);
    final ppg = List<double>.generate(600, (i) => 62.8 + noise[i]);
    final stats = ppgStats(ppg, testSampleRateHz);
    expect(stats.mean, closeTo(62.8, 0.5));
    expect(stats.range, closeTo(8.9, 1.5));
    expect(stats.std, closeTo(1.5, 0.3));
    final window = CaptureWindow(
      ppg: ppg,
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final sqi = const SqiCalculator().compute(window);
    expect(sqi.periodicity, lessThan(0.15));
    expect(extractor.extract(ppg, testSampleRateHz), isNull);
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    // Finger on the lens, no pulse: a weak-signal estimate, not a
    // rejection (2026-12-05). The number is the population average,
    // capped at low confidence.
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
    expect(outcome.reading!.lowConfidence, isTrue);
    expect(outcome.reading!.confidence, lessThanOrEqualTo(0.30));
    expect(outcome.reading!.systolic, closeTo(118, 0.5));
    expect(outcome.reading!.diastolic, closeTo(76, 0.5));
  });

  test('exposure-step trace buries a real pulse (periodicity < 0.25, no reading)',
      () {
    // Camera hunting exposure in steps: baseline jumps of several
    // units at irregular times. The steps are aperiodic, so the
    // autocorrelation collapses even though a 72 bpm pulse is in
    // the trace — this is what the torch re-assert re-lock fixes
    // at the source (see ppg_capture.dart).
    final pulse = pulseComponent(1.0);
    final noise = gaussianNoise(0.5, 2);
    final ppg = List<double>.generate(600, (i) {
      final step = i < 200 ? 0.0 : (i < 350 ? 4.0 : (i < 500 ? -3.0 : 2.0));
      return 62.8 + step + pulse[i] + noise[i];
    });
    final sqi = const SqiCalculator().compute(CaptureWindow(
      ppg: ppg,
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    ));
    expect(sqi.periodicity, lessThan(0.25));
    expect(extractor.extract(ppg, testSampleRateHz), isNull);
  });

  test('steps plus weak pulse yields no reading', () {
    final pulse = pulseComponent(0.5);
    final noise = gaussianNoise(0.5, 7);
    final ppg = List<double>.generate(600, (i) {
      final step = i < 200 ? 0.0 : (i < 350 ? 4.0 : (i < 500 ? -3.0 : 2.0));
      return 62.8 + step + pulse[i] + noise[i];
    });
    expect(extractor.extract(ppg, testSampleRateHz), isNull);
  });

  test('weak pulse 0.5 on noise 1.0 still yields a reading (gate is not too tight)',
      () {
    final pulse = pulseComponent(0.5);
    final noise = gaussianNoise(1.0, 3);
    final ppg =
        List<double>.generate(600, (i) => 62.8 + pulse[i] + noise[i]);
    final features = extractor.extract(ppg, testSampleRateHz);
    expect(features, isNotNull);
    expect(features!.heartRateBpm, closeTo(72, 6));
  });

  test('pulseStrength: clean pulse high, noise-only low', () {
    expect(
      FeatureExtractor.pulseStrength(realisticPpg(), testSampleRateHz),
      greaterThan(0.5),
    );
    final noise = gaussianNoise(1.5, 5);
    final noisy =
        List<double>.generate(600, (i) => 62.8 + noise[i]);
    expect(
      FeatureExtractor.pulseStrength(noisy, testSampleRateHz),
      lessThan(0.15),
    );
  });

  test('lit no-pulse window yields a weak-signal estimate, not a rejection',
      () {
    final noise = gaussianNoise(1.5, 5);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (i) => 62.8 + noise[i]),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    // Finger on the lens, no pulse: the number is the population
    // average, flagged as a weak-signal estimate (2026-12-05).
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
  });

  test('fingerPresent: lit AND red means present; TV is lit but not red',
      () {
    // A real fingertip backlit by the flash: lit + red.
    expect(fingerPresent(62.8, 190.0), isTrue);
    expect(fingerPresent(252.0, 190.0), isTrue);
    expect(fingerPresent(10.0, 190.0), isTrue);
    // Dark: no light, no finger — whatever the colour.
    expect(fingerPresent(1.8, 190.0), isFalse);
    expect(fingerPresent(9.9, 190.0), isFalse);
    // Haider 2026-12-04 19:44: camera pointed at the TV — lit
    // (mean ~100) but neutral colour (~128). The mean-only badge
    // said "Finger detected"; with redness it must not.
    expect(fingerPresent(99.6, 128.0), isFalse);
    expect(fingerPresent(150.0, 135.0), isFalse);
    expect(fingerPresent(150.0, 150.0), isTrue);
    // 2026-12-05 calibration (trace #2): Haider's fingertip scores
    // ~160, so the threshold moved 150 -> 145.
    expect(fingerPresent(134.8, 159.5), isTrue); // trace #2 numbers
    expect(fingerPresent(150.0, 145.0), isTrue);
    expect(fingerPresent(150.0, 140.0), isFalse); // warm light
  });

  test('liveLightStats reads the recent frames, not the whole trace', () {
    // 240 neutral frames (finger not yet placed) + 60 red finger
    // frames: the whole-trace mean is still neutral, but the badge
    // must already say finger — it answers "is the finger on NOW".
    final trace = <double>[
      ...List<double>.filled(240, 100.0),
      ...List<double>.filled(60, 160.0),
    ];
    final rednessTrace = <double>[
      ...List<double>.filled(240, 128.0),
      ...List<double>.filled(60, 190.0),
    ];
    final stats = liveLightStats(trace, rednessTrace);
    expect(stats.mean, closeTo(160.0, 0.01));
    expect(stats.redness, closeTo(190.0, 0.01));
    expect(fingerPresent(stats.mean, stats.redness), isTrue);
    // And the reverse: finger lifted 60 frames ago -> the badge
    // flips back within ~3 s.
    final lifted = liveLightStats(
      <double>[
        ...List<double>.filled(240, 160.0),
        ...List<double>.filled(60, 100.0),
      ],
      <double>[
        ...List<double>.filled(240, 190.0),
        ...List<double>.filled(60, 128.0),
      ],
    );
    expect(fingerPresent(lifted.mean, lifted.redness), isFalse);
    // Empty trace: no light, neutral colour.
    final empty = liveLightStats([], []);
    expect(empty.mean, 0.0);
    expect(empty.redness, neutralRedness);
  });

  test('Haider 2026-12-04 19:44 TV window: lit but not red scores contact low',
      () {
    // His trace: mean 99.6, range 20.2, SQI contact 1.00 — but
    // pointed at the TV, the "finger" was a bright screen. With
    // redness the window must score contact ~0, not 1.0.
    final noise = gaussianNoise(4.0, 11);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (i) => 99.6 + noise[i]),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 128.0,
    );
    final sqi = const SqiCalculator().compute(window);
    expect(sqi.contact, lessThanOrEqualTo(0.15));
    expect(fingerPresent(99.6, window.redness), isFalse);
  });

  test('Haider 2026-12-04 19:19 straight line: lit flat trace is a present finger, yields a weak-signal estimate',
      () {
    // His words: "Pulse nhi aati jab press kr k rakhu to / Straight
    // line". A hard-pressed finger is ON the lens but gives a flat
    // trace — the old code scored contact 0.3 and the badge said
    // "No finger detected". Contact must say present (0.6); the
    // missing pulse is periodicity's job, and the outcome is now a
    // weak-signal estimate (2026-12-05), not a rejection.
    //
    // NOTE: the trace is white noise around the DC, NOT an
    // alternating +/- pattern — a perfectly alternating signal is
    // a 15 Hz square wave whose even-lag autocorrelation is ~1,
    // so it scores fake periodicity 0.77; real sensor noise is
    // white and scores ~0.08.
    final noise = gaussianNoise(0.05, 7);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (i) => 62.8 + noise[i]),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final sqi = const SqiCalculator().compute(window);
    expect(sqi.contact, greaterThanOrEqualTo(0.6));
    expect(sqi.periodicity, lessThan(0.15));
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
  });

  test('saturated flat trace scores contact as present, yields a weak-signal estimate',
      () {
    final noise = gaussianNoise(0.05, 7);
    final window = CaptureWindow(
      ppg: List<double>.generate(600, (i) => 252.0 + noise[i]),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 190.0,
    );
    final sqi = const SqiCalculator().compute(window);
    expect(sqi.contact, greaterThanOrEqualTo(0.5));
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.isEstimate, isTrue);
  });
}
