package com.example.saarthi_core.guardian

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.SweepGradient
import androidx.core.content.ContextCompat
import androidx.core.graphics.ColorUtils
import com.example.saarthi_core.R
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The app's score ring, drawn for the notification (its views cannot draw a ring themselves):
 * the risk colour, a track in the same colour, and a fill that fades evenly from the top to
 * where the score reaches, with round ends. Same shape and colours as the safety card's ring.
 */
object ScoreRing {
    /** Where the fade lies, in degrees: it starts at [rotationDeg] and runs [spanDeg] clockwise. */
    data class Fade(val rotationDeg: Float, val spanDeg: Float)

    /** As the app's `ringGradient`: from under the start cap at the top to under the end cap. */
    fun fade(value: Double, stroke: Double, diameter: Double): Fade {
        val cap = (stroke / 2) / ((diameter - stroke) / 2)
        val span = min(2 * PI, 2 * PI * value.coerceIn(0.0, 1.0) + 2 * cap)
        return Fade(Math.toDegrees(-PI / 2 - cap).toFloat(), Math.toDegrees(span).toFloat())
    }

    /** The risk colour for [score], on the app's bands (75+ low, 50-74 medium, else high). */
    fun colorRes(score: Int): Int = when {
        score >= 70 -> R.color.saarthi_core_risk_low
        score >= 50 -> R.color.saarthi_core_risk_medium
        else -> R.color.saarthi_core_risk_high
    }

    fun bitmap(context: Context, score: Int?, sizeDp: Float = 64f): Bitmap {
        val size = (sizeDp * context.resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        val stroke = size * 7f / 76f // the app's 7 on 76
        val color = ContextCompat.getColor(context, if (score == null) R.color.saarthi_core_mark else colorRes(score))
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val arc = RectF(stroke / 2, stroke / 2, size - stroke / 2, size - stroke / 2)
        val track = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = stroke
            this.color = ColorUtils.setAlphaComponent(color, (255 * 0.15).roundToInt())
        }
        canvas.drawArc(arc, 0f, 360f, false, track)
        if (score == null || score <= 0) return bitmap

        val value = score.coerceIn(0, 100) / 100.0
        val f = fade(value, stroke.toDouble(), size.toDouble())
        val c = size / 2f
        val light = ColorUtils.setAlphaComponent(color, (255 * 0.35).roundToInt())
        val end = (f.spanDeg / 360f).coerceIn(0.001f, 1f)
        val shader = (if (end >= 1f) {
            SweepGradient(c, c, light, color)
        } else {
            SweepGradient(c, c, intArrayOf(light, color, color), floatArrayOf(0f, end, 1f))
        }).apply { setLocalMatrix(Matrix().apply { setRotate(f.rotationDeg, c, c) }) }
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = stroke
            strokeCap = Paint.Cap.ROUND
            this.shader = shader
        }
        canvas.drawArc(arc, -90f, (360 * value).toFloat(), false, fill)
        return bitmap
    }

    /** The ring with the number drawn inside: the large icon of the plain notification layout. */
    fun badge(context: Context, score: Int?, sizeDp: Float = 48f): Bitmap {
        val bitmap = bitmap(context, score, sizeDp)
        val size = bitmap.width.toFloat()
        val color = ContextCompat.getColor(context, if (score == null) R.color.saarthi_core_mark else colorRes(score))
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            textAlign = Paint.Align.CENTER
            textSize = size * 0.36f
            typeface = android.graphics.Typeface.DEFAULT_BOLD
        }
        val label = score?.toString() ?: "--"
        val y = size / 2f - (text.descent() + text.ascent()) / 2f
        Canvas(bitmap).drawText(label, size / 2f, y, text)
        return bitmap
    }

    /** The live-sharing badge: a location pin in a soft disc, for when there is no score to show. */
    fun pin(context: Context, sizeDp: Float = 48f): Bitmap {
        val size = (sizeDp * context.resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        val color = ContextCompat.getColor(context, R.color.saarthi_core_mark)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val c = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = ColorUtils.setAlphaComponent(color, (255 * 0.16).roundToInt())
        canvas.drawCircle(c, c, c, paint)
        // The pin: a round head over a point, centred a little high like the usual map marker.
        val r = size * 0.17f
        val headY = c - size * 0.06f
        val path = android.graphics.Path().apply {
            addCircle(c, headY, r, android.graphics.Path.Direction.CW)
            moveTo(c - r * 0.92f, headY + r * 0.4f)
            lineTo(c, headY + r * 2.3f)
            lineTo(c + r * 0.92f, headY + r * 0.4f)
            close()
        }
        paint.color = color
        canvas.drawPath(path, paint)
        paint.color = ColorUtils.setAlphaComponent(android.graphics.Color.WHITE, 235)
        canvas.drawCircle(c, headY, r * 0.42f, paint)
        return bitmap
    }

    /** The offline-chat badge: a speech bubble in a soft disc, for when protection is off and only chat keeps the service. */
    fun chat(context: Context, sizeDp: Float = 48f): Bitmap {
        val size = (sizeDp * context.resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        val color = ContextCompat.getColor(context, R.color.saarthi_core_mark)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val c = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = ColorUtils.setAlphaComponent(color, (255 * 0.16).roundToInt())
        canvas.drawCircle(c, c, c, paint)
        val w = size * 0.46f
        val h = size * 0.32f
        val left = c - w / 2
        val top = c - h / 2 - size * 0.04f
        val tail = android.graphics.Path().apply {
            moveTo(left + w * 0.22f, top + h - 1f)
            lineTo(left + w * 0.16f, top + h + size * 0.10f)
            lineTo(left + w * 0.42f, top + h - 1f)
            close()
        }
        paint.color = color
        canvas.drawRoundRect(left, top, left + w, top + h, h * 0.4f, h * 0.4f, paint)
        canvas.drawPath(tail, paint)
        paint.color = ColorUtils.setAlphaComponent(android.graphics.Color.WHITE, 235)
        for (k in -1..1) canvas.drawCircle(c + k * w * 0.22f, top + h / 2, size * 0.028f, paint)
        return bitmap
    }

    /** SOS badge: a red core with "SOS" and two fading rings around it, like a signal going out. */
    fun alarm(context: Context, sizeDp: Float = 48f): Bitmap {
        val size = (sizeDp * context.resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        val red = ContextCompat.getColor(context, R.color.saarthi_core_risk_high)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val c = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = ColorUtils.setAlphaComponent(red, (255 * 0.14).roundToInt())
        canvas.drawCircle(c, c, c, paint)
        paint.color = ColorUtils.setAlphaComponent(red, (255 * 0.28).roundToInt())
        canvas.drawCircle(c, c, c * 0.8f, paint)
        paint.color = red
        canvas.drawCircle(c, c, c * 0.6f, paint)
        paint.color = android.graphics.Color.WHITE
        paint.textAlign = Paint.Align.CENTER
        paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
        paint.textSize = size * 0.22f
        canvas.drawText("SOS", c, c - (paint.descent() + paint.ascent()) / 2f, paint)
        return bitmap
    }
}
