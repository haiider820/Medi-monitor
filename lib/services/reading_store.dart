/// Local persistence: readings, calibration state and settings.
///
/// Everything stays on the device (SharedPreferences). Calibration
/// data is per-user and never leaves the phone — there is no account,
/// no sync, no server in this app.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/calibration.dart';
import '../core/reading.dart';

class ReadingStore {
  static const _readingsKey = 'bp_readings_v1';
  static const _calibrationKey = 'bp_calibration_v1';
  static const _onboardedKey = 'bp_onboarded_v1';
  static const _themeModeKey = 'bp_theme_mode_v1';

  /// The saved theme choice: 'light', 'dark' or 'system' (null when
  /// the user never picked — System is the default).

  /// Most recent 200 readings are kept; older ones are dropped.
  static const maxStoredReadings = 200;

  Future<List<BpReading>> loadReadings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_readingsKey) ?? [];
    return raw
        .map((e) => BpReading.fromJson(jsonDecode(e) as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  Future<void> saveReading(BpReading reading) async {
    final prefs = await SharedPreferences.getInstance();
    final readings = await loadReadings();
    final next = [reading, ...readings];
    if (next.length > maxStoredReadings) {
      next.removeRange(maxStoredReadings, next.length);
    }
    await prefs.setStringList(
      _readingsKey,
      next.map((r) => jsonEncode(r.toJson())).toList(),
    );
  }

  Future<CalibrationState> loadCalibration() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_calibrationKey);
    if (raw == null) return CalibrationState.empty();
    try {
      return CalibrationState.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return CalibrationState.empty();
    }
  }

  Future<void> saveCalibration(CalibrationState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_calibrationKey, jsonEncode(state.toJson()));
  }

  Future<bool> get isOnboarded async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_onboardedKey) ?? false;
  }

  Future<void> setOnboarded() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardedKey, true);
  }

  Future<String?> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeModeKey);
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode);
  }

  /// Deletes all readings and calibration data (Settings screen).
  /// The theme choice is a setting, not health data, so it is kept.
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_readingsKey);
    await prefs.remove(_calibrationKey);
    await prefs.remove(_onboardedKey);
  }
}

/// Trend helpers over a list of readings (newest first).
class TrendAnalysis {
  const TrendAnalysis._();

  /// Median systolic of the last 7 days (or fewer if less data).
  static double? sevenDayMedianSystolic(List<BpReading> readings) {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final recent =
        readings.where((r) => r.timestamp.isAfter(cutoff)).toList();
    if (recent.isEmpty) return null;
    final values = recent.map((r) => r.systolic).toList()..sort();
    final mid = values.length ~/ 2;
    return values.length.isOdd
        ? values[mid]
        : (values[mid - 1] + values[mid]) / 2;
  }

  /// A sudden change: latest systolic differs from the 7-day median
  /// by more than 15 mmHg. This is an alert to re-check with a cuff,
  /// not a diagnosis.
  static bool hasSuddenChange(List<BpReading> readings) {
    if (readings.isEmpty) return false;
    final median = sevenDayMedianSystolic(readings);
    if (median == null) return false;
    return (readings.first.systolic - median).abs() > 15;
  }

  /// One point per day (median systolic) for the trend chart.
  static List<({DateTime day, double systolic, double diastolic})>
      dailyPoints(List<BpReading> readings, {int days = 14}) {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final byDay = <DateTime, List<BpReading>>{};
    for (final r in readings) {
      if (r.timestamp.isBefore(cutoff)) continue;
      final day = DateTime(r.timestamp.year, r.timestamp.month, r.timestamp.day);
      (byDay[day] ??= []).add(r);
    }
    final points = <({DateTime day, double systolic, double diastolic})>[];
    for (final entry in byDay.entries) {
      final sys = entry.value.map((r) => r.systolic).toList()..sort();
      final dia = entry.value.map((r) => r.diastolic).toList()..sort();
      points.add((
        day: entry.key,
        systolic: sys[sys.length ~/ 2],
        diastolic: dia[dia.length ~/ 2],
      ));
    }
    points.sort((a, b) => a.day.compareTo(b.day));
    return points;
  }
}
