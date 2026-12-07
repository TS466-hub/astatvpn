package shop.autohitech.astatvpn

import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executor

internal class UpdateInstaller(private val activity: MainActivity, private val io: Executor) {
    private companion object {
        const val DIRECTORY = "app-updates"
        const val APK = "application/vnd.android.package-archive"
        val filenamePattern = Regex("AstatVPN-android-([0-9]+)[.]apk")
        val checksumPattern = Regex("[0-9a-f]{64}")
    }

    private val downloads = activity.getSystemService(DownloadManager::class.java)
    private val state = activity.getSharedPreferences("update_installer", Context.MODE_PRIVATE)
    private var reply: MethodChannel.Result? = null
    private var foreground = false
    private var verifying = false
    private var closed = false
    private val completion = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1)
            if (id >= 0 && id == state.getLong("id", -1)) {
                installWhenReady()
            }
        }
    }

    init {
        ContextCompat.registerReceiver(
            activity, completion, IntentFilter(DownloadManager.ACTION_DOWNLOAD_COMPLETE), ContextCompat.RECEIVER_EXPORTED,
        )
    }

    fun setForeground(value: Boolean) {
        foreground = value
        if (value) installWhenReady()
    }

    fun close() {
        closed = true
        reply = null
        activity.unregisterReceiver(completion)
    }

    fun start(filename: String?, checksum: String?, result: MethodChannel.Result) {
        if (filename == null || !isNewer(filename) || checksum == null || !checksumPattern.matches(checksum)) {
            result.error("update", "Неверная версия или контрольная сумма установщика", null)
            return
        }
        if (reply != null || verifying) {
            result.error("update", "Обновление уже загружается", null)
            return
        }
        reply = result
        try {
            val previous = state.getLong("id", -1)
            val previousStatus = if (previous >= 0) status(previous) else null
            if (state.getString("filename", null) == filename && state.getString("sha256", null) == checksum &&
                previousStatus != null && previousStatus != DownloadManager.STATUS_FAILED) {
                state.edit().putBoolean("pending", true).apply()
            } else {
                if (previous >= 0) downloads.remove(previous)
                val request = DownloadManager.Request(Uri.parse("https://app.autohitech.shop/client-releases/$filename"))
                    .setTitle("Обновление AstatVPN")
                    .setMimeType(APK)
                    .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
                    .setDestinationInExternalFilesDir(activity, DIRECTORY, filename)
                state.edit().putLong("id", downloads.enqueue(request)).putString("filename", filename)
                    .putString("sha256", checksum).putBoolean("pending", true).apply()
            }
            installWhenReady()
        } catch (_: Exception) {
            complete("Не удалось начать скачивание обновления")
        }
    }

    private fun status(id: Long): Int? = downloads.query(DownloadManager.Query().setFilterById(id)).use { rows ->
        if (rows.moveToFirst()) rows.getInt(rows.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)) else null
    }

    private fun isNewer(filename: String): Boolean {
        val build = filenamePattern.matchEntire(filename)?.groupValues?.get(1)?.toLongOrNull() ?: return false
        @Suppress("DEPRECATION")
        val installed = activity.packageManager.getPackageInfo(activity.packageName, 0)
        return build > PackageInfoCompat.getLongVersionCode(installed)
    }

    private fun installWhenReady() {
        if (closed || !foreground || verifying || !state.getBoolean("pending", false)) return
        val id = state.getLong("id", -1)
        val filename = state.getString("filename", null)
        val checksum = state.getString("sha256", null)
        if (filename == null || checksum == null || !isNewer(filename)) {
            complete(null)
            return
        }
        when (runCatching { status(id) }.getOrNull()) {
            null, DownloadManager.STATUS_FAILED -> complete("Не удалось скачать обновление")
            DownloadManager.STATUS_SUCCESSFUL -> {
                verifying = true
                io.execute {
                    val file = runCatching {
                        val parent = requireNotNull(activity.getExternalFilesDir(DIRECTORY))
                        val apk = File(parent, filename)
                        require(digest(apk) == checksum)
                        @Suppress("DEPRECATION")
                        val info = requireNotNull(activity.packageManager.getPackageArchiveInfo(apk.path, 0))
                        val expectedBuild = filenamePattern.matchEntire(filename)?.groupValues?.get(1)?.toLongOrNull()
                        require(info.packageName == activity.packageName && PackageInfoCompat.getLongVersionCode(info) == expectedBuild)
                        apk
                    }.getOrNull()
                    activity.runOnUiThread {
                        verifying = false
                        if (closed) return@runOnUiThread
                        if (file == null) {
                            downloads.remove(id)
                            complete("Не удалось проверить установщик обновления")
                        } else if (foreground) {
                            openInstaller(file)
                        }
                    }
                }
            }
        }
    }

    private fun openInstaller(file: File) {
        try {
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
            activity.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, APK)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            complete(null)
        } catch (_: Exception) {
            complete("Не удалось открыть системный установщик")
        }
    }

    private fun complete(error: String?) {
        state.edit().putBoolean("pending", false).apply()
        if (error == null) reply?.success(null) else reply?.error("update", error, null)
        reply = null
    }

    private fun digest(file: File): String {
        val sha256 = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { stream ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(buffer)
                if (count == -1) break
                sha256.update(buffer, 0, count)
            }
        }
        return sha256.digest().joinToString("") { "%02x".format(it) }
    }
}
