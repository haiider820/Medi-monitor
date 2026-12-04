/// Platform sensors the `sensors_plus` plugin does not expose:
/// ambient light (lux) and proximity (cm).
///
/// Android side: `MainActivity` registers two EventChannels backed by
/// `SensorManager` (`TYPE_LIGHT`, `TYPE_PROXIMITY`) plus a MethodChannel
/// for availability checks. On iOS / desktop / VM the channels do not
/// exist — every call degrades to "unavailable" and the SQI pipeline
/// treats the missing sub-score as neutral 0.5 (see sqi.dart).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PlatformSensors {
  static const _method = MethodChannel('com.haider.bpestimation/sensors');
  static const _lightEvents =
      EventChannel('com.haider.bpestimation/light');
  static const _proximityEvents =
      EventChannel('com.haider.bpestimation/proximity');

  /// Latest ambient-light reading in lux, updated by [lightStream].
  final ValueNotifier<double?> lux = ValueNotifier<double?>(null);

  /// Latest proximity reading in cm, updated by [proximityStream].
  final ValueNotifier<double?> proximityCm = ValueNotifier<double?>(null);

  bool _listening = false;

  Future<bool> get hasLight async {
    try {
      return await _method.invokeMethod<bool>('hasLight') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> get hasProximity async {
    try {
      return await _method.invokeMethod<bool>('hasProximity') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Start both event streams. Safe to call on platforms without the
  /// channels — the streams simply never emit.
  void start() {
    if (_listening) return;
    _listening = true;
    _lightEvents.receiveBroadcastStream().listen(
      (event) {
        if (event is num) lux.value = event.toDouble();
      },
      onError: (_) {},
    );
    _proximityEvents.receiveBroadcastStream().listen(
      (event) {
        if (event is num) proximityCm.value = event.toDouble();
      },
      onError: (_) {},
    );
  }
}
