package com.example.saarthi_core.media

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.Executors

/** Photos in, pictures and films out (saarthi_core/media). A film has a thread of its own, because its graphics context belongs to one. */
internal class MediaChannel(private val context: Context, messenger: BinaryMessenger) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val projector = Executors.newSingleThreadExecutor { Thread(it, "saarthi-film") }.asCoroutineDispatcher()
    private var film: FilmWriter? = null
    private val eyes = PhotoEyes()
    private val reader = Held(Reader::open)

    /** The screen, while there is one: a film is only drawn while it is on. */
    var activity: Activity? = null

    private val channel = MethodChannel(messenger, "saarthi_core/media").also { c ->
        c.setMethodCallHandler { call, result ->
            scope.launch {
                try {
                    result.success(answer(call))
                } catch (_: NoSuchMethodException) {
                    result.notImplemented()
                } catch (e: Throwable) {            // also OutOfMemoryError: a picture that is too large is said, not the end of the app
                    result.error("media", "${e.javaClass.simpleName}: ${e.message}", null)
                }
            }
        }
    }

    private suspend fun answer(call: MethodCall): Any? {
        fun long(name: String) = call.argument<Number>(name)!!.toLong()
        fun int(name: String) = call.argument<Number>(name)!!.toInt()
        fun text(name: String) = call.argument<String>(name)!!
        // Not call.argument: that throws where a call carries one bare value, as the frames of a film do.
        val film = (call.arguments as? Map<*, *>)?.get("film") == true
        return when (call.method) {
            "access" -> PhotoShelf.access(context)
            "there" -> MediaOut.there(context, call.argument<List<String>>("apps")!!)
            "send" -> MediaOut.send(context, text("app"), call.argument<List<String>>("paths")!!, text("mime"))
            "list" -> withContext(Dispatchers.IO) { PhotoShelf.list(context, long("from"), long("until"), int("limit")) }
            "facts" -> withContext(Dispatchers.IO) { PhotoShelf.facts(context, Uri.parse(text("uri")), film) }
            "picture" -> withContext(Dispatchers.IO) {
                PhotoShelf.picture(context, Uri.parse(text("uri")), film, int("side"), call.argument<Number>("at")?.toLong() ?: 0)
            }
            "look" -> withContext(Dispatchers.Default) { eyes.look(context, Uri.parse(text("uri")), film, call.argument<Number>("at")?.toLong() ?: 0) }
            "eyes.open" -> withContext(Dispatchers.IO) { eyes.small.open(text("path")) }
            "eyes.read" -> withContext(Dispatchers.Default) { eyes.small.use { it.read(call.argument<LongArray>("ids")!!) } }
            "eyes.close" -> withContext(Dispatchers.IO) { eyes.small.close() }.let { null }
            "reader.open" -> withContext(Dispatchers.IO) { if (reader.open(text("path"))) reader.use { it.about } else null }
            "reader.read" -> withContext(Dispatchers.Default) {
                reader.use { it.read(call.argument<LongArray>("ids")!!, call.argument<LongArray>("mine")!!) }
            }
            "reader.close" -> withContext(Dispatchers.IO) { reader.close() }.let { null }
            "jpeg" -> withContext(Dispatchers.IO) { MediaOut.jpeg(call.argument<ByteArray>("pixels")!!, int("width"), int("height"), text("path"), int("quality")) }.let { null }
            "keep" -> withContext(Dispatchers.IO) { MediaOut.keep(context, text("path"), text("name"), text("mime")) }
            "print" -> activity?.let { PrintOut.open(it, text("path"), text("name"), int("pages")) } ?: false
            "room" -> context.cacheDir.usableSpace
            "awake" -> activity?.window?.run {
                if (call.arguments == true) addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }.let { null }
            "song.hear" -> withContext(Dispatchers.Default) { Song.hear(text("path")) }
            "song.cut" -> withContext(Dispatchers.Default) {
                Song.cut(text("path"), call.argument<Number>("from")!!.toDouble(), call.argument<Number>("seconds")!!.toDouble(), text("to"))
            }.let { null }
            "film.start" -> withContext(projector) {
                this@MediaChannel.film?.cancel()
                this@MediaChannel.film = FilmWriter(text("path"), int("width"), int("height"), int("fps"), int("bitrate"), call.argument<String>("music"))
            }.let { null }
            "film.frame" -> withContext(projector) { checkNotNull(this@MediaChannel.film) { "no film" }.frame(call.arguments as ByteArray) }.let { null }
            "film.finish" -> withContext(projector) {
                val it = checkNotNull(this@MediaChannel.film) { "no film" }
                this@MediaChannel.film = null
                it.finish()
            }.let { null }
            "film.cancel" -> withContext(projector) {
                this@MediaChannel.film?.cancel()
                this@MediaChannel.film = null
            }.let { null }
            else -> throw NoSuchMethodException(call.method)
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        scope.cancel()
        projector.executor.execute { film?.cancel() }
        projector.close()
        eyes.close()
        reader.close()
    }
}
