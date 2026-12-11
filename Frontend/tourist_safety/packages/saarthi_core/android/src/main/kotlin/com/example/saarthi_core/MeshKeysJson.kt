package com.example.saarthi_core

import com.example.saarthi_core.mesh.MeshIdentity
import com.example.saarthi_core.mesh.MeshPeer
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Base64

/** Mesh keys as stored in [CoreStore]; anything unreadable reads as "no keys". */
internal object MeshKeysJson {
    private val enc = Base64.getEncoder()
    private val dec = Base64.getDecoder()

    fun identity(id: MeshIdentity): String = JSONObject()
        .put("meshId", id.meshId).put("meshKey", enc.encodeToString(id.meshKey)).put("releaseKey", enc.encodeToString(id.releaseKey))
        .toString()

    fun identity(text: String?): MeshIdentity? = read(text) {
        val o = JSONObject(it)
        MeshIdentity(o.getInt("meshId"), dec.decode(o.getString("meshKey")), dec.decode(o.getString("releaseKey")))
    }

    fun peers(peers: List<MeshPeer>): String = JSONArray(peers.map {
        JSONObject().put("meshId", it.meshId).put("meshKey", enc.encodeToString(it.meshKey))
            .put("touristId", it.touristId).put("name", it.name)
    }).toString()

    fun peers(text: String?): List<MeshPeer> = read(text) { t ->
        val a = JSONArray(t)
        (0 until a.length()).map { a.getJSONObject(it) }.map {
            MeshPeer(it.getInt("meshId"), dec.decode(it.getString("meshKey")), it.getString("touristId"), it.getString("name"))
        }
    } ?: emptyList()

    private fun <T> read(text: String?, parse: (String) -> T): T? {
        if (text.isNullOrBlank()) return null
        return try {
            parse(text)
        } catch (e: JSONException) {
            null
        } catch (e: IllegalArgumentException) {
            null
        }
    }
}
