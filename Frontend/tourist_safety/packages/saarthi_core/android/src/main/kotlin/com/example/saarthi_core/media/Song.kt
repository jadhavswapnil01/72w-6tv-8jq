package com.example.saarthi_core.media

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * A song of theirs. [hear] tells how loud its low, middle and high tones are, a hundred times a second: the app finds the beat in it.
 * [cut] takes a piece out for a film, as AAC. Time is counted in samples: the times of some MP3 files are only estimates.
 */
internal object Song {
    private const val MOST_US = 420_000_000L

    /** Silence an AAC encoder puts in front of the sound. */
    private const val PRIMING = 2048

    fun hear(path: String): Map<String, Any?> {
        var ear: Ear? = null
        decode(path, MOST_US) { data, count, channels, rate, _ ->
            (ear ?: Ear(rate).also { ear = it }).take(data, count, channels)
            true
        }
        val e = checkNotNull(ear) { "no sound in it" }
        return mapOf("seconds" to e.seconds, "low" to e.low.all(), "mid" to e.mid.all(), "high" to e.high.all())
    }

    /** [seconds] from [from] on, fading out at the end. */
    fun cut(path: String, from: Double, seconds: Double, to: String) {
        var out: Aac? = null
        var done = false
        try {
            decode(path, Long.MAX_VALUE) { data, count, channels, rate, at ->
                val first = (from * rate).toLong() + PRIMING
                val last = ((from + seconds) * rate).toLong()
                val a = max(first - at, 0L).toInt()
                val b = min(last - at, count.toLong()).toInt()
                if (b > a) {
                    val two = min(channels, 2)
                    val piece = ShortArray((b - a) * two)
                    val rise = rate / 120
                    val fall = min(rate * 1.2, seconds * rate / 3)
                    for (i in a until b) {
                        val here = at + i
                        val open = min(1.0, (here - first + 1).toDouble() / rise)
                        val left = (last - here) / fall
                        val gain = open * if (left < 1) 0.5 - 0.5 * cos(PI * left) else 1.0
                        for (c in 0 until two) piece[(i - a) * two + c] = (data[i * channels + c] * gain).toInt().toShort()
                    }
                    (out ?: Aac(to, rate, two).also { out = it }).put(piece)
                }
                at + count < last
            }
            checkNotNull(out) { "nothing there" }.finish()
            done = true
        } finally {
            out?.free()
            if (!done) File(to).delete()
        }
    }

    /** Hands over 16 bit samples, piece by piece, with the number of the first one, until [take] wants no more. */
    private fun decode(path: String, untilUs: Long, take: (data: ShortArray, count: Int, channels: Int, rate: Int, at: Long) -> Boolean) {
        val from = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            from.setDataSource(path)
            val track = (0 until from.trackCount).firstOrNull { from.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true } ?: error("no sound in it")
            val format = from.getTrackFormat(track)
            from.selectTrack(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var fine = false
            var fed = false
            var at = 0L
            var data = ShortArray(0)
            val info = MediaCodec.BufferInfo()
            while (true) {
                if (!fed) {
                    val i = codec.dequeueInputBuffer(5_000)
                    if (i >= 0) {
                        val size = from.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            fed = true
                        } else {
                            codec.queueInputBuffer(i, 0, size, from.sampleTime, 0)
                            from.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 5_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    fine = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    continue
                }
                if (o < 0) continue
                var more = true
                if (info.size > 0) {
                    val b = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                    b.position(info.offset).limit(info.offset + info.size)
                    val n = info.size / if (fine) 4 else 2
                    if (data.size < n) data = ShortArray(n)
                    if (fine) {
                        val x = b.asFloatBuffer()
                        for (k in 0 until n) data[k] = (x.get(k).coerceIn(-1f, 1f) * 32767).toInt().toShort()
                    } else {
                        b.asShortBuffer().get(data, 0, n)
                    }
                    more = take(data, n / channels, channels, rate, at)
                    at += n / channels
                }
                codec.releaseOutputBuffer(o, false)
                if (!more || info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0 || at * 1_000_000 / rate > untilUs) return
            }
        } finally {
            for (step in listOf<() -> Unit>({ codec?.stop() }, { codec?.release() }, from::release)) {
                try {
                    step()
                } catch (_: Exception) {
                }
            }
        }
    }

    /** Three bands, each as loud as it is within a hundredth of a second. */
    class Ear(private val rate: Int) {
        val low = Floats()
        val mid = Floats()
        val high = Floats()
        private val a = 1 - exp(-2 * PI * 150 / rate)
        private val b = 1 - exp(-2 * PI * 2000 / rate)
        private var l1 = 0.0
        private var l2 = 0.0
        private var m1 = 0.0
        private var m2 = 0.0
        private var sl = 0.0
        private var sm = 0.0
        private var sh = 0.0
        private var n = 0L
        private var held = 0

        val seconds get() = n.toDouble() / rate

        fun take(data: ShortArray, count: Int, channels: Int) {
            for (i in 0 until count) {
                var x = 0.0
                for (c in 0 until channels) x += data[i * channels + c]
                x /= 32768.0 * channels
                l1 += a * (x - l1)
                l2 += a * (l1 - l2)
                m1 += b * (x - m1)
                m2 += b * (m1 - m2)
                sl += l2 * l2
                sm += (m2 - l2) * (m2 - l2)
                sh += (x - m2) * (x - m2)
                held++
                n++
                if (n * 100 / rate > low.size) {
                    low.add(sqrt(sl / held).toFloat())
                    mid.add(sqrt(sm / held).toFloat())
                    high.add(sqrt(sh / held).toFloat())
                    sl = 0.0
                    sm = 0.0
                    sh = 0.0
                    held = 0
                }
            }
        }
    }

    class Floats {
        private var data = FloatArray(4096)
        var size = 0
            private set

        fun add(x: Float) {
            if (size == data.size) data = data.copyOf(size * 2)
            data[size++] = x
        }

        fun all(): FloatArray = data.copyOf(size)
    }

    /** Samples into a file of AAC. */
    private class Aac(path: String, private val rate: Int, private val channels: Int) {
        private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        private val info = MediaCodec.BufferInfo()
        private var track = -1
        private var at = 0L

        init {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, if (channels == 2) 192_000 else 112_000)
            }
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        }

        fun put(samples: ShortArray) {
            var i = 0
            while (i < samples.size) {
                val b = codec.dequeueInputBuffer(5_000)
                if (b >= 0) {
                    val room = codec.getInputBuffer(b)!!.order(ByteOrder.nativeOrder())
                    room.clear()
                    val n = min(room.remaining() / 2 / channels * channels, samples.size - i)
                    room.asShortBuffer().put(samples, i, n)
                    codec.queueInputBuffer(b, 0, n * 2, at * 1_000_000 / rate, 0)
                    i += n
                    at += n / channels
                }
                drain(false)
            }
        }

        fun finish() {
            while (true) {
                val b = codec.dequeueInputBuffer(5_000)
                if (b >= 0) {
                    codec.queueInputBuffer(b, 0, 0, at * 1_000_000 / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    break
                }
                drain(false)
            }
            drain(true)
            muxer.stop()
        }

        private fun drain(end: Boolean) {
            while (true) {
                val o = codec.dequeueOutputBuffer(info, if (end) 10_000 else 0)
                if (o == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (end) continue else return
                }
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    track = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                    continue
                }
                if (o < 0) continue
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                    val d = codec.getOutputBuffer(o)!!
                    d.position(info.offset).limit(info.offset + info.size)
                    muxer.writeSampleData(track, d, info)
                }
                codec.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }

        fun free() {
            for (step in listOf<() -> Unit>({ codec.stop() }, codec::release, muxer::release)) {
                try {
                    step()
                } catch (_: Exception) {
                }
            }
        }
    }
}
