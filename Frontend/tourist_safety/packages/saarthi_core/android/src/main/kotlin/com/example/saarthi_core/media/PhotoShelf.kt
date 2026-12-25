package com.example.saarthi_core.media

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayOutputStream

/**
 * The photos and videos of the days of a trip, as this phone keeps them, and what each file says about itself. Nothing is copied and
 * nothing leaves the phone from here.
 */
internal object PhotoShelf {
    private fun has(context: Context, what: String) = context.checkSelfPermission(what) == PackageManager.PERMISSION_GRANTED

    /** "all", "some" (the person chose which) or "none"; [place]: whether a photo's own place may be read. It can change at any time. */
    fun access(context: Context): Map<String, Any?> {
        val all = if (Build.VERSION.SDK_INT >= 33) {
            has(context, Manifest.permission.READ_MEDIA_IMAGES) || has(context, Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            has(context, Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        val some = Build.VERSION.SDK_INT >= 34 && has(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        return mapOf(
            "photos" to if (all) "all" else if (some) "some" else "none",
            "place" to (Build.VERSION.SDK_INT < 29 || has(context, Manifest.permission.ACCESS_MEDIA_LOCATION)),
        )
    }

    private val files: Uri = MediaStore.Files.getContentUri("external")

    /** What was taken between two moments (ms), the newest first. A file without a time of its own goes by when it came to the phone. */
    fun list(context: Context, from: Long, until: Long, limit: Int): List<Map<String, Any?>> {
        val columns = buildList {
            addAll(listOf("_id", "media_type", "mime_type", "datetaken", "date_added", "date_modified", "width", "height", "_size", "_display_name"))
            if (Build.VERSION.SDK_INT >= 29) addAll(listOf("relative_path", "orientation", "duration")) else add("_data")
            if (Build.VERSION.SDK_INT >= 30) addAll(listOf("is_favorite", "generation_modified"))
        }
        val where = "media_type IN (1, 3) AND ((datetaken BETWEEN ? AND ?) OR (COALESCE(datetaken, 0) = 0 AND date_added BETWEEN ? AND ?))"
        val args = arrayOf("$from", "$until", "${from / 1000}", "${until / 1000}")
        val out = ArrayList<Map<String, Any?>>()
        context.contentResolver.query(files, columns.toTypedArray(), where, args, "date_added DESC")?.use { c ->
            fun text(name: String) = c.getColumnIndex(name).takeIf { it >= 0 && !c.isNull(it) }?.let(c::getString)
            fun number(name: String) = c.getColumnIndex(name).takeIf { it >= 0 && !c.isNull(it) }?.let(c::getLong)
            while (c.moveToNext() && out.size < limit) {
                val id = number("_id") ?: continue
                val film = number("media_type") == 3L
                out += mapOf(
                    "id" to id,
                    "film" to film,
                    "uri" to ContentUris.withAppendedId(
                        if (film) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id,
                    ).toString(),
                    "mime" to text("mime_type"),
                    "taken" to number("datetaken")?.takeIf { it > 0 },
                    "added" to number("date_added")?.times(1000),
                    "changed" to (number("generation_modified") ?: number("date_modified")),
                    "width" to number("width"),
                    "height" to number("height"),
                    "turn" to number("orientation"),
                    "bytes" to number("_size"),
                    "ms" to number("duration"),
                    "folder" to (text("relative_path") ?: text("_data")?.substringBeforeLast('/')),
                    "name" to text("_display_name"),
                    "liked" to (number("is_favorite") == 1L),
                )
            }
        }
        return out
    }

    private val WORDS = mapOf(
        "time" to ExifInterface.TAG_DATETIME_ORIGINAL, "zone" to ExifInterface.TAG_OFFSET_TIME_ORIGINAL, "make" to ExifInterface.TAG_MAKE,
        "camera" to ExifInterface.TAG_MODEL, "lens" to ExifInterface.TAG_LENS_MODEL, "software" to ExifInterface.TAG_SOFTWARE,
        "gpsDay" to ExifInterface.TAG_GPS_DATESTAMP, "gpsTime" to ExifInterface.TAG_GPS_TIMESTAMP,
    )
    private val NUMBERS = mapOf(
        "aperture" to ExifInterface.TAG_F_NUMBER, "shutter" to ExifInterface.TAG_EXPOSURE_TIME, "iso" to ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY,
        "focal" to ExifInterface.TAG_FOCAL_LENGTH, "focal35" to ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM, "flash" to ExifInterface.TAG_FLASH,
        "heading" to ExifInterface.TAG_GPS_IMG_DIRECTION, "off" to ExifInterface.TAG_GPS_H_POSITIONING_ERROR,
        "scene" to ExifInterface.TAG_SCENE_CAPTURE_TYPE, "turn" to ExifInterface.TAG_ORIENTATION,
    )

    /** Everything a file carries about how, when and where it was made. */
    fun facts(context: Context, uri: Uri, film: Boolean): Map<String, Any?> = if (film) film(context, uri) else photo(context, uri)

    private fun photo(context: Context, uri: Uri): Map<String, Any?> {
        // Android takes the place out of the file unless the original is asked for, which needs the person's yes.
        val whole = Build.VERSION.SDK_INT >= 29 && has(context, Manifest.permission.ACCESS_MEDIA_LOCATION)
        val stream = try {
            context.contentResolver.openInputStream(if (whole) MediaStore.setRequireOriginal(uri) else uri)
        } catch (_: Exception) {
            context.contentResolver.openInputStream(uri)
        } ?: return emptyMap()
        val exif = stream.use(::ExifInterface)
        val out = HashMap<String, Any?>()
        for ((k, tag) in WORDS) exif.getAttribute(tag)?.trim()?.takeIf(String::isNotEmpty)?.let { out[k] = it }
        for ((k, tag) in NUMBERS) exif.getAttributeDouble(tag, Double.NaN).takeIf { !it.isNaN() }?.let { out[k] = it }
        exif.latLong?.let { (lat, lng) -> if (lat != 0.0 || lng != 0.0) { out["lat"] = lat; out["lng"] = lng } }
        val more = exif.getAttributeBytes(ExifInterface.TAG_XMP)?.toString(Charsets.UTF_8).orEmpty()
        out["pano"] = "GPano:" in more
        out["hdr"] = "hdrgm:" in more || "hdr-gain-map" in more
        out["burst"] = Regex("""BurstI[dD](?:>|=")([^<"]{4,64})""").find(more)?.groupValues?.get(1)
        return out
    }

    private fun film(context: Context, uri: Uri): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(context, uri)
            fun word(key: Int) = r.extractMetadata(key)?.trim()?.takeIf(String::isNotEmpty)
            val at = word(MediaMetadataRetriever.METADATA_KEY_LOCATION)?.let { Regex("""([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)""").find(it) }
            mapOf(
                "utc" to word(MediaMetadataRetriever.METADATA_KEY_DATE),
                "ms" to word(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull(),
                "width" to word(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toLongOrNull(),
                "height" to word(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toLongOrNull(),
                "degrees" to word(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toLongOrNull(),
                "sound" to (word(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"),
                "fps" to word(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toDoubleOrNull(),
                "lat" to at?.groupValues?.get(1)?.toDoubleOrNull(),
                "lng" to at?.groupValues?.get(2)?.toDoubleOrNull(),
            )
        } finally {
            r.release()
        }
    }

    /** A photo upright, its longer side at most [side], as a JPEG without anything it carried; of a video the moment [atMs]. */
    fun picture(context: Context, uri: Uri, film: Boolean, side: Int, atMs: Long = 0): ByteArray? {
        val bitmap = bitmap(context, uri, film, side, atMs) ?: return null
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }

    fun bitmap(context: Context, uri: Uri, film: Boolean, side: Int, atMs: Long = 0): Bitmap? =
        if (film) moment(context, uri, side, atMs) else upright(context, uri, side)

    private fun upright(context: Context, uri: Uri, side: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= 28) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, info, _ ->
                val k = side.toFloat() / maxOf(info.size.width, info.size.height)
                if (k < 1) d.setTargetSize(maxOf(1, (info.size.width * k).toInt()), maxOf(1, (info.size.height * k).toInt()))
                d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        }
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, size) }
        val coarse = BitmapFactory.Options().apply {
            inSampleSize = generateSequence(1) { it * 2 }.first { maxOf(size.outWidth, size.outHeight) / (it * 2) < side }
        }
        val raw = context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, coarse) } ?: return null
        val exif = context.contentResolver.openInputStream(uri)?.use(::ExifInterface)
        val k = minOf(1f, side.toFloat() / maxOf(raw.width, raw.height))
        val turn = Matrix().apply {
            postScale(if (exif?.isFlipped == true) -k else k, k)
            postRotate((exif?.rotationDegrees ?: 0).toFloat())
        }
        return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, turn, true).also { if (it !== raw) raw.recycle() }
    }

    private fun moment(context: Context, uri: Uri, side: Int, atMs: Long): Bitmap? {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(context, uri)
            val whole = r.getFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
            val k = side.toFloat() / maxOf(whole.width, whole.height)
            if (k >= 1) whole else Bitmap.createScaledBitmap(whole, maxOf(1, (whole.width * k).toInt()), maxOf(1, (whole.height * k).toInt()), true).also { whole.recycle() }
        } finally {
            r.release()
        }
    }
}
