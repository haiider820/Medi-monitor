import 'dart:math' as math;

import 'package:bp_estimation/core/calibration.dart';
import 'package:bp_estimation/core/features.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:bp_estimation/core/sqi.dart';
import 'package:bp_estimation/services/ppg_capture.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test('clean window produces a reading with the full output contract',
      () {
    final outcome = evaluateCaptureWindow(
      cleanWindow(),
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isTrue);
    final reading = outcome.reading!;
    expect(reading.systolic, greaterThan(reading.diastolic));
    expect(reading.heartRate, closeTo(72, 3));
    expect(reading.sqi, greaterThanOrEqualTo(0.75));
    expect(reading.lowConfidence, isFalse);
    expect(reading.isEstimate, isFalse);
    // Output contract (plan §5) — every field present.
    final contract = reading.toContract();
    expect(contract.keys.toSet(), {
      'systolic',
      'diastolic',
      'confidence',
      'sqi',
      'state',
      'calibration_age_days',
    });
    expect(contract['state'], 'resting');
    expect(contract['calibration_age_days'], -1); // never calibrated
    // Uncalibrated readings are confidence-capped.
    expect(reading.confidence, lessThanOrEqualTo(0.55));
  });

  test('no-finger window is rejected and returns NO number', () {
    final outcome = evaluateCaptureWindow(
      badWindow(),
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isFalse);
    expect(outcome.reading, isNull);
    expect(outcome.rejected, isNotNull);
    expect(outcome.rejected!.retryInstruction, isNotEmpty);
    expect(outcome.rejected!.retryInstruction, contains('Finger not detected'));
  });

  test('finger window with no pulse returns a weak-signal estimate, not a rejection',
      () {
    // A lit, still, finger-detected window carrying no pulse at all
    // (trace #2, 2026-12-05): the number is the population average,
    // flagged as an estimate, capped at low confidence. White noise,
    // not an alternating pattern — a perfectly alternating signal
    // is a 15 Hz square wave whose even-lag autocorrelation is ~1
    // and would fake a pulse.
    final random = math.Random(5);
    final window = CaptureWindow(
      ppg: List<double>.generate(
        600,
        (_) => 62.8 + (random.nextDouble() - 0.5) * 3.0,
      ),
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
    final reading = outcome.reading!;
    expect(reading.isEstimate, isTrue);
    expect(reading.lowConfidence, isTrue);
    expect(reading.confidence, lessThanOrEqualTo(0.30));
    // Population average before calibration (neutral features).
    expect(reading.systolic, closeTo(118, 0.5));
    expect(reading.diastolic, closeTo(76, 0.5));
    // No beats were measured: the heart rate is the neutral prior,
    // and the UI shows a dash for it, never this number.
    expect(reading.heartRate, closeTo(72, 0.5));
    // The estimate survives a JSON round trip with its flag intact.
    final restored = BpReading.fromJson(reading.toJson());
    expect(restored.isEstimate, isTrue);
  });

  test('TV window (lit, not red) returns NO number', () {
    final random = math.Random(11);
    final window = CaptureWindow(
      ppg: List<double>.generate(
        600,
        (_) => 99.6 + (random.nextDouble() - 0.5) * 8.0,
      ),
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
      redness: 128.0,
    );
    final outcome = evaluateCaptureWindow(
      window,
      ActivityState.resting,
      CalibrationState.empty(),
    );
    expect(outcome.isReading, isFalse);
    expect(outcome.rejected!.retryInstruction, contains('Finger not detected'));
  });

  test('calibrated reading carries calibration age and higher confidence',
      () {
    final features = cleanWindow();
    final state = CalibrationState.empty();
    // Calibrate with two pairs whose cuff values match the model, so
    // the bias layer is ~identity and the reading stays plausible.
    final base = evaluateCaptureWindow(
      features,
      ActivityState.resting,
      state,
    ).reading!;
    final extracted = const FeatureExtractor()
        .extract(features.ppg, features.sampleRateHz)!;
    final calibrated = state
        .addPair(
          CalibrationPair(
            timestamp: DateTime.now(),
            cuffSystolic: base.systolic,
            cuffDiastolic: base.diastolic,
            modelSystolic: base.systolic,
            modelDiastolic: base.diastolic,
          ),
          extracted,
        )
        .addPair(
          CalibrationPair(
            timestamp: DateTime.now(),
            cuffSystolic: base.systolic + 2,
            cuffDiastolic: base.diastolic + 1,
            modelSystolic: base.systolic + 2,
            modelDiastolic: base.diastolic + 1,
          ),
          extracted,
        );
    final outcome = evaluateCaptureWindow(
      cleanWindow(),
      ActivityState.resting,
      calibrated,
    );
    expect(outcome.isReading, isTrue);
    expect(outcome.reading!.calibrationAgeDays, 0);
    expect(outcome.reading!.confidence, greaterThan(0.55));
  });
}
