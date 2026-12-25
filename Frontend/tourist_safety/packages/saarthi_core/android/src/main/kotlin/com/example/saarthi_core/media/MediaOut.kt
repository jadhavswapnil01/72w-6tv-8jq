package com.example.saarthi_core.media

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File
import java.nio.ByteBuffer

/** What was made goes out from here: into a file, into the gallery, to another app. The files carry pixels and nothing else. */
internal object MediaOut {
    /** Drawn pixels (RGBA, row by row) as a JPEG. A bitmap knows no place, no camera and no time, so the file has none. */
    fun jpeg(pixels: ByteArray, width: Int, height: Int, path: String, quality: Int) {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(pixels))
        File(path).outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }
        bitmap.recycle()
    }

    /** Into the gallery, a PDF into Downloads, folder "Saarthi". False on phones before Android 10, where that needs a permission: there the share sheet saves. */
    fun keep(context: Context, path: String, name: String, mime: String): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        val volume = MediaStore.VOLUME_EXTERNAL_PRIMARY
        val (shelf, folder) = when {
            mime.startsWith("video/") -> MediaStore.Video.Media.getContentUri(volume) to "Movies/Saarthi"
            mime.startsWith("image/") -> MediaStore.Images.Media.getContentUri(volume) to "Pictures/Saarthi"
            else -> MediaStore.Downloads.getContentUri(volume) to "Download/Saarthi"
        }
        val about = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val at = context.contentResolver.insert(shelf, about) ?: return false
        return try {
            context.contentResolver.openOutputStream(at)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } }
            context.contentResolver.update(at, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            true
        } catch (e: Exception) {
            context.contentResolver.delete(at, null, null)
            throw e
        }
    }

    /** Which of these apps are on the phone. */
    fun there(context: Context, apps: List<String>): List<String> = apps.filter {
        try {
            context.packageManager.getPackageInfo(it, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    /** Hands files to one app. False when it is not there or does not take them. */
    fun send(context: Context, app: String, paths: List<String>, mime: String): Boolean {
        val uris = paths.map { FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", File(it)) }
        val intent = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE).setType(mime).setPackage(app)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        if (uris.size == 1) intent.putExtra(Intent.EXTRA_STREAM, uris.first()) else intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList<Uri>(uris))
        return try {
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}
