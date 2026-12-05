import 'package:bp_estimation/core/features.dart';
import 'package:bp_estimation/core/model.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test('population model output stays in plausible BP range', () {
    final features = const FeatureExtractor().extract(
      cleanWindow().ppg,
      testSampleRateHz,
    );
    expect(features, isNotNull);
    final estimate = const PopulationModel().estimate(features!);
    expect(estimate.systolic, greaterThanOrEqualTo(85));
    expect(estimate.systolic, lessThanOrEqualTo(190));
    expect(estimate.diastolic, greaterThanOrEqualTo(50));
    expect(estimate.diastolic, lessThanOrEqualTo(120));
    expect(estimate.systolic, greaterThan(estimate.diastolic));
  });

  test('bias layer is identity with fewer than 2 pairs', () {
    final bias = BiasLayer.fit([]);
    expect(bias.isCalibrated, isFalse);
    expect(bias.correctSystolic(120), 120);
    expect(bias.correctDiastolic(80), 80);

    final one = BiasLayer.fit([
      CalibrationPair(
        timestamp: _t0,
        cuffSystolic: 130,
        cuffDiastolic: 85,
        modelSystolic: 120,
        modelDiastolic: 80,
      ),
    ]);
    expect(one.isCalibrated, isFalse);
  });

  test('bias fit recovers a constant offset from pairs', () {
    // Cuff reads exactly 10 higher than the model, every time.
    final pairs = [
      for (final m in [110.0, 120.0, 130.0])
        CalibrationPair(
          timestamp: _t0,
          cuffSystolic: m + 10,
          cuffDiastolic: m * 0.6 + 10,
          modelSystolic: m,
          modelDiastolic: m * 0.6,
        ),
    ];
    final bias = BiasLayer.fit(pairs);
    expect(bias.isCalibrated, isTrue);
    expect(bias.correctSystolic(125), closeTo(135, 0.5));
    expect(bias.correctDiastolic(75), closeTo(85, 0.5));
  });

  test('bias fit recovers a slope from pairs', () {
    // Cuff = 0.9 * model + 15.
    final pairs = [
      for (final m in [100.0, 120.0, 140.0, 160.0])
        CalibrationPair(
          timestamp: _t0,
          cuffSystolic: 0.9 * m + 15,
          cuffDiastolic: 0.9 * m * 0.6 + 15,
          modelSystolic: m,
          modelDiastolic: m * 0.6,
        ),
    ];
    final bias = BiasLayer.fit(pairs);
    expect(bias.sysSlope, closeTo(0.9, 0.05));
    expect(bias.sysOffset, closeTo(15, 1.0));
    expect(bias.correctSystolic(130), closeTo(132, 1.5));
  });

  test('bias layer survives a JSON round trip', () {
    final bias = BiasLayer.fit([
      CalibrationPair(
        timestamp: _t0,
        cuffSystolic: 135,
        cuffDiastolic: 88,
        modelSystolic: 125,
        modelDiastolic: 80,
      ),
      CalibrationPair(
        timestamp: _t0,
        cuffSystolic: 142,
        cuffDiastolic: 90,
        modelSystolic: 132,
        modelDiastolic: 84,
      ),
    ]);
    final restored = BiasLayer.fromJson(bias.toJson());
    expect(restored.sysSlope, bias.sysSlope);
    expect(restored.sysOffset, bias.sysOffset);
    expect(restored.pairCount, 2);
  });

  test('neutral features give exactly the population average 118/76', () {
    // The fallback used when a finger is detected but no beats are
    // found: every model term is zero at the neutral values, so the
    // estimate is the population average — not a measurement.
    final estimate = const PopulationModel().estimate(PpgFeatures.neutral());
    expect(estimate.systolic, 118.0);
    expect(estimate.diastolic, 76.0);
    expect(PpgFeatures.neutral().beatCount, 0);
    expect(PpgFeatures.neutral().heartRateBpm, 72.0);
  });

  test('confidence is capped when never calibrated', () {
    final confidence = readingConfidence(
      sqi: 0.95,
      calibrationAgeDays: -1,
      calibrated: false,
    );
    expect(confidence, lessThanOrEqualTo(0.55));
  });

  test('confidence drops as calibration ages', () {
    final fresh = readingConfidence(
      sqi: 0.9,
      calibrationAgeDays: 2,
      calibrated: true,
    );
    final stale = readingConfidence(
      sqi: 0.9,
      calibrationAgeDays: 20,
      calibrated: true,
    );
    expect(stale, lessThan(fresh));
  });
}

final _t0 = DateTime(2026, 12, 4);
