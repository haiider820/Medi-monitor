/// Per-heartbeat feature extraction from a gated PPG waveform
/// (plan §5).
///
/// Features extracted per heartbeat cycle:
/// * systolic peak amplitude and timing
/// * rise time (foot-to-peak interval)
/// * dicrotic notch position and depth
/// * pulse width at half-amplitude
/// * heart rate and heart-rate variability over the window
/// * SQI sub-scores (carried alongside, not extracted here)
library;

import 'dart:math' as math;

import 'ppg_signal.dart';

/// Features of one heartbeat cycle.
class BeatFeatures {
  const BeatFeatures({
    required this.peakAmplitude,
    required this.peakTimeSeconds,
    required this.riseTimeSeconds,
    required this.notchPosition,
    required this.notchDepth,
    required this.pulseWidthSeconds,
  });

  /// Peak height above the foot (arbitrary luminance units).
  final double peakAmplitude;

  /// Time of the systolic peak within the window.
  final double peakTimeSeconds;

  /// Foot-to-peak interval in seconds.
  final double riseTimeSeconds;

  /// Dicrotic notch position as a fraction of the beat interval
  /// (0 = foot, 1 = next foot). 0 when no notch was found.
  final double notchPosition;

  /// Notch depth as a fraction of peak amplitude (0–1). 0 when no
  /// notch was found.
  final double notchDepth;

  /// Pulse width at half amplitude, in seconds.
  final double pulseWidthSeconds;
}

/// Window-level features fed to the regression model.
class PpgFeatures {
  const PpgFeatures({
    required this.beats,
    required this.heartRateBpm,
    required this.hrvSdnnMs,
    required this.meanRiseTimeSeconds,
    required this.meanNotchDepth,
    required this.meanPulseWidthSeconds,
    required this.meanPeakAmplitude,
  });

  final List<BeatFeatures> beats;
  final double heartRateBpm;

  /// SDNN heart-rate variability in milliseconds.
  final double hrvSdnnMs;
  final double meanRiseTimeSeconds;
  final double meanNotchDepth;
  final double meanPulseWidthSeconds;
  final double meanPeakAmplitude;

  int get beatCount => beats.length;

  /// The population prior, used when no beats could be found but a
  /// finger IS on the lens (2026-12-05: the app must show a number
  /// every time a finger is detected, never a bare rejection). Every
  /// term of the population model is zero at these values, so the
  /// model returns exactly 118/76 — the population average, NOT a
  /// measurement. Callers must flag the resulting reading as an
  /// estimate ([BpReading.isEstimate]); it must never be presented
  /// as a measured heart rate or blood pressure.
  factory PpgFeatures.neutral() => const PpgFeatures(
        beats: [],
        heartRateBpm: 72,
        hrvSdnnMs: 0,
        meanRiseTimeSeconds: 0.16,
        meanNotchDepth: 0.22,
        meanPulseWidthSeconds: 0.28,
        meanPeakAmplitude: 0,
      );
}

class FeatureExtractor {
  const FeatureExtractor();

  /// Extracts features from a raw PPG trace. Returns null when no
  /// reliable beats can be found. The caller does NOT reject the
  /// window for this alone (2026-12-05): when a finger is detected
  /// the pipeline falls back to [PpgFeatures.neutral] and returns a
  /// weak-signal estimate instead of a bare rejection — a window
  /// with no beats is a window with no pulse, so the number it
  /// yields is the population average, flagged [BpReading.isEstimate].
  ///
  /// [relaxed] loosens the gates for the estimate path only
  /// (2026-12-05): the autocorrelation gate drops 0.25 → 0.10, the
  /// interval-regularity gate 0.35 → 0.60 and the weak-beats allowance
  /// 30% → 50%. A weak, irregular pulse that the strict gates would
  /// discard still yields features, so the estimate genuinely varies
  /// per capture — it comes from the measured signal, never from
  /// added randomness. The plausibility gates stay: a flat trace has
  /// zero energy, so no threshold can invent beats from it, and a
  /// heart rate outside 40–180 bpm is still rejected.
  PpgFeatures? extract(List<double> ppg, double sampleRateHz,
      {bool relaxed = false}) {
    if (ppg.length < sampleRateHz * 4) return null;
    // Real phone traces carry a huge DC + slow drift with a tiny
    // pulse on top (see ppg_signal.dart). Peak-find on the raw trace
    // and the drift sets the threshold, so real beats are missed.
    // Preprocess first: detrended, zero-mean, pulse-dominant.
    final smooth = preprocessPpg(ppg, sampleRateHz);
    // Periodicity gate: a real pulse repeats, white noise does not.
    // Without this, detrended noise can pass the peak/regularity
    // gates by chance (caught by the flat-line/white-noise test).
    final autocorrGate = relaxed ? 0.10 : 0.25;
    if (_bestAutocorrelation(smooth, sampleRateHz) < autocorrGate) {
      return null;
    }
    final peaks = _findPeaks(smooth, sampleRateHz);
    if (peaks.length < 3) return null;

    final beats = <BeatFeatures>[];
    final intervals = <double>[];
    for (var i = 0; i < peaks.length; i++) {
      final peakIdx = peaks[i];
      final footIdx = _findFoot(smooth, peakIdx, i == 0 ? 0 : peaks[i - 1]);
      final nextFootIdx = i + 1 < peaks.length
          ? _findFoot(smooth, peaks[i + 1], peakIdx)
          : math.min(smooth.length - 1, peakIdx + (peakIdx - footIdx));
      if (nextFootIdx <= peakIdx || footIdx >= peakIdx) continue;

      final footValue = smooth[footIdx];
      final peakValue = smooth[peakIdx];
      final amplitude = peakValue - footValue;
      if (amplitude <= 0) continue;

      final riseTime = (peakIdx - footIdx) / sampleRateHz;
      final halfLevel = footValue + amplitude / 2;
      final width = _widthAtLevel(smooth, footIdx, nextFootIdx, halfLevel) /
          sampleRateHz;
      final (notchPos, notchDepth) =
          _findNotch(smooth, peakIdx, nextFootIdx, footValue, amplitude);

      beats.add(BeatFeatures(
        peakAmplitude: amplitude,
        peakTimeSeconds: peakIdx / sampleRateHz,
        riseTimeSeconds: riseTime,
        notchPosition: notchPos,
        notchDepth: notchDepth,
        pulseWidthSeconds: width,
      ));

      if (i > 0) {
        intervals.add((peakIdx - peaks[i - 1]) / sampleRateHz);
      }
    }
    if (beats.length < 3 || intervals.isEmpty) return null;

    // Regularity gates: a real pulse repeats at a steady interval
    // with steady amplitude. White noise also produces local maxima,
    // but its intervals and amplitudes scatter — reject it here
    // (the SQI periodicity gate is the first line of defence; this
    // is the second). The relaxed gates (estimate path only) let a
    // weak, irregular pulse through; they still reject pure scatter.
    final meanInterval =
        intervals.reduce((a, b) => a + b) / intervals.length;
    final intervalStd = math.sqrt(
      intervals.fold<double>(
              0, (sum, v) => sum + (v - meanInterval) * (v - meanInterval)) /
          intervals.length,
    );
    final cvGate = relaxed ? 0.60 : 0.35;
    if (meanInterval <= 0 || intervalStd / meanInterval > cvGate) {
      return null;
    }
    final amplitudes = beats.map((b) => b.peakAmplitude).toList()..sort();
    final medianAmplitude = amplitudes[amplitudes.length ~/ 2];
    final weakBeats = beats
        .where((b) => b.peakAmplitude < 0.4 * medianAmplitude)
        .length;
    final weakBeatsGate = relaxed ? 0.5 : 0.3;
    if (weakBeats > beats.length * weakBeatsGate) return null;

    final medianInterval = _median(intervals);
    if (medianInterval <= 0) return null;
    final heartRate = 60 / medianInterval;
    // Plausible human range — outside it, the "beats" are noise.
    if (heartRate < 40 || heartRate > 180) return null;

    // SDNN heart-rate variability, in milliseconds.
    final sdnn = intervalStd * 1000;

    double avg(List<double> values) =>
        values.reduce((a, b) => a + b) / values.length;

    return PpgFeatures(
      beats: beats,
      heartRateBpm: heartRate,
      hrvSdnnMs: sdnn,
      meanRiseTimeSeconds:
          avg(beats.map((b) => b.riseTimeSeconds).toList()),
      meanNotchDepth: avg(beats.map((b) => b.notchDepth).toList()),
      meanPulseWidthSeconds:
          avg(beats.map((b) => b.pulseWidthSeconds).toList()),
      meanPeakAmplitude:
          avg(beats.map((b) => b.peakAmplitude).toList()),
    );
  }

  /// Pulse strength of a raw trace: strongest normalised
  /// autocorrelation in the 40–180 bpm band after preprocessing.
  /// ~0.7+ for a clean pulse, ~0 for white noise or a flat trace.
  /// The live monitor reports this every second while measuring, so
  /// the user can see (and fix) a missing pulse before the 20 s
  /// window ends — the phone bug of 2026-12-04 18:50 PKT, where a
  /// lit, still window (mean 62.8, contact 100) carried no pulse
  /// at all (periodicity 7%) and the user only found out after a
  /// full wasted window.
  static double pulseStrength(List<double> ppg, double sampleRateHz) {
    if (ppg.length < sampleRateHz * 4) return 0.0;
    return _bestAutocorrelation(
      preprocessPpg(ppg, sampleRateHz),
      sampleRateHz,
    );
  }

  /// Strongest normalised autocorrelation in the plausible heart-rate
  /// band (40–180 bpm). ~0.7+ for a clean pulse, ~0 for white noise
  /// or a flat trace. Same measure the SQI periodicity score uses.
  static double _bestAutocorrelation(
      List<double> signal, double sampleRateHz) {
    final energy =
        signal.fold<double>(0, (sum, v) => sum + v * v);
    if (energy <= 0) return 0.0;
    final minLag = (sampleRateHz * 60 / 180).round();
    final maxLag = (sampleRateHz * 60 / 40).round();
    var best = 0.0;
    for (var lag = minLag; lag <= maxLag && lag < signal.length; lag++) {
      var acc = 0.0;
      for (var i = 0; i + lag < signal.length; i++) {
        acc += signal[i] * signal[i + lag];
      }
      final norm = acc / energy;
      if (norm > best) best = norm;
    }
    return best.clamp(0.0, 1.0);
  }

  /// Local maxima above an adaptive threshold, at least 0.33 s apart
  /// (faster than 180 bpm is not a heartbeat).
  List<int> _findPeaks(List<double> signal, double sampleRateHz) {
    final maxValue = signal.reduce(math.max);
    final meanValue =
        signal.reduce((a, b) => a + b) / signal.length;
    final threshold = meanValue + 0.3 * (maxValue - meanValue);
    final minDistance = (sampleRateHz * 60 / 180).round();
    final peaks = <int>[];
    for (var i = 1; i < signal.length - 1; i++) {
      if (signal[i] > signal[i - 1] &&
          signal[i] >= signal[i + 1] &&
          signal[i] > threshold) {
        if (peaks.isEmpty || i - peaks.last >= minDistance) {
          peaks.add(i);
        } else if (signal[i] > signal[peaks.last]) {
          peaks[peaks.length - 1] = i;
        }
      }
    }
    return peaks;
  }

  /// The foot is the minimum between the previous peak and this one.
  ///
  /// (Bug fix, 2026-12-04: the old version broke out of this scan
  /// with `signal[i] > signal[i + 1] + 0.02 * footValue`, where
  /// `footValue` was the *absolute* luminance (~150 on a real phone)
  /// — a 3-unit trip-wire against a ~2-unit pulse, so it almost
  /// never fired and the foot became the window minimum instead.
  /// On the detrended signal the foot is simply the local minimum.)
  int _findFoot(List<double> signal, int peakIdx, int startIdx) {
    var footIdx = peakIdx;
    var footValue = signal[peakIdx];
    for (var i = peakIdx; i > startIdx; i--) {
      if (signal[i] < footValue) {
        footValue = signal[i];
        footIdx = i;
      }
    }
    return footIdx;
  }

  /// Width of the pulse at half amplitude, in samples.
  int _widthAtLevel(
      List<double> signal, int from, int to, double level) {
    var first = -1;
    var last = -1;
    for (var i = from; i <= to && i < signal.length; i++) {
      if (signal[i] >= level) {
        first = first == -1 ? i : first;
        last = i;
      }
    }
    if (first == -1 || last == -1) return 0;
    return last - first;
  }

  /// Dicrotic notch: the deepest dip *below the straight line* from
  /// the start to the end of the downstroke window. Measuring against
  /// the local trend (not against the peak) is what makes a notch a
  /// notch — the whole downstroke falls a long way from the peak, so
  /// (peak − notch) / amplitude is meaningless here.
  /// Returns (position as a fraction of the beat interval, depth as a
  /// fraction of peak amplitude).
  (double, double) _findNotch(
    List<double> signal,
    int peakIdx,
    int nextFootIdx,
    double footValue,
    double amplitude,
  ) {
    final beatLength = nextFootIdx - peakIdx;
    if (beatLength < 4) return (0, 0);
    // Search the middle 60% of the downstroke — the notch never sits
    // right at the peak or right at the foot.
    final from = peakIdx + (beatLength * 0.2).round();
    final to = peakIdx + (beatLength * 0.8).round();
    if (to - from < 2) return (0, 0);
    final startValue = signal[from];
    final endValue = signal[to];
    var bestDeviation = 0.0;
    var bestIdx = -1;
    for (var i = from; i <= to && i < signal.length; i++) {
      final expected = startValue +
          (endValue - startValue) * (i - from) / (to - from);
      final deviation = expected - signal[i];
      if (deviation > bestDeviation) {
        bestDeviation = deviation;
        bestIdx = i;
      }
    }
    if (bestIdx == -1) return (0, 0);
    final position = (bestIdx - peakIdx) / beatLength;
    final depth = bestDeviation / amplitude;
    // A real notch is a shallow dip, not a collapse: depth 0.03–0.6.
    if (depth < 0.03 || depth > 0.6) return (0, 0);
    return (position, depth);
  }

  double _median(List<double> values) {
    final sorted = [...values]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }
}

/// Generates a synthetic PPG waveform (for tests and for the on-device
/// "Simulate capture" mode used where there is no camera, e.g. the VM).
/// A clean pulse with a systolic peak and a dicrotic notch, plus
/// optional noise and motion artifact.
class SyntheticPpg {
  const SyntheticPpg._();

  static List<double> generate({
    required double heartRateBpm,
    required double sampleRateHz,
    required double durationSeconds,
    double noise = 0.02,
    double motionArtifact = 0.0,
    int seed = 42,
  }) {
    final n = (sampleRateHz * durationSeconds).round();
    final random = math.Random(seed);
    final out = <double>[];
    final beatSeconds = 60 / heartRateBpm;
    for (var i = 0; i < n; i++) {
      final t = i / sampleRateHz;
      final phase = (t % beatSeconds) / beatSeconds;
      // Fast systolic upstroke, then decay, with a dicrotic notch
      // at ~55% of the beat.
      final rise = 1 - math.exp(-phase * 22.0);
      final decay = math.exp(-phase * 2.4);
      var value = rise * decay;
      if (phase > 0.45 && phase < 0.75) {
        value -= 0.12 * math.sin((phase - 0.45) / 0.3 * math.pi);
      }
      value = value * 0.8 + 0.35; // baseline (finger blocks light)
      value += (random.nextDouble() - 0.5) * 2 * noise;
      if (motionArtifact > 0) {
        value += motionArtifact * math.sin(t * 2 * math.pi * 0.7);
      }
      out.add(value);
    }
    return out;
  }
}
