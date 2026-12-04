import 'package:bp_estimation/core/calibration.dart';
import 'package:bp_estimation/core/features.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

PpgFeatures _featuresAt({
  required double riseTime,
  required double hrvMs,
}) {
  final base = const FeatureExtractor().extract(
    cleanWindow().ppg,
    testSampleRateHz,
  )!;
  // Rebuild features with overridden shape stats for drift tests.
  return PpgFeatures(
    beats: base.beats,
    heartRateBpm: base.heartRateBpm,
    hrvSdnnMs: hrvMs,
    meanRiseTimeSeconds: riseTime,
    meanNotchDepth: base.meanNotchDepth,
    meanPulseWidthSeconds: base.meanPulseWidthSeconds,
    meanPeakAmplitude: base.meanPeakAmplitude,
  );
}

CalibrationState _calibratedState() {
  final features = const FeatureExtractor().extract(
    cleanWindow().ppg,
    testSampleRateHz,
  )!;
  var state = CalibrationState.empty();
  state = state.addPair(
    CalibrationPair(
      timestamp: DateTime.now().subtract(const Duration(days: 1)),
      cuffSystolic: 128,
      cuffDiastolic: 82,
      modelSystolic: 120,
      modelDiastolic: 78,
    ),
    features,
  );
  state = state.addPair(
    CalibrationPair(
      timestamp: DateTime.now(),
      cuffSystolic: 132,
      cuffDiastolic: 84,
      modelSystolic: 124,
      modelDiastolic: 80,
    ),
    features,
  );
  return state;
}

void main() {
  test('two pairs calibrate the state and fit the bias', () {
    final state = _calibratedState();
    expect(state.isCalibrated, isTrue);
    expect(state.pairs.length, 2);
    expect(state.calibrationAgeDays(), 0);
    expect(state.bias.pairCount, 2);
  });

  test('state survives a JSON round trip', () {
    final state = _calibratedState();
    final restored = CalibrationState.fromJson(state.toJson());
    expect(restored.isCalibrated, isTrue);
    expect(restored.pairs.length, 2);
    expect(restored.bias.sysSlope, state.bias.sysSlope);
    expect(restored.baselineRiseTimeSeconds,
        state.baselineRiseTimeSeconds);
  });

  test('drift is near zero at the calibration baseline', () {
    final state = _calibratedState();
    final features = const FeatureExtractor().extract(
      cleanWindow().ppg,
      testSampleRateHz,
    )!;
    final drift = const DriftDetector().driftScore(state, features);
    expect(drift, lessThan(0.2));
    expect(
      const DriftDetector().needsRecalibration(state, features),
      isFalse,
    );
  });

  test('a large rise-time shift counts as drift', () {
    final state = _calibratedState();
    final baseline = state.baselineRiseTimeSeconds!;
    final shifted = _featuresAt(
      riseTime: baseline * 1.6,
      hrvMs: state.baselineHrvMs ?? 40,
    );
    final drift = const DriftDetector().driftScore(state, shifted);
    expect(drift, greaterThanOrEqualTo(0.5));
  });

  test('uncalibrated state always needs recalibration', () {
    final features = const FeatureExtractor().extract(
      cleanWindow().ppg,
      testSampleRateHz,
    )!;
    expect(
      const DriftDetector()
          .needsRecalibration(CalibrationState.empty(), features),
      isTrue,
    );
  });

  test('calibration older than 21 days needs recalibration', () {
    final features = const FeatureExtractor().extract(
      cleanWindow().ppg,
      testSampleRateHz,
    )!;
    var state = CalibrationState.empty();
    state = state.addPair(
      CalibrationPair(
        timestamp: DateTime.now().subtract(const Duration(days: 30)),
        cuffSystolic: 128,
        cuffDiastolic: 82,
        modelSystolic: 120,
        modelDiastolic: 78,
      ),
      features,
    );
    state = state.addPair(
      CalibrationPair(
        timestamp: DateTime.now().subtract(const Duration(days: 30)),
        cuffSystolic: 132,
        cuffDiastolic: 84,
        modelSystolic: 124,
        modelDiastolic: 80,
      ),
      features,
    );
    expect(state.calibrationAgeDays(), greaterThanOrEqualTo(30));
    expect(
      const DriftDetector().needsRecalibration(state, features),
      isTrue,
    );
  });

  test('only the most recent 12 pairs are kept', () {
    final features = const FeatureExtractor().extract(
      cleanWindow().ppg,
      testSampleRateHz,
    )!;
    var state = CalibrationState.empty();
    for (var i = 0; i < 15; i++) {
      state = state.addPair(
        CalibrationPair(
          timestamp: DateTime.now(),
          cuffSystolic: 120 + i.toDouble(),
          cuffDiastolic: 80,
          modelSystolic: 118 + i.toDouble(),
          modelDiastolic: 78,
        ),
        features,
      );
    }
    expect(state.pairs.length, 12);
  });
}
