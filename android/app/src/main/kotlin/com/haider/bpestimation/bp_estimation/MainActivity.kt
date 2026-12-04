package com.haider.bpestimation.bp_estimation

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/// Platform sensors the sensors_plus plugin does not expose:
/// ambient light (lux) and proximity (cm), via SensorManager.
///
/// Dart side: lib/services/platform_sensors.dart. On devices without
/// these sensors the channels report unavailable and the SQI pipeline
/// treats the missing sub-score as neutral (see sqi.dart).
class MainActivity : FlutterActivity() {
    private var sensorManager: SensorManager? = null
    private var lightSensor: Sensor? = null
    private var proximitySensor: Sensor? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        sensorManager =
            getSystemService(Context.SENSOR_SERVICE) as SensorManager
        lightSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_LIGHT)
        proximitySensor =
            sensorManager?.getDefaultSensor(Sensor.TYPE_PROXIMITY)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.haider.bpestimation/sensors",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasLight" -> result.success(lightSensor != null)
                "hasProximity" -> result.success(proximitySensor != null)
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.haider.bpestimation/light",
        ).setStreamHandler(sensorStreamHandler(lightSensor))
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.haider.bpestimation/proximity",
        ).setStreamHandler(sensorStreamHandler(proximitySensor))
    }

    private fun sensorStreamHandler(sensor: Sensor?): EventChannel.StreamHandler {
        return object : EventChannel.StreamHandler {
            private var listener: SensorEventListener? = null

            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                if (sensor == null) {
                    events.error("UNAVAILABLE", "Sensor not present", null)
                    return
                }
                listener = object : SensorEventListener {
                    override fun onSensorChanged(event: SensorEvent) {
                        events.success(event.values[0].toDouble())
                    }

                    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                }
                sensorManager?.registerListener(
                    listener,
                    sensor,
                    SensorManager.SENSOR_DELAY_NORMAL,
                )
            }

            override fun onCancel(arguments: Any?) {
                listener?.let { sensorManager?.unregisterListener(it) }
                listener = null
            }
        }
    }
}
