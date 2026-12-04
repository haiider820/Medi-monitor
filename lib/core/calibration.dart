/// Per-user calibration: cuff pairing, drift detection and
/// recalibration prompts (plan §4).
///
/// Flow:
/// 1. Onboarding — 2–3 cuff readings paired with phone captures.
/// 2. Bias fit — [BiasLayer.fit] so the model matches this user's cuff.
/// 3. Active use — readings carry `calibrationAgeDays`.
/// 4. Drift detection — pulse-shape / HRV features shift over time
///    (illness, medication change, weight change, or just days since
///    calibration) and lower confidence automatically.
/// 5. Recalibration prompt — drift past threshold, or 2–3 weeks
///    elapsed, asks for fresh cuff readings before high-confidence
///    numbers return.
library;

import 'dart:math' as math;

import 'features.dart';
import 'model.dart';
import 'reading.dart';

/// Everything the app remembers about one user's calibration.
class CalibrationState {
  const CalibrationState({
    required this.pairs,
    required this.bias,
    this.calibratedAt,
    this.baselineRiseTimeSeconds,
    this.baselineHrvMs,
  });

  factory CalibrationState.empty() => const CalibrationState(
        pairs: [],
        bias: BiasLayer(),
      );

  factory CalibrationState.fromJson(Map<String, dynamic> json) {
    final pairsJson = json['pairs'] as List<dynamic>? ?? [];
    return CalibrationState(
      pairs: pairsJson
          .map((e) => CalibrationPair.fromJson(e as Map<String, dynamic>))
          .toList(),
      bias: BiasLayer.fromJson(json['bias'] as Map<String, dynamic>),
      calibratedAt: json['calibratedAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(json['calibratedAt'] as int),
      baselineRiseTimeSeconds:
          (json['baselineRiseTimeSeconds'] as num?)?.toDouble(),
      baselineHrvMs: (json['baselineHrvMs'] as num?)?.toDouble(),
    );
  }

  final List<CalibrationPair> pairs;
  final BiasLayer bias;

  /// When the last calibration pair was added.
  final DateTime? calibratedAt;

  /// Median rise time / HRV at calibration time — the drift baseline.
  final double? baselineRiseTimeSeconds;
  final double? baselineHrvMs;

  bool get isCalibrated => bias.isCalibrated && calibratedAt != null;

  int calibrationAgeDays([DateTime? now]) {
    final at = calibratedAt;
    if (at == null) return 999;
    return (now ?? DateTime.now()).difference(at).inDays;
  }

  CalibrationState addPair(CalibrationPair pair, PpgFeatures features) {
    final nextPairs = [...pairs, pair];
    // Keep the most recent 12 pairs — old pairs predate the user's
    // current physiology and would drag the fit backwards.
    final kept = nextPairs.length > 12
        ? nextPairs.sublist(nextPairs.length - 12)
        : nextPairs;
    return CalibrationState(
      pairs: kept,
      bias: BiasLayer.fit(kept),
      calibratedAt: pair.timestamp,
      baselineRiseTimeSeconds: features.meanRiseTimeSeconds,
      baselineHrvMs: features.hrvSdnnMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'pairs': pairs.map((p) => p.toJson()).toList(),
        'bias': bias.toJson(),
        'calibratedAt': calibratedAt?.millisecondsSinceEpoch,
        'baselineRiseTimeSeconds': baselineRiseTimeSeconds,
        'baselineHrvMs': baselineHrvMs,
      };
}

/// Drift detection (plan §4 step 4). Compares the current capture's
/// pulse-shape features with the calibration baseline.
class DriftDetector {
  const DriftDetector();

  /// Recalibrate after this many days even with no detected drift.
  static const int maxCalibrationAgeDays = 21;

  /// Relative shift in rise time / HRV that counts as drift.
  static const double driftThreshold = 0.25;

  /// 0 = no drift, 1 = strong drift. Computed from the relative
  /// shift of rise time and HRV against the calibration baseline.
  double driftScore(CalibrationState state, PpgFeatures current) {
    if (!state.isCalibrated) return 0.0;
    var score = 0.0;
    var parts = 0;
    final baseRise = state.baselineRiseTimeSeconds;
    if (baseRise != null && baseRise > 0) {
      final shift =
          (current.meanRiseTimeSeconds - baseRise).abs() / baseRise;
      score += math.min(shift / driftThreshold, 1.0);
      parts++;
    }
    final baseHrv = state.baselineHrvMs;
    if (baseHrv != null && baseHrv > 0) {
      final shift = (current.hrvSdnnMs - baseHrv).abs() / baseHrv;
      score += math.min(shift / driftThreshold, 1.0);
      parts++;
    }
    return parts == 0 ? 0.0 : score / parts;
  }

  bool needsRecalibration(CalibrationState state, PpgFeatures current) {
    if (!state.isCalibrated) return true;
    if (state.calibrationAgeDays() >= maxCalibrationAgeDays) return true;
    return driftScore(state, current) >= 1.0;
  }
}
