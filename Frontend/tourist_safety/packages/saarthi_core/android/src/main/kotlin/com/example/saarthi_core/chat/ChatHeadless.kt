package com.example.saarthi_core.chat

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Chat without the app's screen: a Flutter engine with no UI that runs the app's `chatHeadlessMain` (Dart). The
 * keys and the database live in Dart, so with the screen swiped away a message fetched over Bluetooth could not
 * be opened: no real notification, no name, no "delivered" back to the sender. This engine opens them, notifies,
 * acknowledges, and answers notification replies. It stops as soon as the app's own screen attaches.
 */
object ChatHeadless {
    private const val TAG = "SaarthiChat"
    private const val ENTRYPOINT = "chatHeadlessMain"
    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var engine: FlutterEngine? = null

    val running: Boolean get() = engine != null

    /** Starts the headless engine (idempotent). False if it could not start. */
    fun start(context: Context): Boolean {
        if (engine != null) return true
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { start(context) }
            return true
        }
        return try {
            val app = context.applicationContext
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)
            val e = FlutterEngine(app)
            engine = e
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), ENTRYPOINT))
            Log.i(TAG, "chat: headless engine started (the app's screen is closed)")
            true
        } catch (t: Throwable) {
            engine = null
            Log.w(TAG, "chat: headless engine could not start: ${t.message}")
            false
        }
    }

    fun stop() {
        val e = engine ?: return
        engine = null
        main.post {
            try {
                e.destroy()
                Log.i(TAG, "chat: headless engine stopped (the app's screen is back)")
            } catch (t: Throwable) {
                Log.w(TAG, "chat: headless engine stop failed: ${t.message}")
            }
        }
    }
}
