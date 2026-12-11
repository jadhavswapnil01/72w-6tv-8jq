package com.example.saarthi_core.chat

import android.content.Context
import android.util.AtomicFile
import java.io.File
import java.io.IOException

/** The chat mailbox on disk: `files/chat_mailbox.json`, written whole and atomically (at most ~1.2 MB). */
class ChatMailboxStore(context: Context) {
    private val file = AtomicFile(File(context.filesDir, "chat_mailbox.json"))

    fun load(): ChatMailboxState = try {
        ChatMailboxJson.decode(String(file.readFully(), Charsets.UTF_8))
    } catch (e: IOException) {
        ChatMailboxState()
    }

    @Synchronized
    fun save(state: ChatMailboxState) {
        val out = try {
            file.startWrite()
        } catch (e: IOException) {
            return
        }
        try {
            out.write(ChatMailboxJson.encode(state).toByteArray(Charsets.UTF_8))
            file.finishWrite(out)
        } catch (e: IOException) {
            file.failWrite(out)
        }
    }
}
