package com.example.saarthi_core.media

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.graphics.Bitmap
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write
import kotlin.math.sqrt

/**
 * The small model that puts photos and words into one space (TinyCLIP, a file the app downloads): what is close together there means the
 * same. It says nothing itself; what a photo is close to is worked out in Dart (features/flex/small_eyes.dart).
 */
internal class Eyes private constructor(private val env: OrtEnvironment, private val session: OrtSession) : AutoCloseable {
    /** A photo as [SIZE] numbers of length one. */
    fun see(photo: Bitmap): FloatArray = ask(pixels(photo), NOTHING, "image_embeds")

    /** Words, already turned into the model's own numbers for them. */
    fun read(ids: LongArray): FloatArray = ask(floats(3 * SIDE * SIDE), ids, "text_embeds")

    /** The file holds both halves and wants both filled; only the asked one is given back. */
    private fun ask(photo: FloatBuffer, ids: LongArray, wanted: String): FloatArray {
        val words = longArrayOf(1, ids.size.toLong())
        return OnnxTensor.createTensor(env, photo, longArrayOf(1, 3, SIDE.toLong(), SIDE.toLong())).use { p ->
            OnnxTensor.createTensor(env, LongBuffer.wrap(ids), words).use { i ->
                OnnxTensor.createTensor(env, LongBuffer.wrap(LongArray(ids.size) { 1 }), words).use { m ->
                    session.run(mapOf("pixel_values" to p, "input_ids" to i, "attention_mask" to m), setOf(wanted)).use { got ->
                        val v = FloatArray(SIZE).also { (got[0] as OnnxTensor).floatBuffer.get(it) }
                        val length = sqrt(v.fold(0.0) { s, x -> s + x * x }).toFloat()
                        if (length > 0) FloatArray(SIZE) { v[it] / length } else v
                    }
                }
            }
        }
    }

    private fun pixels(photo: Bitmap): FloatBuffer {
        val small = Bitmap.createScaledBitmap(photo, SIDE, SIDE, true)
        val seen = IntArray(SIDE * SIDE).also { small.getPixels(it, 0, SIDE, 0, 0, SIDE, SIDE) }
        if (small !== photo) small.recycle()
        val out = floats(3 * SIDE * SIDE)
        for (c in 0..2) for (p in seen) out.put(((p shr (16 - 8 * c) and 255) / 255f - MEAN[c]) / SPREAD[c])
        out.rewind()
        return out
    }

    private fun floats(n: Int): FloatBuffer = ByteBuffer.allocateDirect(4 * n).order(ByteOrder.nativeOrder()).asFloatBuffer()

    override fun close() = session.close()

    /** The one that is open, or none. It is only closed when nobody looks through it any more. */
    class Holder {
        private val door = ReentrantReadWriteLock()
        private var eyes: Eyes? = null
        private var file: String? = null

        fun open(path: String): Boolean = door.write {
            if (eyes == null || file != path) {
                eyes?.close()
                eyes = Eyes.open(path)
                file = path
            }
            eyes != null
        }

        fun <T> use(ask: (Eyes) -> T): T? = door.read { eyes?.let(ask) }

        fun close() = door.write {
            eyes?.close()
            eyes = null
        }
    }

    companion object {
        const val SIDE = 224
        const val SIZE = 512
        private val MEAN = floatArrayOf(0.48145466f, 0.4578275f, 0.40821073f)
        private val SPREAD = floatArrayOf(0.26862954f, 0.26130258f, 0.27577711f)

        /** A beginning and an end with nothing between. */
        private val NOTHING = longArrayOf(49406, 49407)

        /** Null where the phone cannot run it (a 32-bit one) or the file is not whole. */
        fun open(path: String): Eyes? = runCatching {
            val env = OrtEnvironment.getEnvironment()
            // Two photos are looked at side by side: two cores each leave the rest to the screen.
            OrtSession.SessionOptions().use { o ->
                o.setIntraOpNumThreads(2)
                Eyes(env, env.createSession(path, o))
            }
        }.getOrNull()
    }
}
