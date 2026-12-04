import 'dart:math' as math;

import 'package:bp_estimation/core/sqi.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  const calculator = SqiCalculator();

  test('clean window scores high and is accepted with high confidence', () {
    final result = calculator.compute(cleanWindow());
    expect(result.combined, greaterThanOrEqualTo(0.75));
    expect(result.verdict, SqiVerdict.acceptedHigh);
    expect(result.accepted, isTrue);
    expect(result.motion, greaterThan(0.9));
    expect(result.contact, greaterThan(0.9));
    expect(result.light, greaterThan(0.9));
    expect(result.periodicity, greaterThan(0.5));
  });

  test('motion-heavy window is rejected and carries a retry instruction',
      () {
    final result = calculator.compute(badWindow());
    expect(result.verdict, SqiVerdict.rejected);
    expect(result.accepted, isFalse);
    expect(result.combined, lessThan(0.5));
    expect(result.retryInstruction, isNotEmpty);
  });

  test('missing proximity/light sensors fall back to neutral 0.5', () {
    final window = CaptureWindow(
      ppg: cleanWindow().ppg,
      sampleRateHz: testSampleRateHz,
      sensorSamples: List.generate(
        400,
        (i) => const SensorSample(
          timestampMs: 0,
          accelX: 0,
          accelY: 0,
          accelZ: 9.81,
          gyroX: 0,
          gyroY: 0,
          gyroZ: 0,
          // lux and proximityCm left null — no such sensors.
        ),
      ),
    );
    final result = calculator.compute(window);
    expect(result.contact, 0.5);
    expect(result.light, 0.5);
    expect(result.missingSensors, containsAll(['proximity', 'ambient_light']));
    // Motion + periodicity still carry it above the reject line.
    expect(result.accepted, isTrue);
  });

  test('white noise has near-zero periodicity', () {
    final random = math.Random(1);
    final ppg =
        List<double>.generate(600, (_) => random.nextDouble());
    final window = CaptureWindow(
      ppg: ppg,
      sampleRateHz: testSampleRateHz,
      sensorSamples: cleanWindow().sensorSamples,
    );
    final result = calculator.compute(window);
    expect(result.periodicity, lessThan(0.3));
  });

  test('gate boundaries: 0.75 accepted-high, 0.5 accepted-low', () {
    // The verdicts are derived from the combined score; check the
    // thresholds hold by construction on crafted windows.
    final high = calculator.compute(cleanWindow());
    expect(high.verdict, SqiVerdict.acceptedHigh);
    // A window with strong (but not extreme) motion only should land
    // in the low-confidence band, not rejected outright.
    final mid = CaptureWindow(
      ppg: cleanWindow().ppg,
      sampleRateHz: testSampleRateHz,
      sensorSamples: List.generate(
        400,
        (i) => SensorSample(
          timestampMs: i * 50,
          accelX: 0.0,
          accelY: 0.0,
          accelZ: 9.81 + ((i % 2 == 0) ? 1.0 : -1.0),
          gyroX: (i % 2 == 0) ? 1.0 : 0.0,
          gyroY: 0.0,
          gyroZ: 0.0,
          lux: 120.0,
          proximityCm: 0.0,
        ),
      ),
    );
    final midResult = calculator.compute(mid);
    expect(midResult.combined, lessThan(0.75));
    expect(midResult.combined, greaterThanOrEqualTo(0.5));
    expect(midResult.verdict, SqiVerdict.acceptedLow);
  });
}
