/// Synchronized sensor sampling during a PPG capture window.
///
/// Merges the `sensors_plus` accelerometer/gyroscope streams with the
/// platform light/proximity streams into one timestamped
/// [SensorSample] list, aligned with the PPG frames. The sampler also
/// watches the 60 seconds before a capture for activity, which decides
/// the reading's resting/post-activity state.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:sensors_plus/sensors_plus.dart';

import '../core/reading.dart';
import '../core/sqi.dart';
import 'platform_sensors.dart';

/// One sampler run: collects [SensorSample]s for the duration of a
/// capture and reports the pre-capture activity state.
class SensorSampler {
  SensorSampler({PlatformSensors? platformSensors})
      : _platformSensors = platformSensors ?? PlatformSensors();

  final PlatformSensors _platformSensors;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;

  double _accelX = 0, _accelY = 0, _accelZ = 9.81;
  double _gyroX = 0, _gyroY = 0, _gyroZ = 0;

  /// Motion variance in the 60 s before the capture started — used
  /// to flag post-activity state.
  final List<double> _preCaptureAccelMagnitudes = [];

  bool _sampling = false;
  bool _watching = false;
  bool _stopRequested = false;

  /// Ask a running [sampleFor] to finish at the next 50 ms tick.
  /// Used when a capture aborts early (e.g. no light) so the caller
  /// is not stuck waiting out the full window.
  void requestStop() {
    _stopRequested = true;
  }

  /// Start listening to the motion streams. Call once when the
  /// capture screen opens; the streams stay cheap while idle.
  Future<void> start() async {
    _platformSensors.start();
    if (_watching) return;
    _watching = true;
    try {
      _accelSub = accelerometerEventStream().listen((e) {
        _accelX = e.x;
        _accelY = e.y;
        _accelZ = e.z;
        if (!_sampling) {
          _preCaptureAccelMagnitudes.add(
            math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z),
          );
          if (_preCaptureAccelMagnitudes.length > 600) {
            _preCaptureAccelMagnitudes.removeAt(0);
          }
        }
      });
      _gyroSub = gyroscopeEventStream().listen((e) {
        _gyroX = e.x;
        _gyroY = e.y;
        _gyroZ = e.z;
      });
    } catch (_) {
      // No motion sensors (VM/emulator): sampling degrades to
      // neutral SQI scores; the capture still works from the camera.
      _watching = false;
    }
  }

  /// Sample sensors at ~20 Hz for [duration] while [onSample] is
  /// called for every PPG frame timestamp. Returns the collected
  /// samples plus the activity state.
  Future<({List<SensorSample> samples, ActivityState state})> sampleFor(
    Duration duration,
  ) async {
    _sampling = true;
    _stopRequested = false;
    final samples = <SensorSample>[];
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    final endAt = startedAt + duration.inMilliseconds;
    while (DateTime.now().millisecondsSinceEpoch < endAt &&
        !_stopRequested) {
      samples.add(SensorSample(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        accelX: _accelX,
        accelY: _accelY,
        accelZ: _accelZ,
        gyroX: _gyroX,
        gyroY: _gyroY,
        gyroZ: _gyroZ,
        lux: _platformSensors.lux.value,
        proximityCm: _platformSensors.proximityCm.value,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _sampling = false;
    return (samples: samples, state: _activityState());
  }

  /// Post-activity when the pre-capture motion variance is high —
  /// BP is naturally elevated after movement, so the reading is
  /// tagged rather than treated as a resting baseline.
  ActivityState _activityState() {
    if (_preCaptureAccelMagnitudes.length < 20) {
      return ActivityState.resting;
    }
    final values = _preCaptureAccelMagnitudes;
    final mean = values.reduce((a, b) => a + b) / values.length;
    final variance = values.fold<double>(
            0, (sum, v) => sum + (v - mean) * (v - mean)) /
        values.length;
    return variance > 0.6
        ? ActivityState.postActivity
        : ActivityState.resting;
  }

  Future<void> dispose() async {
    await _accelSub?.cancel();
    await _gyroSub?.cancel();
    _watching = false;
  }
}
