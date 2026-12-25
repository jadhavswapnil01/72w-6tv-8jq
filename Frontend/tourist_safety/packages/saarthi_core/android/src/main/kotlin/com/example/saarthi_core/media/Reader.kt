package com.example.saarthi_core.media

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.nio.LongBuffer

/**
 * Our own Reader for messages (training/phone.py): what is asked, which kind of place, whether somebody is in danger. The file carries
 * its own words; a message is cut into them in Dart (features/ai/reader/pieces.dart).
 */
internal class Reader private constructor(private val env: OrtEnvironment, private val session: OrtSession) : AutoCloseable {
    /** What the file says about itself: "words" and "labels". */
    val about: Map<String, String> = session.metadata.customMetadata

    /** One row of numbers for each thing it reads. [mine]: 1 for the pieces of the message, 0 for what was said before. */
    fun read(ids: LongArray, mine: LongArray): Map<String, FloatArray> {
        val shape = longArrayOf(1, ids.size.toLong())
        fun tensor(v: LongArray) = OnnxTensor.createTensor(env, LongBuffer.wrap(v), shape)
        return tensor(ids).use { i ->
            tensor(LongArray(ids.size) { 1 }).use { all ->
                tensor(mine).use { m ->
                    session.run(mapOf("input_ids" to i, "attention_mask" to all, "message" to m)).use { got ->
                        got.associate { (name, v) -> name to (v as OnnxTensor).floatBuffer.let { b -> FloatArray(b.remaining()).also(b::get) } }
                    }
                }
            }
        }
    }

    override fun close() = session.close()

    companion object {
        /** Null where the phone cannot run it (a 32-bit one) or the file is not whole. */
        fun open(path: String): Reader? = runCatching {
            val env = OrtEnvironment.getEnvironment()
            OrtSession.SessionOptions().use { o ->
                o.setIntraOpNumThreads(2)
                Reader(env, env.createSession(path, o))
            }
        }.getOrNull()
    }
}
