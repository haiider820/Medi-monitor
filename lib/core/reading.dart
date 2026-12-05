/// Data models for the BP estimation pipeline.
///
/// The output contract of every reading (plan §5) is:
/// ```json
/// {
///   "systolic": 128,
///   "diastolic": 82,
///   "confidence": 0.81,
///   "sqi": 0.86,
///   "state": "resting",
///   "calibration_age_days": 9
/// }
/// ```
/// When SQI is below the reject threshold no systolic/diastolic value is
/// returned at all — only a retry instruction (see [RejectedReading]).
///
/// That rule changed 2026-12-05: the finger gate is now the only hard
/// gate. When a finger IS detected the pipeline always returns a
/// number — a weak window yields a weak-signal estimate
/// ([BpReading.isEstimate]) instead of a rejection. Only a window
/// with no finger on the lens returns no number at all.
library;

/// Activity state at capture time. Post-activity BP is naturally
/// elevated, so the model uses an activity-aware baseline instead of
/// raising a false alert.
enum ActivityState { resting, postActivity }

extension ActivityStateLabel on ActivityState {
  String get label =>
      this == ActivityState.resting ? 'resting' : 'post_activity';

  static ActivityState fromLabel(String label) =>
      label == 'post_activity' ? ActivityState.postActivity : ActivityState.resting;
}

/// One accepted BP estimate. Every number on screen comes with its
/// confidence and SQI — a reading is never shown bare.
class BpReading {
  const BpReading({
    required this.timestamp,
    required this.systolic,
    required this.diastolic,
    required this.heartRate,
    required this.confidence,
    required this.sqi,
    required this.state,
    required this.calibrationAgeDays,
    required this.lowConfidence,
    this.isEstimate = false,
    this.isPopulationAverage = false,
  });

  factory BpReading.fromJson(Map<String, dynamic> json) => BpReading(
        timestamp: DateTime.fromMillisecondsSinceEpoch(json['timestamp'] as int),
        systolic: (json['systolic'] as num).toDouble(),
        diastolic: (json['diastolic'] as num).toDouble(),
        heartRate: (json['heartRate'] as num).toDouble(),
        confidence: (json['confidence'] as num).toDouble(),
        sqi: (json['sqi'] as num).toDouble(),
        state: ActivityStateLabel.fromLabel(json['state'] as String),
        calibrationAgeDays: json['calibrationAgeDays'] as int,
        lowConfidence: json['lowConfidence'] as bool? ?? false,
        isEstimate: json['isEstimate'] as bool? ?? false,
        isPopulationAverage: json['isPopulationAverage'] as bool? ?? false,
      );

  final DateTime timestamp;
  final double systolic;
  final double diastolic;
  final double heartRate;

  /// 0–1. Combines SQI and calibration freshness (see model.dart).
  final double confidence;

  /// 0–1, the Signal Quality Index of the capture window.
  final double sqi;
  final ActivityState state;

  /// Whole days since the last cuff calibration.
  final int calibrationAgeDays;

  /// True when 0.5 <= SQI < 0.75: shown, but flagged low-confidence.
  final bool lowConfidence;

  /// True when no reliable beats were found in the window, so the
  /// numbers are an estimate, NOT a measurement. Either the
  /// population model ran on relaxed features actually extracted
  /// from the weak signal ([isPopulationAverage] false — the number
  /// then varies per capture because the input features vary), or
  /// even the relaxed extraction found nothing and the number is
  /// the population average from neutral features (118/76 before
  /// calibration, [isPopulationAverage] true). The UI must label
  /// this plainly and must not show the heart rate as if it were
  /// measured. Always true together with [lowConfidence].
  final bool isEstimate;

  /// True only for the weakest kind of estimate: even the relaxed
  /// extraction found no beats at all, so the number is the
  /// population average from neutral features. False when the
  /// estimate came from relaxed features actually extracted from
  /// the signal — then the number varies per capture because the
  /// input features vary. The UI tells the two apart.
  final bool isPopulationAverage;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.millisecondsSinceEpoch,
        'systolic': systolic,
        'diastolic': diastolic,
        'heartRate': heartRate,
        'confidence': confidence,
        'sqi': sqi,
        'state': state.label,
        'calibrationAgeDays': calibrationAgeDays,
        'lowConfidence': lowConfidence,
        'isEstimate': isEstimate,
        'isPopulationAverage': isPopulationAverage,
      };

  /// The output contract (plan §5) — the exact map a reading carries.
  Map<String, dynamic> toContract() => {
        'systolic': systolic.round(),
        'diastolic': diastolic.round(),
        'confidence': double.parse(confidence.toStringAsFixed(2)),
        'sqi': double.parse(sqi.toStringAsFixed(2)),
        'state': state.label,
        'calibration_age_days': calibrationAgeDays,
      };
}

/// A capture that produced no number: SQI was below the reject
/// threshold. The UI shows [retryInstruction] instead of a value.
class RejectedReading {
  const RejectedReading({
    required this.timestamp,
    required this.sqi,
    required this.retryInstruction,
    this.diagnostics,
  });

  final DateTime timestamp;
  final double sqi;
  final String retryInstruction;

  /// Why the capture failed, in numbers (frames/fps, luminance
  /// mean/range/std, SQI sub-scores). Shown on the rejection screen
  /// so the next phone test can be diagnosed from a screenshot
  /// instead of guessing — e.g. `range 0.0` means a flat/saturated
  /// trace, not a misplaced finger.
  final String? diagnostics;
}

/// One cuff-calibration pair: a validated cuff reading taken within a
/// short window of a phone capture, used to fit the per-user bias layer.
class CalibrationPair {
  const CalibrationPair({
    required this.timestamp,
    required this.cuffSystolic,
    required this.cuffDiastolic,
    required this.modelSystolic,
    required this.modelDiastolic,
  });

  factory CalibrationPair.fromJson(Map<String, dynamic> json) =>
      CalibrationPair(
        timestamp:
            DateTime.fromMillisecondsSinceEpoch(json['timestamp'] as int),
        cuffSystolic: (json['cuffSystolic'] as num).toDouble(),
        cuffDiastolic: (json['cuffDiastolic'] as num).toDouble(),
        modelSystolic: (json['modelSystolic'] as num).toDouble(),
        modelDiastolic: (json['modelDiastolic'] as num).toDouble(),
      );

  final DateTime timestamp;
  final double cuffSystolic;
  final double cuffDiastolic;

  /// What the population base model predicted for the same capture.
  final double modelSystolic;
  final double modelDiastolic;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.millisecondsSinceEpoch,
        'cuffSystolic': cuffSystolic,
        'cuffDiastolic': cuffDiastolic,
        'modelSystolic': modelSystolic,
        'modelDiastolic': modelDiastolic,
      };
}
