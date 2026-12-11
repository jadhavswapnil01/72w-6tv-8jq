package com.example.saarthi_core.quick

import android.content.Context

object QuickSosPrefs {
    private const val FILE = "saarthi_quick_sos"
    private const val SHAKE = "shake"

    fun shake(context: Context): Boolean =
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE).getBoolean(SHAKE, false)

    fun setShake(context: Context, on: Boolean) {
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putBoolean(SHAKE, on).apply()
    }
}
