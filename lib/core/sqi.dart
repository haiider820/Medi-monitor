/// Signal Quality Index (plan §3).
///
/// Every capture window is scored before it is allowed to reach the
/// regression model. A weak signal produces a weak estimate, so SQI
/// gating is the single highest-leverage control on real-world accuracy.
///
/// Combined SQI = 0.35 × motion + 0.20 × contact + 0.15 × light
///               + 0.30 × periodicity
///
/// Gating rule (plan §3), as changed 2026-12-05: SQI sets the
/// confidence of the number, it no longer decides whether a number
/// is shown at all. The finger gate decides that (see
/// [windowHasFinger] in ppg_capture.dart): a finger on the lens
/// always yields a number — a weak window yields a weak-signal
/// estimate at low confidence, never a bare rejection. Only a
/// window with no finger returns no number.
/// * SQI >= 0.75 → accepted, high confidence.
/// * 0.5 <= SQI < 0.75 → accepted, shown with a "low confidence" flag.
/// * SQI < 0.5 → still shown (finger detected), flagged
///   low-confidence; the reading is an estimate when no beats were
///   found either.
library;

import 'dart:math' as math;

import 'ppg_signal.dart';

/// One synchronized sensor sample, taken while the PPG window runs.
class SensorSample {
  const SensorSample({
    required this.timestampMs,
    required this.accelX,
    required this.accelY,
    required this.accelZ,
    required this.gyroX,
    required this.gyroY,
    required this.gyroZ,
    this.lux,
    this.proximityCm,
  });

  final int timestampMs;
  final double accelX;
  final double accelY;
  final double accelZ;
  final double gyroX;
  final double gyroY;
  final double gyroZ;

  /// Ambient light in lux, null when the device has no light sensor
  /// or the platform channel is unavailable.
  final double? lux;

  /// Proximity in cm, null when unavailable. Near (finger covering
  /// the camera) is typically 0.0; far is typically 5.0 on the
  /// stk3335x sensor family.
  final double? proximityCm;

  double get accelMagnitude =>
      math.sqrt(accelX * accelX + accelY * accelY + accelZ * accelZ);

  double get gyroMagnitude =>
      math.sqrt(gyroX * gyroX + gyroY * gyroY + gyroZ * gyroZ);
}

/// A full capture window: raw PPG luminance samples plus the sensor
/// samples recorded alongside them.
class CaptureWindow {
  const CaptureWindow({
    required this.ppg,
    required this.sampleRateHz,
    required this.sensorSamples,
    this.redness = neutralRedness,
  });

  /// Mean red-channel value per camera frame (PPG signal), unfiltered.
  final List<double> ppg;

  /// Frames per second of [ppg].
  final double sampleRateHz;

  /// Mean V (Cr) chroma over the window: how red the frames are.
  /// A fingertip backlit by the flash transmits red light (~180–220);
  /// a neutral scene (TV, bright wall, daylight) sits at ~128.
  /// Defaults to neutral (unproven) — a caller that never measured
  /// colour must not claim a finger. See [fingerPresent].
  final double redness;

  final List<SensorSample> sensorSamples;

  double get durationSeconds => ppg.length / sampleRateHz;
}

enum SqiVerdict {
  /// SQI >= 0.75 — show the number, high confidence.
  acceptedHigh,

  /// 0.5 <= SQI < 0.75 — show the number with a low-confidence flag.
  acceptedLow,

  /// SQI < 0.5 — show a retry instruction, no number at all.
  rejected,
}

class SqiResult {
  const SqiResult({
    required this.motion,
    required this.contact,
    required this.light,
    required this.periodicity,
    required this.combined,
    required this.verdict,
    required this.missingSensors,
  });

  final double motion;
  final double contact;
  final double light;
  final double periodicity;
  final double combined;
  final SqiVerdict verdict;

  /// Sensors that were unavailable during this window (their
  /// sub-score fell back to the neutral 0.5, see [SqiCalculator]).
  final List<String> missingSensors;

  bool get accepted => verdict != SqiVerdict.rejected;

  String get retryInstruction {
    if (verdict != SqiVerdict.rejected) return '';
    final worst = <String, double>{
      'motion': motion,
      'contact': contact,
      'light': light,
      'periodicity': periodicity,
    }.entries.reduce((a, b) => a.value < b.value ? a : b).key;
    return switch (worst) {
      'motion' =>
        'Signal unstable — hold the phone still and try again.',
      'contact' =>
        'Finger not detected on the camera — cover the lens and flash fully and try again.',
      'light' =>
        'Light keeps changing — move somewhere with steady light and try again.',
      _ => 'No clear pulse found — press your fingertip gently on the camera lens and try again.',
    };
  }
}

class SqiCalculator {
  const SqiCalculator();

  static const double acceptThreshold = 0.75;
  static const double rejectThreshold = 0.5;

  static const double motionWeight = 0.35;
  static const double contactWeight = 0.20;
  static const double lightWeight = 0.15;
  static const double periodicityWeight = 0.30;

  /// Neutral sub-score used when a sensor is unavailable. The window
  /// is neither rewarded nor punished for a sensor the phone does not
  /// have; [SqiResult.missingSensors] records the gap.
  static const double neutralScore = 0.5;

  SqiResult compute(CaptureWindow window) {
    final missing = <String>[];
    final motion = _motionScore(window.sensorSamples);
    final contact = _contactScore(
      window.ppg,
      window.sampleRateHz,
      window.sensorSamples,
      missing,
      window.redness,
    );
    final light = _lightScore(window.sensorSamples, missing);
    final periodicity = _periodicityScore(window.ppg, window.sampleRateHz);

    final combined = motionWeight * motion +
        contactWeight * contact +
        lightWeight * light +
        periodicityWeight * periodicity;

    final verdict = combined >= acceptThreshold
        ? SqiVerdict.acceptedHigh
        : combined >= rejectThreshold
            ? SqiVerdict.acceptedLow
            : SqiVerdict.rejected;

    return SqiResult(
      motion: motion,
      contact: contact,
      light: light,
      periodicity: periodicity,
      combined: combined,
      verdict: verdict,
      missingSensors: missing,
    );
  }

  /// Motion score — inverse of accelerometer + gyroscope variance.
  /// Low motion = high score. Variance is computed on the magnitude
  /// (gravity-removed by using variance, not the raw value).
  double _motionScore(List<SensorSample> samples) {
    if (samples.length < 4) return neutralScore;
    final accelVar = _variance(samples.map((s) => s.accelMagnitude));
    final gyroVar = _variance(samples.map((s) => s.gyroMagnitude));
    // Tuned so a phone resting on a table scores ~1.0 and a phone
    // being walked with scores near 0. Variance of the magnitude is
    // in (m/s^2)^2 for accel and (rad/s)^2 for gyro.
    final accelScore = _inverseScore(accelVar, low: 0.02, high: 0.6);
    final gyroScore = _inverseScore(gyroVar, low: 0.005, high: 0.2);
    return (accelScore + gyroScore) / 2;
  }

  /// Contact score — is a lit fingertip actually on the rear lens?
  ///
  /// Bug fix, 2026-12-04: the old score used the proximity sensor,
  /// which sits on the *front* of the phone. It can never see a
  /// finger on the *rear* camera, so on the real phone it always
  /// read "far" (5 cm) and contact always scored 0.30 — SQI lost
  /// 14 points on every capture, whatever the user did.
  ///
  /// The camera trace itself is the contact sensor now, on real
  /// camera scale (max luminance > 10): a lit fingertip means light
  /// reaching the sensor and a moving trace; darkness means no
  /// light / no finger / torch off. Proximity is only used as a
  /// fallback for low-max traces such as the synthetic test
  /// waveform, where no absolute luminance exists. (A dark real
  /// trace — mean ~1.8 — also falls through to proximity, but it
  /// never reaches SQI: capture() aborts dark windows early with
  /// the specific no-light message first.)
  ///
  /// Correction, 2026-12-04 19:19 PKT: contact measures PRESENCE,
  /// not pulse quality. A hard-pressed finger is on the lens but
  /// gives a flat trace (range < 0.5) — the old score gave that
  /// 0.3, i.e. "no finger", which is the same lie the live-monitor
  /// badge told. A flat-but-lit trace scores 0.6 (present, weak
  /// variation) and a saturated one 0.5 (present, clipped); the
  /// missing pulse is periodicity's job to reject, not contact's.
  ///
  /// Correction, 2026-12-04 19:44 PKT: light alone is not a finger.
  /// A TV screen or a bright wall is lit too, and the mean-only
  /// presence test called it a finger (Haider pointed the camera
  /// at the TV: "Finger detected"). A fingertip backlit by the
  /// flash transmits red light, so a lit window only counts as
  /// contact when it is also red ([fingerRednessThreshold]); a lit
  /// but neutral window scores 0.1.
  double _contactScore(
    List<double> ppg,
    double sampleRateHz,
    List<SensorSample> samples,
    List<String> missing,
    double redness,
  ) {
    if (ppg.isNotEmpty) {
      final stats = ppgStats(ppg, sampleRateHz);
      if (stats.max > 10) {
        if (redness < fingerRednessThreshold) return 0.1;
        return switch (luminanceState(stats.mean, stats.range)) {
          LuminanceState.noLight => 0.0,
          LuminanceState.saturated => 0.5,
          LuminanceState.flat => 0.6,
          // A moving trace is contact; a barely-moving one is
          // partial contact.
          LuminanceState.ok => stats.range < 1.0 ? 0.6 : 1.0,
        };
      }
    }
    final prox = samples
        .where((s) => s.proximityCm != null)
        .map((s) => s.proximityCm!)
        .toList();
    if (prox.length < 4) {
      missing.add('proximity');
      return neutralScore;
    }
    final nearFraction =
        prox.where((v) => v <= 1.0).length / prox.length;
    final stability = 1 - _clamp(_stdDev(prox) / 2.5, 0, 1);
    return _clamp(0.7 * nearFraction + 0.3 * stability, 0, 1);
  }

  /// Light-stability score — inverse of ALS variance. Stable ambient
  /// light = high score; flicker or a moving light source corrupts
  /// the optical PPG signal.
  double _lightScore(List<SensorSample> samples, List<String> missing) {
    final lux = samples
        .where((s) => s.lux != null)
        .map((s) => s.lux!)
        .toList();
    if (lux.length < 4) {
      missing.add('ambient_light');
      return neutralScore;
    }
    final mean = lux.reduce((a, b) => a + b) / lux.length;
    if (mean <= 0) return neutralScore;
    final cv = _stdDev(lux) / mean;
    return _clamp(1 - cv * 4, 0, 1);
  }

  /// Waveform-periodicity score — autocorrelation of the demeaned PPG
  /// trace. A clean pulse repeats at a consistent interval matching a
  /// plausible heart rate (40–180 bpm). The score is the strongest
  /// normalized autocorrelation in that lag range.
  double _periodicityScore(List<double> ppg, double sampleRateHz) {
    if (ppg.length < sampleRateHz * 4) return 0.0;
    // Autocorrelate the *detrended* trace. On the raw trace a slow
    // drift (auto-exposure, breathing) dominates the autocorrelation
    // and the pulse periodicity is invisible — same phone bug as the
    // feature extractor (see ppg_signal.dart).
    final x = preprocessPpg(ppg, sampleRateHz);
    final energy = x.fold<double>(0, (sum, v) => sum + v * v);
    if (energy <= 0) return 0.0;

    final minLag = (sampleRateHz * 60 / 180).round(); // 180 bpm
    final maxLag = (sampleRateHz * 60 / 40).round(); // 40 bpm
    var best = 0.0;
    for (var lag = minLag; lag <= maxLag && lag < x.length; lag++) {
      var acc = 0.0;
      for (var i = 0; i + lag < x.length; i++) {
        acc += x[i] * x[i + lag];
      }
      final norm = acc / energy;
      if (norm > best) best = norm;
    }
    return _clamp(best, 0, 1);
  }

  double _inverseScore(double variance, {required double low, required double high}) {
    if (variance <= low) return 1.0;
    if (variance >= high) return 0.0;
    return 1 - (variance - low) / (high - low);
  }

  double _variance(Iterable<double> values) {
    final list = values.toList();
    if (list.isEmpty) return 0;
    final mean = list.reduce((a, b) => a + b) / list.length;
    return list.fold<double>(
            0, (sum, v) => sum + (v - mean) * (v - mean)) /
        list.length;
  }

  double _stdDev(List<double> values) => math.sqrt(_variance(values));

  double _clamp(double v, double min, double max) =>
      v < min ? min : (v > max ? max : v);
}
