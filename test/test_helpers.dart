/// Shared builders for the pipeline tests: synthetic PPG windows
/// with matching sensor samples.
library;

import 'dart:math' as math;

import 'package:bp_estimation/core/features.dart';
import 'package:bp_estimation/core/sqi.dart';

const testSampleRateHz = 30.0;

/// A clean 20 s window: steady 72 bpm pulse, phone still on a table,
/// finger on the lens, steady light.
CaptureWindow cleanWindow({double heartRateBpm = 72}) {
  final ppg = SyntheticPpg.generate(
    heartRateBpm: heartRateBpm,
    sampleRateHz: testSampleRateHz,
    durationSeconds: 20,
    noise: 0.015,
  );
  final sensors = List<SensorSample>.generate(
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
      proximityCm: 0.0,
    ),
  );
  return CaptureWindow(
    ppg: ppg,
    sampleRateHz: testSampleRateHz,
    sensorSamples: sensors,
    // A finger on the lens, backlit by the flash: red (~190).
    redness: 190.0,
  );
}

/// A bad window: heavy motion, flickering light, finger lifting off.
CaptureWindow badWindow() {
  final random = math.Random(7);
  final ppg = SyntheticPpg.generate(
    heartRateBpm: 72,
    sampleRateHz: testSampleRateHz,
    durationSeconds: 20,
    noise: 0.25,
    motionArtifact: 0.4,
  );
  final sensors = List<SensorSample>.generate(
    400,
    (i) => SensorSample(
      timestampMs: i * 50,
      accelX: (random.nextDouble() - 0.5) * 4,
      accelY: (random.nextDouble() - 0.5) * 4,
      accelZ: 9.81 + (random.nextDouble() - 0.5) * 4,
      gyroX: (random.nextDouble() - 0.5) * 2,
      gyroY: (random.nextDouble() - 0.5) * 2,
      gyroZ: (random.nextDouble() - 0.5) * 2,
      lux: 40 + random.nextDouble() * 160,
      proximityCm: random.nextBool() ? 0.0 : 5.0,
    ),
  );
  return CaptureWindow(
    ppg: ppg,
    sampleRateHz: testSampleRateHz,
    sensorSamples: sensors,
  );
}
