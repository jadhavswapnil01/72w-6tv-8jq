package com.example.saarthi_core.media

import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write

/** A model that is open, or none. It is only closed when nobody uses it any more. */
internal class Held<T : AutoCloseable>(private val load: (String) -> T?) {
    private val door = ReentrantReadWriteLock()
    private var it: T? = null
    private var file: String? = null

    /** False where the phone cannot run it or the file is not whole. */
    fun open(path: String): Boolean = door.write {
        if (it == null || file != path) {
            it?.close()
            it = load(path)
            file = path
        }
        it != null
    }

    fun <R> use(ask: (T) -> R): R? = door.read { it?.let(ask) }

    fun close() = door.write {
        it?.close()
        it = null
    }
}
