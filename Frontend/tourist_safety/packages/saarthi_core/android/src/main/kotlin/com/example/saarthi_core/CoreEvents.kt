package com.example.saarthi_core

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.example.saarthi_core.chat.ChatHeadless
import com.example.saarthi_core.mesh.ChatInboxNotifier

/**
 * The event stream to Dart. Safe to call from any thread; drops events while nobody listens. Every Flutter engine
 * (the app's screen, the headless chat engine) gets its own handler ([forEngine]): a single shared sink stayed set
 * after the app's screen was swiped away, so messages from phones nearby went to a dead engine and nobody heard.
 */
internal object CoreEvents {
    private val main = Handler(Looper.getMainLooper())
    private val sinks = LinkedHashMap<CoreEventsStreamHandler, PigeonEventSink<CoreEvent>>()

    @Volatile
    private var appContext: Context? = null

    /** Call from the plugin's onAttachedToEngine AND from every service's onCreate (guardian, mesh). */
    fun attach(context: Context) {
        appContext = context.applicationContext
    }

    /** A handler for one engine's event channel; [release] it when that engine detaches. */
    fun forEngine(): CoreEventsStreamHandler = object : CoreEventsStreamHandler() {
        override fun onListen(p0: Any?, sink: PigeonEventSink<CoreEvent>) {
            synchronized(sinks) { sinks[this] = sink }
        }

        override fun onCancel(p0: Any?) {
            release(this)
        }
    }

    fun release(handler: CoreEventsStreamHandler) {
        synchronized(sinks) { sinks.remove(handler) }
    }

    /** Some Dart code is listening (the app, or the headless chat engine). */
    val listening: Boolean get() = synchronized(sinks) { sinks.isNotEmpty() }

    fun emit(event: CoreEvent) {
        main.post {
            val now = synchronized(sinks) { sinks.values.toList() }
            now.forEach { it.success(event) }
        }
    }

    fun status(status: GuardianStatus) = emit(CoreEvent(type = CoreEventType.STATUS, status = status))

    fun score(score: SafetyScoreSnapshot) = emit(CoreEvent(type = CoreEventType.SCORE, score = score))

    fun estimate(estimate: LocationEstimate) = emit(CoreEvent(type = CoreEventType.ESTIMATE, estimate = estimate))

    fun log(message: String) = emit(CoreEvent(type = CoreEventType.LOG, message = message))

    /** Live sharing run by the service: "sent", "failed" or "ended". */
    fun liveShare(message: String) = emit(CoreEvent(type = CoreEventType.LIVE_SHARE, message = message))

    /**
     * Chat envelopes arrived from phones nearby: Dart drains them. With no Dart listening (the app's screen is
     * gone), the headless chat engine starts and drains them (real notification, names, acks); only if it cannot
     * start does a generic "message nearby" notification say something is waiting.
     */
    fun chatInbox(): Boolean {
        val heard = listening
        if (!heard) appContext?.let { ctx ->
            if (!ChatHeadless.start(ctx)) ChatInboxNotifier.notifyHeadless(ctx)
        }
        emit(CoreEvent(type = CoreEventType.CHAT_INBOX))
        return heard
    }

    fun mesh(info: MeshInfo) = emit(CoreEvent(type = CoreEventType.MESH, mesh = info))

    fun reach(state: ReachState) = emit(CoreEvent(type = CoreEventType.REACH, reach = state))

    /** A tag heard in a phone's chat beacon (spec §5.21): Dart knows whose it is. */
    fun beaconTag(tag: ByteArray, rssi: Int) = emit(CoreEvent(type = CoreEventType.BEACON_TAG, tag = tag, rssi = rssi.toLong()))
}
