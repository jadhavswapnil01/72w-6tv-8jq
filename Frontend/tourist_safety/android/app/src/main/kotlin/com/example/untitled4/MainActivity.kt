package com.example.untitled4

import android.content.Intent
import android.content.pm.PackageInfo
import android.os.Bundle
import android.provider.OpenableColumns
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * Flutter host. Native features (guardian, SOS mesh, vibration, system settings) live in the
 * saarthi_core plugin; deep links arrive through app_links.
 *
 * Small channels here. `saarthi/update` installs a downloaded update (see features/update). `saarthi/app_identity`: the package name and signing-certificate SHA-1, which Dart sends as
 * X-Android-Package / X-Android-Cert so the Places key can be restricted to this app. `saarthi/share`: files and
 * text shared into the app ("Add to trip" in another app's Share menu), copied into the cache for the trip import.
 */
class MainActivity : FlutterActivity() {
    private var shareChannel: MethodChannel? = null

    /** The last share not yet taken by Dart (a cold start shares before Dart listens). */
    @Volatile private var pendingShare: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A share is taken once: a recreated activity (rotation, process restore) keeps its intent.
        if (savedInstanceState == null) receiveShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveShare(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saarthi/share").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pendingShare)
                    pendingShare = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saarthi/app_identity")
            .setMethodCallHandler { call, result ->
                if (call.method == "get") result.success(identity()) else result.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saarthi/diag")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "info" -> result.success(mapOf("os" to "Android ${Build.VERSION.RELEASE}", "model" to "${Build.MANUFACTURER} ${Build.MODEL}"))
                    "logcat" -> Thread {
                        val lines = ownLogLines()
                        runOnUiThread { result.success(lines) }
                    }.start()
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saarthi/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls())
                    "openInstallSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success(null)
                    }
                    "install" -> result.success(install(call.argument<String>("path")))
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Copies what another app shared (its content:// grants last only as long as this activity) into
     * cache/shared, then hands Dart the paths. At most 10 files of up to 20 MB; the import checks the rest.
     */
    private fun receiveShare(intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND_MULTIPLE) {
            val list = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION") intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
            list?.let { uris.addAll(it) }
        } else {
            val one = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION") intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            one?.let { uris.add(it) }
        }
        val text = listOfNotNull(
            intent.getStringExtra(Intent.EXTRA_SUBJECT),
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
        ).filter { it.isNotBlank() }.joinToString("\n").take(20000)
        val type = intent.type
        Thread {
            val dir = File(cacheDir, "shared").apply { mkdirs() }
            // Last time's copies are no longer needed once a new share arrives.
            dir.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 3_600_000 }?.forEach { it.delete() }
            val files = mutableListOf<Map<String, String>>()
            for ((i, uri) in uris.take(10).withIndex()) {
                try {
                    if (uri.scheme == "file") continue // only content:// grants; never another app's private path
                    val mime = contentResolver.getType(uri) ?: type ?: "application/octet-stream"
                    var name = "shared_$i"
                    var size = -1L
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            c.getString(0)?.let { name = it }
                            if (!c.isNull(1)) size = c.getLong(1)
                        }
                    }
                    if (size > 20L * 1024 * 1024) continue
                    val safe = name.replace(Regex("[^A-Za-z0-9._ -]"), "_").take(80)
                    val out = File(dir, "${System.currentTimeMillis()}_${i}_$safe")
                    contentResolver.openInputStream(uri)?.use { input ->
                        out.outputStream().use { o -> input.copyTo(o) }
                    } ?: continue
                    if (out.length() > 20L * 1024 * 1024) {
                        out.delete()
                        continue
                    }
                    files.add(mapOf("path" to out.path, "mime" to mime, "name" to name))
                } catch (e: Exception) {
                    // A file the other app will not hand over is left out; the rest still arrive.
                }
            }
            if (files.isEmpty() && text.isBlank() && uris.isEmpty()) return@Thread
            val share = mapOf("files" to files, "text" to text, "lost" to (uris.size - files.size))
            runOnUiThread {
                val channel = shareChannel
                if (channel == null) {
                    pendingShare = share
                } else {
                    pendingShare = share
                    channel.invokeMethod("shared", null)
                }
            }
        }.start()
    }

    /**
     * Warnings and errors the system logged for this app's own process, newest last. Google Maps reports a
     * rejected key or a disabled API only there (tag "Google Android Maps SDK"). Only called while the
     * developer switch "Send diagnostic logs" is on; an app can read no other app's log.
     */
    private fun ownLogLines(): List<String> = try {
        val proc = ProcessBuilder("logcat", "-d", "-v", "brief", "-t", "600", "--pid=${android.os.Process.myPid()}", "*:W")
            .redirectErrorStream(true)
            .start()
        val out = proc.inputStream.bufferedReader().useLines { seq -> seq.filter { it.isNotBlank() && !it.startsWith("---") }.toList() }
        proc.destroy()
        out.takeLast(200).map { it.take(500) }
    } catch (e: Exception) {
        emptyList()
    }

    private fun certificates(info: PackageInfo): Set<String> {
        val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        return signers?.map { s ->
            MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
        }?.toSet() ?: emptySet()
    }

    private fun versionOf(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()

    /**
     * Opens the system installer for a downloaded APK, after checking what Android would only report as a vague
     * failure: it must be this app, signed with the same key as the installed one, and not an older build.
     * Returns "started", "signature", "older" or "error: ...".
     */
    private fun install(path: String?): String {
        return try {
            val apk = File(path ?: return "error: no file")
            if (!apk.isFile) return "error: file missing"
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
            }
            val offered = packageManager.getPackageArchiveInfo(apk.path, flags) ?: return "error: not an app package"
            if (offered.packageName != packageName) return "error: a different app"
            val installed = packageManager.getPackageInfo(packageName, flags)
            val have = certificates(installed)
            val got = certificates(offered)
            if (got.isEmpty() || have.isEmpty() || got.intersect(have).isEmpty()) return "signature"
            if (versionOf(offered) < versionOf(installed)) return "older"
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            "started"
        } catch (e: Exception) {
            "error: ${e.javaClass.simpleName}"
        }
    }

    private fun identity(): Map<String, String> {
        val sha1 = try {
            val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager
                    .getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                    .signingInfo?.apkContentsSigners
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
            }
            signers?.firstOrNull()?.let { s ->
                MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02X".format(it) }
            } ?: ""
        } catch (e: Exception) {
            ""
        }
        return mapOf("package" to packageName, "sha1" to sha1)
    }
}
