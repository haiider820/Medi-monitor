/// Real-phone PPG preprocessing + signal diagnostics.
///
/// Why this file exists (phone bug, 2026-12-04):
/// the first phone test always ended in "No clear pulse found", even
/// though the user followed every instruction. The screenshot's exact
/// message is the one returned when [FeatureExtractor] finds no beats
/// — SQI had *passed*, so the failure was in peak finding, not in the
/// SQI gate.
///
/// The synthetic waveform the VM tests used is a clean 0.35–1.15
/// signal with a ~0.8 pulse amplitude and almost no drift. A real
/// camera-luminance trace is the opposite: a huge DC level (~150),
/// a slow drift of several units from auto-exposure / breathing /
/// hand movement, and a pulse of only ~1–2 units riding on top.
/// The old extractor ran peak finding on that raw trace, so its
/// threshold (`mean + 0.3 * (max - mean)`) was set by the drift, not
/// by the pulse — real peaks sat below it and were never found.
///
/// Fix: run the trace through a proper band-pass before peak finding
/// (see [preprocessPpg]). A moving-average detrend was tried first
/// and rejected: a 1-second window distorts the beat shape (the
/// dicrotic notch vanished in tests) and a 3-second window leaves
/// too much 0.1 Hz drift behind, so peaks in the drift troughs fall
/// below a global threshold. The Butterworth filter below separates
/// 0.1 Hz drift from a 1–3 Hz pulse cleanly and, run forward +
/// backward (zero phase), does not shift beat timing.
library;

import 'dart:math' as math;

/// Detrend + smooth a raw PPG trace.
///
/// * High-pass: 2nd-order Butterworth, 0.5 Hz cutoff, applied
///   forward and backward (zero-phase filtfilt) with reflect padding,
///   so drift below ~0.3 Hz is removed while the 1–3 Hz pulse —
///   including the dicrotic notch — passes almost intact and beat
///   timing is not shifted.
/// * Low-pass: 5-sample moving average, removes frame-to-frame noise.
/// * Returns a zero-mean signal where the pulse is the dominant
///   variation. A flat / saturated input (all samples equal, e.g.
///   luminance clipped at 255) comes back as (near-)zero throughout.
List<double> preprocessPpg(List<double> ppg, double sampleRateHz) {
  if (ppg.isEmpty) return const [];
  final mean = ppg.reduce((a, b) => a + b) / ppg.length;
  final demeaned = ppg.map((v) => v - mean).toList();
  final highPassed = _butterworthHighPassFiltfilt(
    demeaned,
    sampleRateHz,
    0.5,
  );
  // 5-sample moving average (low-pass, removes frame-to-frame noise).
  const shortWindow = 5;
  final half = shortWindow ~/ 2;
  return List<double>.generate(highPassed.length, (i) {
    var sum = 0.0;
    var count = 0;
    for (var j = i - half; j <= i + half; j++) {
      if (j >= 0 && j < highPassed.length) {
        sum += highPassed[j];
        count++;
      }
    }
    return count == 0 ? 0.0 : sum / count;
  });
}

/// 2nd-order Butterworth high-pass (RBJ biquad), run forward then
/// backward over a reflect-padded copy so the result is zero-phase.
/// Padding keeps the filter transient out of the real window.
List<double> _butterworthHighPassFiltfilt(
  List<double> input,
  double sampleRateHz,
  double cutoffHz,
) {
  final w0 = 2 * math.pi * cutoffHz / sampleRateHz;
  final alpha = math.sin(w0) / (2 * 0.7071);
  final cosW = math.cos(w0);
  final a0 = 1 + alpha;
  var b0 = (1 + cosW) / 2 / a0;
  var b1 = -(1 + cosW) / a0;
  var b2 = (1 + cosW) / 2 / a0;
  final a1 = -2 * cosW / a0;
  final a2 = (1 - alpha) / a0;

  List<double> run(List<double> values) {
    final out = List<double>.filled(values.length, 0);
    var x1 = 0.0;
    var x2 = 0.0;
    var y1 = 0.0;
    var y2 = 0.0;
    for (var i = 0; i < values.length; i++) {
      final y = b0 * values[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      out[i] = y;
      x2 = x1;
      x1 = values[i];
      y2 = y1;
      y1 = y;
    }
    return out;
  }

  final pad = sampleRateHz.round().clamp(5, 120);
  final padded = <double>[];
  for (var i = pad; i >= 1; i--) {
    final idx = i.clamp(0, input.length - 1);
    padded.add(2 * input[0] - input[idx]);
  }
  padded.addAll(input);
  for (var i = 1; i <= pad; i++) {
    final idx = (input.length - 1 - i).clamp(0, input.length - 1);
    padded.add(2 * input.last - input[idx]);
  }
  final forward = run(padded);
  final backward = run(forward.reversed.toList()).reversed.toList();
  return backward.sublist(pad, pad + input.length);
}

/// What the raw signal level says about finger / torch placement.
/// Shared by the SQI contact score and by the live monitor on the
/// capture screen, so the two never disagree about the same trace.
/// The signal is the red-channel mean (0–255 scale, same thresholds
/// the old luminance mean used).
///
/// * [noLight] — mean < 10: the camera sees darkness. Torch off, or
///   finger not over the flash, or the lens is covered with no light
///   behind it. No pulse can be in this trace (the phone bug of
///   2026-12-04: mean 1.8, range 0.2).
/// * [saturated] — mean >= 250: luminance clipped at the top; the
///   pulse is flattened by clipping.
/// * [flat] — light is present but the trace barely moves (range
///   < 0.5): finger may be on the lens but pressing too hard, or the
///   signal is not varying.
/// * [ok] — light present and the trace moves.
enum LuminanceState { noLight, saturated, flat, ok }

/// Mean luminance below this is darkness, not a finger on a lit lens.
const noLightMeanThreshold = 10.0;

/// Mean luminance at/above this is clipped.
const saturatedMeanThreshold = 250.0;

LuminanceState luminanceState(double mean, double range) {
  if (mean < noLightMeanThreshold) return LuminanceState.noLight;
  if (mean >= saturatedMeanThreshold) return LuminanceState.saturated;
  if (range < 0.5) return LuminanceState.flat;
  return LuminanceState.ok;
}

/// Whether a fingertip is on the lens, from light AND colour.
/// The torch is on during a measurement, so a fingertip covering
/// the lens transmits red light: the YUV V (Cr) plane of a finger
/// frame sits at ~180–220, while a neutral scene (a TV screen, a
/// bright wall, daylight) sits at ~128. Light alone cannot tell
/// them apart — the phone bug of 2026-12-04 19:44 PKT: Haider
/// pointed the camera at the TV and the mean-only badge still said
/// "Finger detected".
///
/// The redness MUST be measured from the V plane, not assumed:
/// the 2026-12-05 bug was a frame-light reader that always
/// returned neutral 128 because it read the plane's width/height,
/// which are null on Android — so every frame failed this test and
/// the badge said "No finger detected" even with a real fingertip
/// on the lens (see frameLight in ppg_capture.dart).
///
/// Presence is NOT variation — a hard-pressed finger gives a
/// straight-line trace (range < 0.5) but IS on the lens; the old
/// badge called that "No finger detected" (phone bug, 2026-12-04
/// 19:19 PKT). A flat trace means "no pulse variation", never
/// "no finger" — periodicity, not presence, must reject it.
///
/// The 145 threshold sits between neutral scenes (~128, warm
/// indoor light up to ~140) and a real fingertip; it is carried in
/// the trace-export header so it can be re-calibrated from real
/// phone data if a finger ever scores below it.
///
/// Calibration, 2026-12-05 (trace #2): Haider's fingertip under his
/// flash scores ~160, not the ~180+ the first estimate assumed — so
/// the old 150 threshold left only ~10 points of margin and the
/// detector flipped on ordinary placement variation. 145 gives his
/// finger ~15 points of margin while staying 17 above neutral.
const fingerRednessThreshold = 145.0;

/// Mean V (Cr) of a neutral frame: no red dominance.
const neutralRedness = 128.0;

bool fingerPresent(double mean, double redness) =>
    mean >= noLightMeanThreshold && redness >= fingerRednessThreshold;

/// Short status line for the live monitor, e.g.
/// "No light — check the torch is on and your fingertip covers the
/// lens AND the flash".
String luminanceStatusLabel(LuminanceState state) => switch (state) {
      LuminanceState.noLight =>
        'No light — check the torch is on and your fingertip covers the lens AND the flash',
      LuminanceState.saturated =>
        'Too bright — signal is clipped, ease finger pressure',
      LuminanceState.flat =>
        'Signal is flat — rest your fingertip lightly on the lens, don\'t press hard',
      LuminanceState.ok => 'Finger detected — hold still',
    };

/// Light numbers for the live monitor, from the RECENT frames only.
///
/// The old badge averaged the whole rolling trace (up to 300 frames,
/// including the 2 s warm-up and any frames from before the finger
/// was placed), so it could say "No finger detected" for seconds
/// after the fingertip was already on the lens. The badge must answer
/// "is the finger on NOW", so it reads only the last [recentFrames]
/// frames (~3 s at 20 fps) — fast enough to flip within a second of
/// placement, long enough to ride out one bad frame.
({double mean, double range, double redness}) liveLightStats(
  List<double> trace,
  List<double> rednessTrace, {
  int recentFrames = 60,
}) {
  final recent = trace.length > recentFrames
      ? trace.sublist(trace.length - recentFrames)
      : trace;
  final recentRedness = rednessTrace.length > recentFrames
      ? rednessTrace.sublist(rednessTrace.length - recentFrames)
      : rednessTrace;
  if (recent.isEmpty) {
    return (mean: 0.0, range: 0.0, redness: neutralRedness);
  }
  final mean = recent.reduce((a, b) => a + b) / recent.length;
  final range = recent.reduce(math.max) - recent.reduce(math.min);
  final redness = recentRedness.isEmpty
      ? neutralRedness
      : recentRedness.reduce((a, b) => a + b) / recentRedness.length;
  return (mean: mean, range: range, redness: redness);
}

/// Basic stats of a raw capture window, for the on-screen diagnostics
/// shown when a capture is rejected. If the phone ever fails again,
/// these numbers say *why*: `min == max == 255` means the sensor is
/// saturated (flash too bright / exposure not locked), `range < 1`
/// means the trace is flat (no finger on the lens / no light through
/// it), a huge `std` with no pulse means motion/drift dominates.
class PpgStats {
  const PpgStats({
    required this.count,
    required this.sampleRateHz,
    required this.mean,
    required this.min,
    required this.max,
    required this.std,
  });

  final int count;
  final double sampleRateHz;
  final double mean;
  final double min;
  final double max;
  final double std;

  double get range => max - min;

  /// One-line summary for the rejection screen, e.g.
  /// `frames 612 · 30.6 fps · mean 187.4 · range 3.1 · std 0.9`.
  String get summary =>
      'frames $count · ${sampleRateHz.toStringAsFixed(1)} fps · '
      'mean ${mean.toStringAsFixed(1)} · '
      'range ${range.toStringAsFixed(1)} · std ${std.toStringAsFixed(1)}';
}

PpgStats ppgStats(List<double> ppg, double sampleRateHz) {
  if (ppg.isEmpty) {
    return PpgStats(
      count: 0,
      sampleRateHz: sampleRateHz,
      mean: 0,
      min: 0,
      max: 0,
      std: 0,
    );
  }
  final mean = ppg.reduce((a, b) => a + b) / ppg.length;
  var min = ppg.first;
  var max = ppg.first;
  var variance = 0.0;
  for (final v in ppg) {
    if (v < min) min = v;
    if (v > max) max = v;
    variance += (v - mean) * (v - mean);
  }
  variance /= ppg.length;
  return PpgStats(
    count: ppg.length,
    sampleRateHz: sampleRateHz,
    mean: mean,
    min: min,
    max: max,
    std: math.sqrt(variance),
  );
}
