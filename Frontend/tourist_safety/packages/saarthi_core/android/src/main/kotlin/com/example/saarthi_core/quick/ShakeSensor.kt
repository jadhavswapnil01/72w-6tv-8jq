package com.example.saarthi_core.quick

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager

class ShakeSensor(context: Context, onShake: () -> Unit) : SensorEventListener {
    private val manager = context.getSystemService(SensorManager::class.java)
    private val detector = ShakeDetector(onShake = onShake)

    /** False when the phone has no accelerometer. */
    fun start(): Boolean {
        val m = manager ?: return false
        val sensor = m.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return false
        return m.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
    }

    fun stop() {
        manager?.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (event.values.size >= 3) detector.onSample(event.values[0], event.values[1], event.values[2], event.timestamp / 1_000_000)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
