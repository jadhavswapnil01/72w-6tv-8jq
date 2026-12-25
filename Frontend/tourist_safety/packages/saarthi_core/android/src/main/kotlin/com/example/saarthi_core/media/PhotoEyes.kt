package com.example.saarthi_core.media

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.label.ImageLabeler
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeout
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.sqrt

/**
 * Looks at a photo on the phone itself: how sharp, how light, where it is calm enough for words, whose eyes are open, what is on it.
 * The two models (faces, labels) are Google's and sit in Play services; until they are there the measured part still stands. [small] is the
 * third, for what a photo is of; it is only asked while it is open.
 */
internal class PhotoEyes {
    val small = Held(Eyes::open)

    private val faces: FaceDetector by lazy {
        FaceDetection.getClient(
            FaceDetectorOptions.Builder()
                .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
                .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_ALL)
                .setMinFaceSize(0.05f)
                .build(),
        )
    }
    private val labels: ImageLabeler by lazy {
        ImageLabeling.getClient(ImageLabelerOptions.Builder().setConfidenceThreshold(0.45f).build())
    }

    suspend fun look(context: Context, uri: Uri, film: Boolean, atMs: Long): Map<String, Any?>? {
        val bitmap = PhotoShelf.bitmap(context, uri, film, SIDE, atMs) ?: return null
        try {
            val (w, h) = bitmap.width to bitmap.height
            val pixels = IntArray(w * h).also { bitmap.getPixels(it, 0, w, 0, 0, w, h) }
            val out = HashMap<String, Any?>(measure(pixels, w, h))
            val image = InputImage.fromBitmap(if (bitmap.config == Bitmap.Config.ARGB_8888) bitmap else bitmap.copy(Bitmap.Config.ARGB_8888, false), 0)
            out["faces"] = seen {
                faces.process(image).await().map { f ->
                    val b = f.boundingBox
                    listOf(
                        b.left.toDouble() / w, b.top.toDouble() / h, b.right.toDouble() / w, b.bottom.toDouble() / h,
                        f.smilingProbability?.toDouble() ?: -1.0,
                        minOf(f.leftEyeOpenProbability ?: -1f, f.rightEyeOpenProbability ?: -1f).toDouble(),
                        f.headEulerAngleY.toDouble(),
                    )
                }
            }
            out["labels"] = seen { labels.process(image).await().take(14).associate { it.text to it.confidence.toDouble() } }
            small.use { runCatching { it.see(bitmap) }.getOrNull() }?.let { out["like"] = it }
            return out
        } finally {
            bitmap.recycle()
        }
    }

    /** Null while the model is not on the phone yet: the photo is looked at again another time. */
    private suspend fun <T> seen(ask: suspend () -> T): T? = try {
        withTimeout(20_000) { ask() }
    } catch (_: MlKitException) {
        null
    } catch (_: kotlinx.coroutines.TimeoutCancellationException) {
        null
    }

    fun close() {
        runCatching { faces.close() }
        runCatching { labels.close() }
        small.close()
    }

    companion object {
        const val SIDE = 640

        /** Everything that needs no model. All from 0 to 1 except sharp (below about 2 blurred, from 6 crisp) and warm (-1 blue to 1 golden). */
        fun measure(pixels: IntArray, w: Int, h: Int): Map<String, Any?> {
            val gray = FloatArray(w * h)
            var (r, g, b) = Triple(0.0, 0.0, 0.0)
            var (sum, square, dark, light) = listOf(0.0, 0.0, 0.0, 0.0)
            var (rg, yb, rg2, yb2) = listOf(0.0, 0.0, 0.0, 0.0)
            for (i in pixels.indices) {
                val p = pixels[i]
                val (pr, pg, pb) = Triple((p shr 16 and 255).toDouble(), (p shr 8 and 255).toDouble(), (p and 255).toDouble())
                val y = 0.299 * pr + 0.587 * pg + 0.114 * pb
                gray[i] = y.toFloat()
                r += pr; g += pg; b += pb
                sum += y; square += y * y
                if (y < 12) dark++ else if (y > 246) light++
                val a = pr - pg
                val c = 0.5 * (pr + pg) - pb
                rg += a; yb += c; rg2 += a * a; yb2 += c * c
            }
            val n = pixels.size.toDouble()
            val spread = sqrt((square / n - (sum / n) * (sum / n)).coerceAtLeast(0.0))
            // Hasler and Suesstrunk's measure of how colourful a picture looks.
            val dots = sqrt((rg2 / n - rg / n * (rg / n) + yb2 / n - yb / n * (yb / n)).coerceAtLeast(0.0)) + 0.3 * hypot(rg / n, yb / n)
            return mapOf(
                "w" to w, "h" to h,
                "sharp" to sharp(gray, w, h),
                "bright" to sum / n / 255, "contrast" to (spread / 80).coerceAtMost(1.0), "dark" to dark / n, "burnt" to light / n,
                "colour" to (dots / 110).coerceAtMost(1.0), "warm" to ((r - b) / n / 90).coerceIn(-1.0, 1.0),
                "tint" to ((r / n).toInt() shl 16 or ((g / n).toInt() shl 8) or (b / n).toInt()),
                "busy" to (0..2).map { busy(gray, w, h * it / 3, h * (it + 1) / 3) },
                "hash" to twin(gray, w, h),
            )
        }

        /** The clearest parts count: a face before a soft background is a sharp photo. */
        private fun sharp(gray: FloatArray, w: Int, h: Int): Double {
            val tiles = ArrayList<Double>()
            for (ty in 0 until 8) for (tx in 0 until 8) {
                val (x0, x1) = maxOf(1, w * tx / 8) to minOf(w - 1, w * (tx + 1) / 8)
                val (y0, y1) = maxOf(1, h * ty / 8) to minOf(h - 1, h * (ty + 1) / 8)
                var (s, s2, n) = Triple(0.0, 0.0, 0)
                for (y in y0 until y1) for (x in x0 until x1) {
                    val i = y * w + x
                    val l = (4 * gray[i] - gray[i - 1] - gray[i + 1] - gray[i - w] - gray[i + w]).toDouble()
                    s += l; s2 += l * l; n++
                }
                if (n > 0) tiles += sqrt((s2 / n - s / n * (s / n)).coerceAtLeast(0.0))
            }
            tiles.sortDescending()
            return if (tiles.isEmpty()) 0.0 else tiles.take(8).average() / 4
        }

        /** How much goes on in a band of the picture: words read well where it is low. */
        private fun busy(gray: FloatArray, w: Int, from: Int, until: Int): Double {
            var (s, n) = 0.0 to 0
            for (y in from until minOf(until, gray.size / w - 1)) for (x in 0 until w - 1) {
                val i = y * w + x
                s += abs(gray[i + 1] - gray[i]) + abs(gray[i + w] - gray[i])
                n++
            }
            return if (n == 0) 0.0 else (s / n / 40).coerceAtMost(1.0)
        }

        /** 64 yes-or-no answers "is it lighter further right?" on a 9 x 8 copy: twins differ in few of them. */
        private fun twin(gray: FloatArray, w: Int, h: Int): String {
            val small = Array(8) { y ->
                FloatArray(9) { x ->
                    val (x0, x1) = w * x / 9 to maxOf(w * x / 9 + 1, w * (x + 1) / 9)
                    val (y0, y1) = h * y / 8 to maxOf(h * y / 8 + 1, h * (y + 1) / 8)
                    var s = 0f
                    for (j in y0 until y1) for (i in x0 until x1) s += gray[j * w + i]
                    s / ((x1 - x0) * (y1 - y0))
                }
            }
            var bits = 0L
            for (row in small) for (x in 0 until 8) bits = bits shl 1 or (if (row[x + 1] > row[x]) 1L else 0L)
            return java.lang.Long.toHexString(bits).padStart(16, '0')
        }
    }
}
