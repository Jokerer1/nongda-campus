package com.joker.nongda

import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Environment
import org.json.JSONArray
import java.io.File

/**
 * 系统级后台下载（应用更新安装包）。
 *
 * 用 android.app.DownloadManager 入队，下载由系统进程负责：App 退后台、划掉进程后仍继续。
 * 目标文件放在应用专属外置目录 `Android/data/<pkg>/files/Download/updates/`，
 * 无需任何存储权限；FileProvider 的 `<external-files-path>` 已覆盖该目录，安装环节可直接取 Uri。
 *
 * 任务信息（downloadId / 文件路径 / 版本 / sha256 / 候选地址列表）落到 SharedPreferences，
 * 重启 App 后 status() 仍能按 downloadId 查回进度与结果。
 * 某个候选地址失败时，由 NongdaDownloadReceiver（或 status 轮询）自动换下一个镜像重试。
 */
object NongdaDownload {
    private const val PREFS = "nongda_update_download"
    private const val K_ID = "id"
    private const val K_PATH = "path"
    private const val K_FILE = "fileName"
    private const val K_VERSION = "versionCode"
    private const val K_VERSION_NAME = "versionName"
    private const val K_SHA = "sha256"
    private const val K_SIZE = "size"
    private const val K_URLS = "urls"
    private const val K_INDEX = "urlIndex"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun dm(context: Context) =
        context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    private fun safeName(fileName: String): String {
        val cleaned = fileName.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return if (cleaned.isEmpty()) "nongda_update.apk" else cleaned
    }

    /** 应用专属外置下载目录下的 updates 子目录。 */
    private fun destDir(context: Context): File? {
        val base = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: return null
        return File(base, "updates")
    }

    private fun destFile(context: Context, fileName: String): File? {
        val dir = destDir(context) ?: return null
        return File(dir, safeName(fileName))
    }

    private data class Raw(
        val status: Int,
        val downloaded: Long,
        val total: Long,
        val localUri: String?,
    )

    private fun queryRaw(context: Context, id: Long): Raw? {
        val cursor: Cursor = try {
            dm(context).query(DownloadManager.Query().setFilterById(id))
        } catch (_: Exception) {
            return null
        }
        cursor.use {
            if (!it.moveToFirst()) return null
            val si = it.getColumnIndex(DownloadManager.COLUMN_STATUS)
            val bi = it.getColumnIndex(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
            val ti = it.getColumnIndex(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
            val ui = it.getColumnIndex(DownloadManager.COLUMN_LOCAL_URI)
            return Raw(
                status = if (si >= 0) it.getInt(si) else DownloadManager.STATUS_FAILED,
                downloaded = if (bi >= 0) it.getLong(bi) else 0L,
                total = if (ti >= 0) it.getLong(ti) else -1L,
                localUri = if (ui >= 0) it.getString(ui) else null,
            )
        }
    }

    private fun parseUrls(context: Context): List<String> {
        val raw = prefs(context).getString(K_URLS, "[]") ?: "[]"
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                arr.optString(i, "").takeIf { it.startsWith("http://") || it.startsWith("https://") }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun enqueueOne(context: Context, url: String, fileName: String, versionName: String): Long {
        val req = DownloadManager.Request(Uri.parse(url))
            .setTitle("农大校园 $versionName")
            .setDescription("正在下载安装包")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(
                DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
            )
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setDestinationInExternalFilesDir(
                context,
                Environment.DIRECTORY_DOWNLOADS,
                "updates/${safeName(fileName)}",
            )
        return dm(context).enqueue(req)
    }

    /**
     * 入队后台下载。返回 downloadId（>0）；失败返回 null（Dart 侧会回退前台 Dio 下载）。
     * 同一版本已有「进行中」或「已完成且文件在」的任务时直接复用，不重复下载。
     */
    fun enqueue(
        context: Context,
        urls: List<String>,
        fileName: String,
        versionCode: Int,
        versionName: String,
        sha256: String,
        size: Long,
    ): Long? {
        val clean = urls.filter { it.startsWith("http://") || it.startsWith("https://") }
        if (clean.isEmpty()) return null
        val file = destFile(context, fileName) ?: return null
        val p = prefs(context)

        val oldId = p.getLong(K_ID, -1L)
        val sameVersion = p.getInt(K_VERSION, -1) == versionCode
        if (oldId > 0 && sameVersion) {
            val old = queryRaw(context, oldId)
            if (old != null && (old.status == DownloadManager.STATUS_PENDING ||
                    old.status == DownloadManager.STATUS_RUNNING ||
                    old.status == DownloadManager.STATUS_PAUSED)
            ) {
                return oldId
            }
            if (old != null && old.status == DownloadManager.STATUS_SUCCESSFUL && file.exists()) {
                if (sha256.isEmpty() || old.downloaded == size || size <= 0L) return oldId
            }
        }
        // 清理旧任务和旧文件
        if (oldId > 0) {
            try {
                dm(context).remove(oldId)
            } catch (_: Exception) {
            }
        }
        val dir = destDir(context)
        try {
            dir?.mkdirs()
        } catch (_: Exception) {
        }
        // 残留文件会让 DownloadManager 以 ERROR_FILE_ALREADY_EXISTS 失败，必须先删。
        try {
            if (file.exists()) file.delete()
        } catch (_: Exception) {
        }
        if (file.exists()) return null

        return try {
            val id = enqueueOne(context, clean[0], fileName, versionName)
            saveTask(context, id, file, fileName, versionCode, versionName, sha256, size, clean, 0)
            id
        } catch (e: Exception) {
            null
        }
    }

    private fun saveTask(
        context: Context,
        id: Long,
        file: File,
        fileName: String,
        versionCode: Int,
        versionName: String,
        sha256: String,
        size: Long,
        urls: List<String>,
        index: Int,
    ) {
        val arr = JSONArray()
        for (u in urls) arr.put(u)
        prefs(context).edit()
            .putLong(K_ID, id)
            .putString(K_PATH, file.absolutePath)
            .putString(K_FILE, safeName(fileName))
            .putInt(K_VERSION, versionCode)
            .putString(K_VERSION_NAME, versionName)
            .putString(K_SHA, sha256)
            .putLong(K_SIZE, size)
            .putString(K_URLS, arr.toString())
            .putInt(K_INDEX, index)
            .apply()
    }

    /**
     * 当前任务失败且还有候选地址时，换下一个镜像重新入队。返回是否发生了重试。
     * 幂等：只有在 prefs 里的当前 downloadId == 传入 id 时才动作。
     */
    fun retryIfNeeded(context: Context, failedId: Long): Boolean {
        val p = prefs(context)
        if (p.getLong(K_ID, -1L) != failedId) return false
        val urls = parseUrls(context)
        val next = p.getInt(K_INDEX, 0) + 1
        if (next >= urls.size) return false
        val fileName = p.getString(K_FILE, "nongda_update.apk") ?: "nongda_update.apk"
        val versionName = p.getString(K_VERSION_NAME, "") ?: ""
        val file = destFile(context, fileName) ?: return false
        try {
            if (file.exists()) file.delete()
        } catch (_: Exception) {
        }
        return try {
            val id = enqueueOne(context, urls[next], fileName, versionName)
            p.edit().putLong(K_ID, id).putInt(K_INDEX, next).apply()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** 查询当前后台任务状态；无任务返回 null（Dart 收到 "none"）。 */
    fun status(context: Context): Map<String, Any?> {
        val p = prefs(context)
        var id = p.getLong(K_ID, -1L)
        if (id <= 0) return mapOf("state" to "none")
        var raw = queryRaw(context, id)
        if (raw != null && raw.status == DownloadManager.STATUS_FAILED) {
            if (retryIfNeeded(context, id)) {
                id = p.getLong(K_ID, -1L)
                raw = queryRaw(context, id)
            }
        }
        val versionCode = p.getInt(K_VERSION, 0)
        val versionName = p.getString(K_VERSION_NAME, "") ?: ""
        val sha = p.getString(K_SHA, "") ?: ""
        val size = p.getLong(K_SIZE, 0L)
        val path = p.getString(K_PATH, "") ?: ""
        if (raw == null) {
            // DownloadManager 记录已不存在（清过下载管理器数据等）：按失败处理，让 UI 可重试。
            return mapOf(
                "state" to "failed",
                "bytesDownloaded" to 0L,
                "totalBytes" to size,
                "path" to "",
                "versionCode" to versionCode,
                "versionName" to versionName,
                "sha256" to sha,
            )
        }
        val state = when (raw.status) {
            DownloadManager.STATUS_PENDING -> "pending"
            DownloadManager.STATUS_RUNNING -> "running"
            DownloadManager.STATUS_PAUSED -> "paused"
            DownloadManager.STATUS_SUCCESSFUL -> "successful"
            else -> "failed"
        }
        val total = if (raw.total > 0) raw.total else size
        val downloaded = if (state == "successful" && total > 0) total else raw.downloaded
        return mapOf(
            "state" to state,
            "bytesDownloaded" to downloaded,
            "totalBytes" to total,
            "path" to if (state == "successful") path else "",
            "versionCode" to versionCode,
            "versionName" to versionName,
            "sha256" to sha,
        )
    }

    /** 取消当前后台任务并清掉落盘记录与半成品文件。 */
    fun cancel(context: Context): Boolean {
        val p = prefs(context)
        val id = p.getLong(K_ID, -1L)
        if (id > 0) {
            try {
                dm(context).remove(id)
            } catch (_: Exception) {
            }
        }
        val path = p.getString(K_PATH, "") ?: ""
        if (path.isNotEmpty()) {
            try {
                val f = File(path)
                if (f.exists()) f.delete()
            } catch (_: Exception) {
            }
        }
        p.edit().clear().apply()
        return true
    }

    /** DownloadManager 完成广播：失败时自动换下一个候选地址。 */
    fun onComplete(context: Context, downloadId: Long) {
        val p = prefs(context)
        if (p.getLong(K_ID, -1L) != downloadId) return
        val raw = queryRaw(context, downloadId) ?: return
        if (raw.status == DownloadManager.STATUS_FAILED) {
            retryIfNeeded(context, downloadId)
        }
    }
}

class NongdaDownloadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != DownloadManager.ACTION_DOWNLOAD_COMPLETE) return
        val id = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
        if (id <= 0) return
        try {
            NongdaDownload.onComplete(context, id)
        } catch (_: Exception) {
        }
    }
}
