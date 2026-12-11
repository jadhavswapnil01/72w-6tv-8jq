package com.example.saarthi_core.mesh

import android.content.Context
import android.util.AtomicFile
import java.io.File
import java.io.IOException

/**
 * The mesh's state on disk: `files/mesh.json`, written whole and atomically. At most 64 sessions
 * and their stops, so a few kilobytes; survives the process being killed mid-SOS.
 */
class MeshStore(context: Context) {
    private val file = AtomicFile(File(context.filesDir, "mesh.json"))

    fun load(): MeshState = try {
        MeshStateJson.decode(String(file.readFully(), Charsets.UTF_8))
    } catch (e: IOException) {
        MeshState.EMPTY
    }

    @Synchronized
    fun save(state: MeshState) {
        val out = try {
            file.startWrite()
        } catch (e: IOException) {
            return
        }
        try {
            out.write(MeshStateJson.encode(state).toByteArray(Charsets.UTF_8))
            file.finishWrite(out)
        } catch (e: IOException) {
            file.failWrite(out)
        }
    }
}
