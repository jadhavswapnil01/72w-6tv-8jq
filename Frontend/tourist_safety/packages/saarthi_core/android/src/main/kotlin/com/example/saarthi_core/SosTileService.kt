package com.example.saarthi_core

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.example.saarthi_core.mesh.MeshRuntime

/** Quick Settings tile: one tap and the app opens on the SOS countdown (cancel within 5 s). */
class SosTileService : TileService() {
    override fun onStartListening() {
        val tile = qsTile ?: return
        val on = MeshRuntime.peek()?.ownSos() != null
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = getString(R.string.saarthi_core_tile_label)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = getString(if (on) R.string.saarthi_core_tile_on else R.string.saarthi_core_tile_idle)
        }
        tile.updateTile()
    }

    override fun onClick() {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://sos/countdown"))
            .setPackage(packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(
                    PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT),
                )
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(intent)
            }
        }
        if (isLocked) unlockAndRun { open() } else open()
    }
}
