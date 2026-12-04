/// App state: readings + calibration, loaded once at startup and
/// held in memory. Everything is stored locally (see reading_store).
library;

import 'package:flutter/foundation.dart';

import '../core/calibration.dart';
import '../core/features.dart';
import '../core/reading.dart';
import '../services/reading_store.dart';

class AppState extends ChangeNotifier {
  AppState({ReadingStore? store}) : _store = store ?? ReadingStore();

  final ReadingStore _store;

  List<BpReading> readings = [];
  CalibrationState calibration = CalibrationState.empty();
  bool onboarded = false;
  bool loaded = false;

  BpReading? get latest => readings.isEmpty ? null : readings.first;

  Future<void> load() async {
    readings = await _store.loadReadings();
    calibration = await _store.loadCalibration();
    onboarded = await _store.isOnboarded;
    loaded = true;
    notifyListeners();
  }

  Future<void> addReading(BpReading reading) async {
    await _store.saveReading(reading);
    readings = [reading, ...readings];
    notifyListeners();
  }

  /// Adds one cuff/phone pair and refits the per-user bias layer.
  Future<void> addCalibrationPair(
    CalibrationPair pair,
    PpgFeatures features,
  ) async {
    calibration = calibration.addPair(pair, features);
    await _store.saveCalibration(calibration);
    notifyListeners();
  }

  Future<void> markOnboarded() async {
    await _store.setOnboarded();
    onboarded = true;
    notifyListeners();
  }

  Future<void> clearAll() async {
    await _store.clearAll();
    readings = [];
    calibration = CalibrationState.empty();
    onboarded = false;
    notifyListeners();
  }
}
