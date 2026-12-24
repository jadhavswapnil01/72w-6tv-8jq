package com.example.saarthi_core

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream

/** The payment apps on this phone: those that take UPI codes. The app opens one; what is paid there is between the person and it. */
internal object PayApps {
    private const val ICON_PX = 96

    fun list(context: Context): List<Map<String, Any?>> {
        val pm = context.packageManager
        val ask = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay"))
        val found = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.queryIntentActivities(ask, PackageManager.ResolveInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION") pm.queryIntentActivities(ask, 0)
        }
        return found.map { it.activityInfo.applicationInfo }.distinctBy { it.packageName }
            .filter { pm.getLaunchIntentForPackage(it.packageName) != null }
            .map { mapOf("package" to it.packageName, "label" to pm.getApplicationLabel(it).toString(), "icon" to png(pm.getApplicationIcon(it))) }
            .sortedBy { (it["label"] as String).lowercase() }
    }

    fun open(context: Context, app: String): Boolean {
        val launch = context.packageManager.getLaunchIntentForPackage(app) ?: return false
        return try {
            context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun png(icon: Drawable): ByteArray {
        val bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, ICON_PX, ICON_PX)
        icon.draw(Canvas(bitmap))
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }
}
