/// Two-layer regression model (plan §5).
///
/// Layer 1 — population base model: a linear regression from waveform
/// features to a generic BP estimate.
///
/// > PLACEHOLDER — READ THIS BEFORE SHIPPING.
/// > The coefficients below are illustrative, fitted to no dataset.
/// > They let the pipeline run end-to-end (capture → SQI → features →
/// > estimate → trend) on a real phone, but they are NOT a validated
/// > model. A production model must be trained offline on public
/// > PPG/BP datasets (e.g. MIMIC-III waveform subsets, the
/// > cuff-calibrated PPG-BP corpora) and validated against
/// > AAMI/ISO 81060-2 before any claim is made about accuracy.
/// > Until then every reading is labelled "estimate" and the app
/// > states the ~5–10 mmHg mean systolic error reported in the
/// > camera-PPG literature.
///
/// Layer 2 — per-user bias layer: a small linear correction
/// (slope + offset, fit from the user's own cuff-calibration pairs)
/// that absorbs the finger/skin/anatomy differences a population
/// model cannot capture. Stored per-user, never shared across users.
library;

import 'dart:math' as math;

import 'features.dart';
import 'reading.dart';

/// Output of the base (population) model for one capture window.
class BaseEstimate {
  const BaseEstimate({required this.systolic, required this.diastolic});

  final double systolic;
  final double diastolic;
}

class PopulationModel {
  const PopulationModel();

  /// Placeholder linear regression. Feature signs follow the
  /// published PPG-BP literature qualitatively (faster rise and
  /// higher heart rate trend with higher pressure; a deeper dicrotic
  /// notch trends with lower diastolic pressure) — the magnitudes
  /// are illustrative only.
  BaseEstimate estimate(PpgFeatures f) {
    final hrTerm = (f.heartRateBpm - 72) * 0.28;
    final riseTerm = (0.16 - f.meanRiseTimeSeconds) * 55;
    final notchTerm = (0.22 - f.meanNotchDepth) * 18;
    final widthTerm = (f.meanPulseWidthSeconds - 0.28) * 22;

    final systolic = 118 + hrTerm + riseTerm + notchTerm + widthTerm;
    final diastolic =
        76 + hrTerm * 0.6 + notchTerm * 0.8 + widthTerm * 0.5;
    return BaseEstimate(
      systolic: systolic.clamp(85, 190),
      diastolic: diastolic.clamp(50, 120),
    );
  }
}

/// Per-user linear correction: corrected = slope * model + offset,
/// fit separately for systolic and diastolic by least squares over
/// the user's cuff-calibration pairs.
class BiasLayer {
  const BiasLayer({
    this.sysSlope = 1.0,
    this.sysOffset = 0.0,
    this.diaSlope = 1.0,
    this.diaOffset = 0.0,
    this.pairCount = 0,
  });

  factory BiasLayer.fromJson(Map<String, dynamic> json) => BiasLayer(
        sysSlope: (json['sysSlope'] as num).toDouble(),
        sysOffset: (json['sysOffset'] as num).toDouble(),
        diaSlope: (json['diaSlope'] as num).toDouble(),
        diaOffset: (json['diaOffset'] as num).toDouble(),
        pairCount: json['pairCount'] as int? ?? 0,
      );

  final double sysSlope;
  final double sysOffset;
  final double diaSlope;
  final double diaOffset;
  final int pairCount;

  bool get isCalibrated => pairCount >= 2;

  double correctSystolic(double modelValue) =>
      sysSlope * modelValue + sysOffset;

  double correctDiastolic(double modelValue) =>
      diaSlope * modelValue + diaOffset;

  /// Least-squares fit of slope + offset from calibration pairs.
  /// With fewer than 2 pairs the identity correction is returned.
  /// With exactly 2 pairs the fit passes through both points; with
  /// more it is the least-squares line. A degenerate (zero-variance)
  /// model side falls back to a pure offset (mean cuff − mean model).
  static BiasLayer fit(List<CalibrationPair> pairs) {
    if (pairs.length < 2) return const BiasLayer();
    final sys = _fitSlope(
      pairs.map((p) => p.modelSystolic).toList(),
      pairs.map((p) => p.cuffSystolic).toList(),
    );
    final dia = _fitSlope(
      pairs.map((p) => p.modelDiastolic).toList(),
      pairs.map((p) => p.cuffDiastolic).toList(),
    );
    return BiasLayer(
      sysSlope: sys.$1,
      sysOffset: sys.$2,
      diaSlope: dia.$1,
      diaOffset: dia.$2,
      pairCount: pairs.length,
    );
  }

  static (double, double) _fitSlope(List<double> xs, List<double> ys) {
    final n = xs.length;
    final meanX = xs.reduce((a, b) => a + b) / n;
    final meanY = ys.reduce((a, b) => a + b) / n;
    var num = 0.0;
    var den = 0.0;
    for (var i = 0; i < n; i++) {
      num += (xs[i] - meanX) * (ys[i] - meanY);
      den += (xs[i] - meanX) * (xs[i] - meanX);
    }
    if (den < 1e-9) return (1.0, meanY - meanX);
    final slope = num / den;
    return (slope, meanY - slope * meanX);
  }

  Map<String, dynamic> toJson() => {
        'sysSlope': sysSlope,
        'sysOffset': sysOffset,
        'diaSlope': diaSlope,
        'diaOffset': diaOffset,
        'pairCount': pairCount,
      };
}

/// Confidence of a reading: combines SQI with calibration freshness.
/// Drift (see calibration.dart) lowers it further at the call site.
double readingConfidence({
  required double sqi,
  required int calibrationAgeDays,
  required bool calibrated,
  double driftPenalty = 0.0,
}) {
  var confidence = sqi;
  if (!calibrated) {
    // No cuff calibration yet: the population model alone is the
    // weakest link — cap confidence well below "high".
    confidence = math.min(confidence, 0.55);
  } else if (calibrationAgeDays > 14) {
    confidence -= 0.10;
  } else if (calibrationAgeDays > 7) {
    confidence -= 0.05;
  }
  confidence -= driftPenalty;
  return confidence.clamp(0.05, 0.99);
}
