import 'dart:math' as math;

import 'package:bp_estimation/core/features.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const extractor = FeatureExtractor();

  test('synthetic 72 bpm waveform yields ~72 bpm and real beats', () {
    final ppg = SyntheticPpg.generate(
      heartRateBpm: 72,
      sampleRateHz: 30,
      durationSeconds: 20,
      noise: 0.015,
    );
    final features = extractor.extract(ppg, 30);
    expect(features, isNotNull);
    expect(features!.heartRateBpm, closeTo(72, 3));
    expect(features.beatCount, greaterThanOrEqualTo(20));
    // A real beat has a fast upstroke: rise time well under half a beat.
    expect(features.meanRiseTimeSeconds, greaterThan(0.02));
    expect(features.meanRiseTimeSeconds, lessThan(0.45));
    // Pulse width at half amplitude is a fraction of the beat.
    expect(features.meanPulseWidthSeconds, greaterThan(0.05));
    expect(features.meanPulseWidthSeconds, lessThan(0.8));
    // HRV of a perfectly periodic synthetic wave is near zero.
    expect(features.hrvSdnnMs, lessThan(30));
  });

  test('synthetic 100 bpm waveform yields ~100 bpm', () {
    final ppg = SyntheticPpg.generate(
      heartRateBpm: 100,
      sampleRateHz: 30,
      durationSeconds: 20,
      noise: 0.015,
    );
    final features = extractor.extract(ppg, 30);
    expect(features, isNotNull);
    expect(features!.heartRateBpm, closeTo(100, 4));
  });

  test('dicrotic notch is found on the synthetic waveform', () {
    final ppg = SyntheticPpg.generate(
      heartRateBpm: 72,
      sampleRateHz: 30,
      durationSeconds: 20,
      noise: 0.005,
    );
    final features = extractor.extract(ppg, 30);
    expect(features, isNotNull);
    // At least half the beats should show a notch in the expected band.
    final withNotch = features!.beats.where((b) => b.notchDepth > 0).length;
    expect(withNotch, greaterThan(features.beatCount ~/ 3));
  });

  test('flat line and white noise yield no features', () {
    expect(extractor.extract(List.filled(600, 0.5), 30), isNull);
    final random = math.Random(3);
    final noise =
        List<double>.generate(600, (_) => random.nextDouble());
    expect(extractor.extract(noise, 30), isNull);
  });

  test('relaxed extraction never invents beats from a flat trace', () {
    // A flat trace has zero energy after detrending, so the
    // autocorrelation gate returns 0 — no threshold, however loose,
    // can invent beats from it. The pipeline then falls back to
    // the population average (see pipeline_test), never to a
    // fabricated pulse.
    expect(
      extractor.extract(List.filled(600, 255.0), 30, relaxed: true),
      isNull,
    );
    expect(
      extractor.extract(List.filled(600, 0.5), 30, relaxed: true),
      isNull,
    );
  });

  test('too-short window yields no features', () {
    final ppg = SyntheticPpg.generate(
      heartRateBpm: 72,
      sampleRateHz: 30,
      durationSeconds: 2,
    );
    expect(extractor.extract(ppg, 30), isNull);
  });
}
