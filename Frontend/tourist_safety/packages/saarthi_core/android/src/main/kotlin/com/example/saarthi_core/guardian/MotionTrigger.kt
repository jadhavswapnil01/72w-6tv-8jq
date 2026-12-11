package com.example.saarthi_core.guardian

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener

/**
 * One-shot hardware trigger for "the device started moving" (TYPE_SIGNIFICANT_MOTION). It wakes
 * the CPU from Doze, costs nothing while idle, and is re-armed after every trigger.
 */
class MotionTrigger(context: Context, private val onMotion: () -> Unit) {
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val sensor: Sensor? = sensors?.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
    private var armed = false

    private val trigger = object : TriggerEventListener() {
        override fun onTrigger(event: TriggerEvent?) {
            armed = false
            onMotion()
            arm()
        }
    }

    val available: Boolean get() = sensor != null

    fun arm(): Boolean {
        if (armed) return true
        val s = sensor ?: return false
        armed = sensors?.requestTriggerSensor(trigger, s) == true
        return armed
    }

    fun disarm() {
        val s = sensor ?: return
        sensors?.cancelTriggerSensor(trigger, s)
        armed = false
    }
}
