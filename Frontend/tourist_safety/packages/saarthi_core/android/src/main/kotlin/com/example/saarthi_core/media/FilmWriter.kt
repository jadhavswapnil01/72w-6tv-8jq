package com.example.saarthi_core.media

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Turns drawn frames into an MP4 (H.264, with a sound track when there is one). Frames come one after the other as RGBA pixels; the
 * graphics chip turns them into what the encoder wants. All calls come from one thread: the graphics context belongs to it.
 */
internal class FilmWriter(private val path: String, private val width: Int, private val height: Int, private val fps: Int, bitrate: Int, music: String?) {
    private val codec: MediaCodec
    private val surface: Surface
    private val stage: Stage
    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val info = MediaCodec.BufferInfo()
    private val sound = music?.let(::Sound)
    private var film = -1
    private var song = -1
    private var frames = 0L

    init {
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
        }
        // The name is asked for first: a phone without an encoder of this size says so here and not in the middle of the film.
        val plain = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height)
        val name = MediaCodecList(MediaCodecList.REGULAR_CODECS).findEncoderForFormat(plain) ?: error("no encoder for $width x $height")
        codec = MediaCodec.createByCodecName(name)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        surface = codec.createInputSurface()
        codec.start()
        stage = Stage(surface, width, height)
    }

    fun frame(pixels: ByteArray) {
        require(pixels.size == width * height * 4) { "a frame of ${pixels.size} bytes" }
        drain(false)
        stage.show(ByteBuffer.wrap(pixels), frames * 1_000_000_000L / fps)
        frames++
    }

    /** The whole file, or an error; never half of one. */
    fun finish() {
        try {
            check(frames > 0) { "no frame" }
            drain(true)
            muxer.stop()
        } catch (e: Exception) {
            free()
            File(path).delete()
            throw e
        }
        free()
    }

    fun cancel() {
        free()
        File(path).delete()
    }

    private var freed = false

    private fun free() {
        if (freed) return
        freed = true
        for (step in listOf<() -> Unit>({ codec.stop() }, codec::release, stage::free, surface::release, { sound?.free() }, muxer::release)) {
            try {
                step()
            } catch (_: Exception) {
            }
        }
    }

    private fun drain(end: Boolean) {
        if (end) codec.signalEndOfInputStream()
        while (true) {
            val i = codec.dequeueOutputBuffer(info, if (end) 10_000L else 0L)
            if (i == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (end) continue else return
            }
            if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                film = muxer.addTrack(codec.outputFormat)
                sound?.let { song = muxer.addTrack(it.format) }
                muxer.start()
                continue
            }
            if (i < 0) continue
            val data = codec.getOutputBuffer(i)!!
            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                data.position(info.offset).limit(info.offset + info.size)
                muxer.writeSampleData(film, data, info)
                sound?.until(info.presentationTimeUs) { d, about -> muxer.writeSampleData(song, d, about) }
            }
            codec.releaseOutputBuffer(i, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
        }
    }

    /** A track of AAC, taken over as it is. */
    private class Sound(path: String) {
        private val from = MediaExtractor().apply { setDataSource(path) }
        val format: MediaFormat
        private val data = ByteBuffer.allocateDirect(256 * 1024)
        private val about = MediaCodec.BufferInfo()

        init {
            val track = (0 until from.trackCount).first { from.getTrackFormat(it).getString(MediaFormat.KEY_MIME) == MediaFormat.MIMETYPE_AUDIO_AAC }
            format = from.getTrackFormat(track)
            from.selectTrack(track)
        }

        fun until(us: Long, write: (ByteBuffer, MediaCodec.BufferInfo) -> Unit) {
            while (from.sampleTime in 0..us) {
                val size = from.readSampleData(data, 0)
                if (size < 0) return
                about.set(0, size, from.sampleTime, MediaCodec.BUFFER_FLAG_KEY_FRAME)
                write(data, about)
                from.advance()
            }
        }

        fun free() = from.release()
    }

    /** One picture that fills the encoder's surface. */
    private class Stage(surface: Surface, private val width: Int, private val height: Int) {
        private val display: EGLDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        private val context: EGLContext
        private val target: EGLSurface
        private val corners = floats(-1f, -1f, 0f, 1f, 1f, -1f, 1f, 1f, -1f, 1f, 0f, 0f, 1f, 1f, 1f, 0f)

        init {
            val v = IntArray(2)
            check(EGL14.eglInitialize(display, v, 0, v, 1)) { "no EGL" }
            val want = intArrayOf(
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL_RECORDABLE, 1, EGL14.EGL_NONE,
            )
            val found = arrayOfNulls<EGLConfig>(1)
            check(EGL14.eglChooseConfig(display, want, 0, found, 0, 1, v, 0) && v[0] > 0) { "no EGL config" }
            context = EGL14.eglCreateContext(display, found[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
            target = EGL14.eglCreateWindowSurface(display, found[0], surface, intArrayOf(EGL14.EGL_NONE), 0)
            check(EGL14.eglMakeCurrent(display, target, target, context)) { "no EGL surface" }
            val program = GLES20.glCreateProgram()
            GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER, "attribute vec4 a; varying vec2 v; void main() { gl_Position = vec4(a.xy, 0.0, 1.0); v = a.zw; }"))
            GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER, "precision mediump float; varying vec2 v; uniform sampler2D s; void main() { gl_FragColor = vec4(texture2D(s, v).rgb, 1.0); }"))
            GLES20.glLinkProgram(program)
            GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, v, 0)
            check(v[0] == 1) { GLES20.glGetProgramInfoLog(program) }
            GLES20.glUseProgram(program)
            GLES20.glGenTextures(1, v, 0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, v[0])
            for ((k, x) in listOf(
                GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR, GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR,
                GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE, GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE,
            )) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, k, x)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, width, height, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null)
            val a = GLES20.glGetAttribLocation(program, "a")
            GLES20.glEnableVertexAttribArray(a)
            GLES20.glVertexAttribPointer(a, 4, GLES20.GL_FLOAT, false, 0, corners)
            GLES20.glViewport(0, 0, width, height)
        }

        fun show(pixels: ByteBuffer, ns: Long) {
            GLES20.glTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            EGLExt.eglPresentationTimeANDROID(display, target, ns)
            check(EGL14.eglSwapBuffers(display, target)) { "the encoder took no frame" }
        }

        fun free() {
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display, target)
            EGL14.eglDestroyContext(display, context)
            EGL14.eglReleaseThread()
            // The display is shared with the app's own drawing: it is not ended here.
        }

        private fun shader(kind: Int, text: String): Int {
            val s = GLES20.glCreateShader(kind)
            GLES20.glShaderSource(s, text)
            GLES20.glCompileShader(s)
            val ok = IntArray(1)
            GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0)
            check(ok[0] == 1) { GLES20.glGetShaderInfoLog(s) }
            return s
        }

        private fun floats(vararg v: Float) = ByteBuffer.allocateDirect(v.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(v).position(0) }

        private companion object {
            const val EGL_RECORDABLE = 0x3142
        }
    }
}
