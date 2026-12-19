package com.joker.nongda

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.Calendar
import org.json.JSONArray
import org.json.JSONObject
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// 通知点击深链：Intent 里带这个 extra 表示要切到对应 tab（目前只有 "todo"）。
private const val EXTRA_OPEN_TAB = "nongda_open_tab"

class MainActivity : FlutterActivity() {
    private val channelName = "nongda/widget"
    private var alarmChannel: MethodChannel? = null

    /// 冷启动时 Intent 带来的目标 tab；Flutter 调 consumeOpenTab 取走后清空。
    private var pendingOpenTab: String? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingNotifPermResult: MethodChannel.Result? = null
    private var pendingLocationResult: MethodChannel.Result? = null
    private val locationHandler = Handler(Looper.getMainLooper())
    private var locationTimeout: Runnable? = null
    private var locationListener: LocationListener? = null

    private companion object {
        const val PICK_IMAGE_REQUEST = 0x4E49
        const val COURSE_PERM_REQUEST = 0x4E4D
        const val LOCATION_PERM_REQUEST = 0x4E4C
        const val LOCATION_TIMEOUT_MS = 10_000L
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 先于 super.onCreate 读：configureFlutterEngine 后 Dart 可能马上调 consumeOpenTab。
        pendingOpenTab = intent?.getStringExtra(EXTRA_OPEN_TAB)
        super.onCreate(savedInstanceState)
        if (pendingOpenTab != null) TodoAlarm.dismissSummary(applicationContext)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val tab = intent.getStringExtra(EXTRA_OPEN_TAB) ?: return
        pendingOpenTab = tab
        TodoAlarm.dismissSummary(applicationContext)
        // 进程还在时直接推给 Flutter（同一 nongda/alarm 通道的反向调用）。
        alarmChannel?.invokeMethod("openTab", tab)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val payload = call.argument<String>("payload") ?: "{}"
                        WidgetStore.write(applicationContext, payload)
                        NongdaWidgetProvider.refreshAll(applicationContext)
                        result.success(true)
                    }
                    "clear" -> {
                        WidgetStore.clear(applicationContext)
                        NongdaWidgetProvider.refreshAll(applicationContext)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        val alarm = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/alarm")
        alarmChannel = alarm
        alarm.setMethodCallHandler { call, result ->
            when (call.method) {
                    "schedule" -> {
                        val id = call.argument<Int>("id") ?: 0
                        val at = call.argument<Long>("atMillis") ?: 0L
                        val title = call.argument<String>("title") ?: "待办提醒"
                        val body = call.argument<String>("body") ?: ""
                        result.success(TodoAlarm.schedule(applicationContext, id, at, title, body))
                    }
                    "cancel" -> {
                        val id = call.argument<Int>("id") ?: 0
                        TodoAlarm.cancel(applicationContext, id)
                        result.success(true)
                    }
                    // 待办提醒与课程提醒共用同一个 POST_NOTIFICATIONS 申请流程。
                    "requestPermission" -> requestNotificationPermission(result)
                    "status" -> {
                        val permission = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                        val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
                        val notificationsEnabled =
                            androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled()
                        result.success(
                            mapOf(
                                "permission" to permission,
                                "exactAlarm" to exact,
                                "notificationsEnabled" to notificationsEnabled,
                                "channelEnabled" to TodoAlarm.isChannelEnabled(applicationContext),
                            ),
                        )
                    }
                    "rescheduleAll" -> result.success(TodoAlarm.rescheduleAll(applicationContext))
                    // 打开系统「精确闹钟」授权页；返回是否已拉起（或本来就不需要授权，<Android 12）。
                    "requestExactAlarmPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                            result.success(true)
                        } else {
                            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                            if (am.canScheduleExactAlarms()) {
                                result.success(true)
                            } else {
                                result.success(
                                    try {
                                        startActivity(
                                            Intent(
                                                Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                                Uri.parse("package:$packageName"),
                                            ),
                                        )
                                        true
                                    } catch (_: Exception) {
                                        false
                                    },
                                )
                            }
                        }
                    }
                    // 冷启动时取走通知点击带来的目标 tab（取一次即清空）。
                    "consumeOpenTab" -> {
                        val tab = pendingOpenTab
                        pendingOpenTab = null
                        result.success(tab)
                    }
                    else -> result.notImplemented()
            }
        }

        // 课程实况提醒：本地课表规则排期 / 地点变化通知 / 通知权限。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/course_alarm")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sync" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val rawRules = call.argument<List<*>>("rules") ?: emptyList<Any>()
                        val arr = JSONArray()
                        for (item in rawRules) {
                            val map = item as? Map<*, *> ?: continue
                            val obj = JSONObject()
                            for ((k, v) in map) {
                                when (v) {
                                    is List<*> -> obj.put(k.toString(), JSONArray(v))
                                    null -> obj.put(k.toString(), JSONObject.NULL)
                                    else -> obj.put(k.toString(), v)
                                }
                            }
                            arr.put(obj)
                        }
                        CourseAlarm.sync(applicationContext, enabled, arr.toString())
                        result.success(true)
                    }
                    "notifyNow" -> {
                        CourseAlarm.notifyNow(
                            applicationContext,
                            call.argument<Int>("id") ?: 0,
                            call.argument<String>("title") ?: "课程提醒",
                            call.argument<String>("body") ?: "",
                        )
                        result.success(true)
                    }
                    "requestPermission" -> requestNotificationPermission(result)
                    "status" -> {
                        val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                        val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
                        result.success(mapOf("permission" to granted, "exactAlarm" to exact))
                    }
                    else -> result.notImplemented()
                }
            }

        // 分享文件（导出课表用）。之前 shareFile 写了但没注册通道，
        // Dart 侧一直吃 MissingPluginException，表现是"提示已导出但没弹面板"。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/share")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareFile" -> {
                        try {
                            shareFile(
                                call.argument<String>("path") ?: "",
                                call.argument<String>("mime") ?: "*/*",
                                call.argument<String>("subject") ?: "",
                                call.argument<String>("text") ?: "",
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("share_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 拉起外部 URL（支付宝充值表单等），不走 WebView。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/open")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.error("empty", "url is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    "openInApp" -> {
                        val url = call.argument<String>("url") ?: ""
                        val title = call.argument<String>("title") ?: ""
                        // 超星那几项要带着它自己的 cookie 进去，否则页面显示未登录。
                        val cookies = call.argument<String>("cookies") ?: ""
                        if (url.isEmpty()) {
                            result.error("empty", "url is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(this@MainActivity, WebViewActivity::class.java).apply {
                                putExtra(WebViewActivity.EXTRA_URL, url)
                                putExtra(WebViewActivity.EXTRA_TITLE, title)
                                putExtra(WebViewActivity.EXTRA_COOKIES, cookies)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_in_app_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 原生能力：更新安装、选图压缩、版本信息、SHA-256。
        // 不引第三方 pub 插件（历史教训见 WebViewActivity.kt：插件与宿主 Built-in Kotlin 冲突）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appInfo" -> {
                        try {
                            result.success(appInfoMap())
                        } catch (e: Exception) {
                            result.error("app_info_failed", e.message, null)
                        }
                    }
                    "installApk" -> installApk(call.argument<String>("path") ?: "", result)
                    "verifyApkSigner" -> verifyApkSigner(call.argument<String>("path") ?: "", result)
                    "sha256Apk" -> {
                        try {
                            val file = File(call.argument<String>("path") ?: "")
                            if (!file.exists()) {
                                result.error("not_found", "file not found: ${file.path}", null)
                            } else {
                                result.success(sha256File(file))
                            }
                        } catch (e: Exception) {
                            result.error("sha_failed", e.message, null)
                        }
                    }
                    "pickImage" -> pickImage(result)
                    else -> result.notImplemented()
                }
            }

        // 系统级后台下载（更新安装包）：DownloadManager 入队，退后台/划掉 App 仍继续。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/download")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "enqueue" -> {
                            val raw = call.argument<List<*>>("urls") ?: emptyList<Any>()
                            val urls = raw.mapNotNull { it?.toString() }
                            val id = NongdaDownload.enqueue(
                                applicationContext,
                                urls,
                                call.argument<String>("fileName") ?: "nongda_update.apk",
                                (call.argument<Number>("versionCode") ?: 0).toInt(),
                                call.argument<String>("versionName") ?: "",
                                call.argument<String>("sha256") ?: "",
                                (call.argument<Number>("size") ?: 0L).toLong(),
                            )
                            result.success(id ?: 0L)
                        }
                        "status" -> result.success(NongdaDownload.status(applicationContext))
                        "cancel" -> result.success(NongdaDownload.cancel(applicationContext))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("download_failed", e.message, null)
                }
            }

        // 校园地图定位：运行时申请定位权限 + 取一次位置。
        // 用系统 LocationManager，不引第三方定位插件（避免 Kotlin/Built-in 冲突）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nongda/location")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getLocation" -> requestLocation(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasLocationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    /** 定位入口：无权限先申请，有权限后请求一次定位。 */
    private fun requestLocation(result: MethodChannel.Result) {
        if (pendingLocationResult != null) {
            result.error("busy", "location request already in progress", null)
            return
        }
        pendingLocationResult = result
        if (hasLocationPermission()) {
            startLocationRequest()
            return
        }
        try {
            requestPermissions(
                arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ),
                LOCATION_PERM_REQUEST,
            )
        } catch (e: Exception) {
            finishLocationError("permission_request_failed", e.message ?: "定位权限申请失败")
        }
    }

    /** 同时监听 GPS / 网络定位，首次回调即返回；10 秒无结果回退最近已知位置。 */
    @SuppressLint("MissingPermission")
    private fun startLocationRequest() {
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null) {
            finishLocationError("unavailable", "系统定位服务不可用")
            return
        }
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
        ).filter { provider ->
            try {
                lm.isProviderEnabled(provider)
            } catch (_: Exception) {
                false
            }
        }
        if (providers.isEmpty()) {
            finishLocationError("provider_disabled", "定位服务未开启")
            return
        }
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                finishLocationSuccess(location)
            }
        }
        locationListener = listener
        try {
            for (provider in providers) {
                lm.requestLocationUpdates(provider, 0L, 0f, listener, Looper.getMainLooper())
            }
        } catch (e: SecurityException) {
            finishLocationError("permission_denied", e.message ?: "未授予定位权限")
            return
        } catch (e: Exception) {
            finishLocationError("unavailable", e.message ?: "定位请求失败")
            return
        }
        val timeout = Runnable {
            var last: Location? = null
            for (provider in providers) {
                try {
                    val candidate = lm.getLastKnownLocation(provider)
                    if (candidate != null && (last == null || candidate.time > last.time)) {
                        last = candidate
                    }
                } catch (_: Exception) {
                }
            }
            if (last != null) {
                finishLocationSuccess(last)
            } else {
                finishLocationError("timeout", "定位超时")
            }
        }
        locationTimeout = timeout
        locationHandler.postDelayed(timeout, LOCATION_TIMEOUT_MS)
    }

    private fun stopLocationRequest() {
        locationTimeout?.let { locationHandler.removeCallbacks(it) }
        locationTimeout = null
        val listener = locationListener
        locationListener = null
        if (listener != null) {
            try {
                val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                lm?.removeUpdates(listener)
            } catch (_: Exception) {
            }
        }
    }

    private fun finishLocationSuccess(location: Location) {
        val result = pendingLocationResult ?: return
        pendingLocationResult = null
        stopLocationRequest()
        result.success(
            mapOf(
                "latitude" to location.latitude,
                "longitude" to location.longitude,
                "accuracy" to location.accuracy.toDouble(),
            ),
        )
    }

    private fun finishLocationError(code: String, message: String) {
        val result = pendingLocationResult ?: return
        pendingLocationResult = null
        stopLocationRequest()
        result.error(code, message, null)
    }

    @Suppress("DEPRECATION")
    private fun appInfoMap(): Map<String, Any> {
        val pm = packageManager
        val pkg = if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            pm.getPackageInfo(packageName, 0)
        }
        val vName = pkg.versionName ?: ""
        val vCode: Long = if (Build.VERSION.SDK_INT >= 28) {
            pkg.longVersionCode
        } else {
            pkg.versionCode.toLong()
        }
        return mapOf(
            "versionName" to vName,
            "versionCode" to vCode,
            "model" to Build.MODEL,
            "manufacturer" to Build.MANUFACTURER,
            "os" to Build.VERSION.RELEASE,
            "androidSdk" to Build.VERSION.SDK_INT,
        )
    }

    /**
     * 校验待安装 APK 的签名证书与当前已安装应用是否完全一致。
     * API 28+ 用 SigningInfo.apkContentsSigners；24-27 用 PackageInfo.signatures。
     * 读取失败 / 无签名 / 不一致一律返回 false，Dart 侧据此禁止继续安装。
     */
    @Suppress("DEPRECATION")
    private fun verifyApkSigner(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.exists() || !file.isFile) {
                result.success(false)
                return
            }
            val pm = packageManager
            val current = signerDigests(pm.getPackageInfo(packageName, signingFlags()))
            val archive = signerDigests(pm.getPackageArchiveInfo(path, signingFlags()))
            val matched = current.isNotEmpty() && current == archive
            result.success(matched)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun signingFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

    @Suppress("DEPRECATION")
    private fun signerDigests(info: PackageInfo?): Set<String> {
        if (info == null) return emptySet()
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            info.signatures
        } ?: return emptySet()
        return signatures.map { sha256Hex(it.toByteArray()) }.toSet()
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it) }

    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.exists()) {
                result.error("not_found", "file not found: $path", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                startActivity(settings)
                result.success(mapOf("needPermission" to true))
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(mapOf("needPermission" to false))
        } catch (e: Exception) {
            result.error("install_failed", e.message, null)
        }
    }

    private fun sha256File(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun pickImage(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "pick already in progress", null)
            return
        }
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            type = "image/*"
            addCategory(Intent.CATEGORY_OPENABLE)
        }
        try {
            pendingPickResult = result
            startActivityForResult(Intent.createChooser(intent, "选择图片"), PICK_IMAGE_REQUEST)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error("pick_failed", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == PICK_IMAGE_REQUEST) {
            val result = pendingPickResult
            pendingPickResult = null
            if (result == null) {
                super.onActivityResult(requestCode, resultCode, data)
                return
            }
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                super.onActivityResult(requestCode, resultCode, data)
                return
            }
            try {
                val bytes = encodeImage(data.data!!)
                if (bytes == null || bytes.isEmpty()) {
                    result.error("decode_failed", "无法解码图片", null)
                } else {
                    result.success(Base64.encodeToString(bytes, Base64.NO_WRAP))
                }
            } catch (e: Exception) {
                result.error("pick_failed", e.message, null)
            }
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    /** 按最长边 ≤1280px 下采样 + JPEG 质量 80，超 1MB 时继续降质量。 */
    private fun encodeImage(uri: Uri): ByteArray? {
        val resolver = contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
        var sample = 1
        while (maxDim / sample > 1280) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val bmp = resolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, opts)
        } ?: return null
        val big = maxOf(bmp.width, bmp.height)
        val scaled = if (big > 1280) {
            val nw = Math.max(1, Math.round(bmp.width * 1280f / big))
            val nh = Math.max(1, Math.round(bmp.height * 1280f / big))
            Bitmap.createScaledBitmap(bmp, nw, nh, true)
        } else {
            bmp
        }
        var quality = 80
        val out = ByteArrayOutputStream()
        scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
        while (out.size() > 1_000_000 && quality > 30) {
            quality -= 10
            out.reset()
            scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
        }
        return out.toByteArray()
    }

    /** 用系统分享面板把文件发出去，不申请任何存储权限。 */
    private fun shareFile(path: String, mime: String, subject: String, text: String) {
        val file = java.io.File(path)
        if (!file.exists()) throw IllegalStateException("file not found: $path")
        val uri = androidx.core.content.FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            if (subject.isNotEmpty()) putExtra(Intent.EXTRA_SUBJECT, subject)
            if (text.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, text)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(intent, subject.ifEmpty { "分享" }).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(chooser)
    }

    /** Android 13+ 请求 POST_NOTIFICATIONS（课程/待办提醒共用），结果异步回给 Dart。 */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingNotifPermResult?.success(false)
        pendingNotifPermResult = result
        try {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), COURSE_PERM_REQUEST)
        } catch (e: Exception) {
            pendingNotifPermResult = null
            result.error("permission_request_failed", e.message, null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == COURSE_PERM_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotifPermResult?.success(granted)
            pendingNotifPermResult = null
            return
        }
        if (requestCode == LOCATION_PERM_REQUEST) {
            if (hasLocationPermission()) {
                startLocationRequest()
            } else {
                finishLocationError("permission_denied", "未授予定位权限")
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}

/** 待办提醒：AlarmManager 定时 + 本地通知。 */
object TodoAlarm {
    const val CHANNEL_ID = "nongda_todo"
    const val GROUP = "com.joker.nongda.todo"
    const val SUMMARY_TAG = "nongda_todo_summary"
    const val SUMMARY_REQUEST = 0x6e646461
    private const val PREFS = "nongda_alarm"
    private const val KEY_TITLE = "t_"
    private const val KEY_BODY = "b_"
    private const val KEY_AT = "a_"

    private fun pendingIntent(
        context: Context,
        id: Int,
        title: String? = null,
        body: String? = null,
    ): PendingIntent {
        // 标题/正文/ID 必须随 Intent 带过去：Receiver 只认 intent extras，不带就会退化成
        // 固定标题「待办提醒」+ 空正文，且每条都按 id=0 覆盖同一条通知。
        // extras 不参与 PendingIntent 的 filterEquals，cancel(id) 仍能匹配到同一个 PI。
        val intent = Intent(context, TodoAlarmReceiver::class.java).apply {
            putExtra("id", id)
            if (title != null) putExtra("title", title)
            if (body != null) putExtra("body", body)
        }
        return PendingIntent.getBroadcast(
            context,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** 排一条待办提醒；同时把 atMillis 落盘，供开机后 rescheduleAll 重排。 */
    fun schedule(context: Context, id: Int, atMillis: Long, title: String, body: String): Boolean {
        if (atMillis <= System.currentTimeMillis()) {
            cancel(context, id)
            return false
        }
        ensureChannel(context)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString("$KEY_TITLE$id", title)
            .putString("$KEY_BODY$id", body)
            .putLong("$KEY_AT$id", atMillis)
            .apply()

        val pending = pendingIntent(context, id, title, body)
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            }
            true
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            true
        }
    }

    fun cancel(context: Context, id: Int) {
        // 同步清掉落盘的标题/正文/时间，避免开机重排把已取消或已完成的提醒复活。
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove("$KEY_TITLE$id")
            .remove("$KEY_BODY$id")
            .remove("$KEY_AT$id")
            .apply()
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pendingIntent(context, id))
    }

    /** 开机、改时间/时区、应用更新后按落盘的 atMillis 重排全部待办提醒，返回重排条数。 */
    fun rescheduleAll(context: Context): Int {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val ids = prefs.all.keys
            .filter { it.startsWith(KEY_TITLE) }
            .mapNotNull { it.removePrefix(KEY_TITLE).toIntOrNull() }
            .distinct()
        var scheduled = 0
        val stale = mutableSetOf<String>()
        for (id in ids) {
            val title = prefs.getString("$KEY_TITLE$id", null)
            val at = prefs.getLong("$KEY_AT$id", 0L)
            if (title == null || at <= now) {
                // 旧版本没存 at_ 的条目或已过期条目：清掉，不再重排。
                stale.add("$KEY_TITLE$id")
                stale.add("$KEY_BODY$id")
                stale.add("$KEY_AT$id")
                val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                am.cancel(pendingIntent(context, id))
                continue
            }
            val body = prefs.getString("$KEY_BODY$id", "") ?: ""
            if (schedule(context, id, at, title, body)) scheduled++
        }
        if (stale.isNotEmpty()) {
            val edit = prefs.edit()
            for (key in stale) edit.remove(key)
            edit.apply()
        }
        return scheduled
    }

    /** 点通知进入 App 的 Intent：冷启动走 onCreate、进程存活走 onNewIntent，统一落到「待办」tab。 */
    fun openAppIntent(context: Context): Intent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        putExtra(EXTRA_OPEN_TAB, "todo")
    }

    /** 手动分组的汇总通知没有 children 时由系统兜底移除不可靠，打开 App 时主动收掉。 */
    fun dismissSummary(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(SUMMARY_TAG, 0)
    }

    fun isChannelEnabled(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = nm.getNotificationChannel(CHANNEL_ID) ?: return false
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "待办提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "作业截止、考试时间等本地提醒"
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }
}

class TodoAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra("id", 0)
        val title = intent.getStringExtra("title") ?: "待办提醒"
        val body = intent.getStringExtra("body") ?: ""

        TodoAlarm.ensureChannel(context)
        // 已触发：清掉落盘记录，避免之后的开机重排重复提醒同一条。
        context.getSharedPreferences("nongda_alarm", Context.MODE_PRIVATE)
            .edit()
            .remove("t_$id")
            .remove("b_$id")
            .remove("a_$id")
            .apply()
        val open = TodoAlarm.openAppIntent(context)
        val contentIntent = PendingIntent.getActivity(
            context,
            id,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, TodoAlarm.CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setGroup(TodoAlarm.GROUP)
            .setContentIntent(contentIntent)
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(id, notification)
            // 显式分组 + 自带汇总：系统自动汇总（Aggregate_AlertingSection）的 contentIntent
            // 只是 App 启动页，点折叠态那行会落回首页；由我们自己给汇总挂同样的待办深链。
            val summaryIntent = PendingIntent.getActivity(
                context,
                TodoAlarm.SUMMARY_REQUEST,
                open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val summary = NotificationCompat.Builder(context, TodoAlarm.CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setGroup(TodoAlarm.GROUP)
                .setGroupSummary(true)
                .setSilent(true)
                .setContentIntent(summaryIntent)
                .build()
            nm.notify(TodoAlarm.SUMMARY_TAG, 0, summary)
        } catch (_: SecurityException) {
            // 未授予通知权限时静默跳过；Dart 侧 status/requestPermission 负责引导。
        }
    }
}

/** 开机、改时间/时区、应用更新后重排待办闹钟（系统广播）。 */
class TodoAlarmBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            TodoAlarm.rescheduleAll(context)
        } catch (_: Exception) {
            // 系统广播里失败不抛，避免进程被标记 ANR。
        }
    }
}

/** 小组件数据落在独立的 SharedPreferences 里，不碰 Flutter 自己的存储。 */
object WidgetStore {
    private const val PREFS = "nongda_widget"
    private const val KEY = "payload"

    fun write(context: Context, payload: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY, payload)
            .apply()
    }

    fun read(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY, "") ?: ""

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .clear()
            .apply()
    }
}

object WidgetTrigger {
    fun refresh(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, NongdaWidgetProvider::class.java)
        )
        if (ids.isNotEmpty()) {
            val intent = Intent(context, NongdaWidgetProvider::class.java)
            intent.action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            intent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            context.sendBroadcast(intent)
        }
    }
}

/**
 * 课程实况提醒：Dart 把本地课表解析成规则（id / 标题 / 教室 / 周几 / 开始分钟 /
 * 提前分钟 / 开学周一毫秒 / 周次列表）交给这里，用 AlarmManager 排「下一次」闹钟，
 * 响铃后发本地通知并自动排下一周，形成每周循环；开关/课表变化时重新 sync。
 * 不依赖 Google Play 服务或第三方通知插件。
 */
object CourseAlarm {
    const val CHANNEL_ID = "nongda_course"
    const val ACTION_FIRE = "com.joker.nongda.COURSE_ALARM_FIRE"
    private const val PREFS = "nongda_course_alarm"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_RULES = "rules"
    private const val NOTIF_BASE = 200000

    data class Rule(
        val id: Int,
        val title: String,
        val classroom: String,
        val dayOfWeek: Int,
        val startMinute: Int,
        val leadMinutes: Int,
        val firstMonday: Long,
        val weeks: List<Int>,
    )

    fun sync(context: Context, enabled: Boolean, rulesJson: String) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        parse(prefs.getString(KEY_RULES, "[]") ?: "[]").forEach {
            cancelPending(context, it.id)
        }
        if (!enabled) {
            prefs.edit().putBoolean(KEY_ENABLED, false).remove(KEY_RULES).apply()
            return
        }
        val rules = parse(rulesJson)
        prefs.edit()
            .putBoolean(KEY_ENABLED, true)
            .putString(KEY_RULES, rulesJson)
            .apply()
        ensureChannel(context)
        rules.forEach { scheduleNext(context, it) }
    }

    /** 开机 / 时间变化 / 应用更新后重排全部规则（周次由 next occurrence 逻辑自然跳过已过）。 */
    fun rescheduleAll(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return
        val rules = parse(prefs.getString(KEY_RULES, "[]") ?: "[]")
        rules.forEach { cancelPending(context, it.id) }
        if (rules.isEmpty()) return
        ensureChannel(context)
        rules.forEach { scheduleNext(context, it) }
    }

    fun onFire(context: Context, id: Int) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val rule = parse(prefs.getString(KEY_RULES, "[]") ?: "[]")
            .firstOrNull { it.id == id } ?: return
        ensureChannel(context)
        val whenText = if (rule.leadMinutes <= 0) "现在上课" else "还有 ${rule.leadMinutes} 分钟上课"
        val body = if (rule.classroom.isBlank()) whenText else "$whenText · ${rule.classroom}"
        post(context, NOTIF_BASE + rule.id, rule.title.ifBlank { "课程提醒" }, body)
        scheduleNext(context, rule)
    }

    /** 地点变化等即时提醒（不是固定课程规则）。 */
    fun notifyNow(context: Context, id: Int, title: String, body: String) {
        ensureChannel(context)
        val normalized = ((id % 100000) + 100000) % 100000
        post(context, 300000 + normalized, title, body)
    }

    private fun scheduleNext(context: Context, rule: Rule) {
        val now = System.currentTimeMillis()
        val cal = Calendar.getInstance()
        var next: Long? = null
        for (week in rule.weeks) {
            cal.timeInMillis = rule.firstMonday
            cal.set(Calendar.HOUR_OF_DAY, 0)
            cal.set(Calendar.MINUTE, 0)
            cal.set(Calendar.SECOND, 0)
            cal.set(Calendar.MILLISECOND, 0)
            cal.add(Calendar.DAY_OF_YEAR, (week - 1) * 7 + (rule.dayOfWeek - 1))
            cal.set(Calendar.HOUR_OF_DAY, rule.startMinute / 60)
            cal.set(Calendar.MINUTE, rule.startMinute % 60)
            val trigger = cal.timeInMillis - rule.leadMinutes * 60_000L
            if (trigger > now + 3_000L) {
                next = trigger
                break
            }
        }
        val at = next ?: return
        val intent = Intent(context, CourseAlarmReceiver::class.java).apply {
            action = ACTION_FIRE
            putExtra("id", rule.id)
        }
        val pending = PendingIntent.getBroadcast(
            context,
            rule.id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
            }
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        }
    }

    private fun cancelPending(context: Context, id: Int) {
        val intent = Intent(context, CourseAlarmReceiver::class.java).apply {
            action = ACTION_FIRE
        }
        val pending = PendingIntent.getBroadcast(
            context,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pending)
    }

    private fun parse(json: String): List<Rule> {
        return try {
            val arr = JSONArray(json)
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                val id = o.optInt("id", 0)
                val day = o.optInt("dayOfWeek", 0)
                val start = o.optInt("startMinute", -1)
                val lead = o.optInt("leadMinutes", 15).coerceAtLeast(0)
                val monday = o.optLong("firstMonday", 0L)
                if (id <= 0 || day !in 1..7 || start !in 0..1439 || monday <= 0L) {
                    return@mapNotNull null
                }
                val weeksArr = o.optJSONArray("weeks") ?: JSONArray()
                val weeks = (0 until weeksArr.length())
                    .map { weeksArr.optInt(it) }
                    .filter { it > 0 }
                    .sorted()
                if (weeks.isEmpty()) return@mapNotNull null
                Rule(
                    id = id,
                    title = o.optString("title", "课程"),
                    classroom = o.optString("classroom", ""),
                    dayOfWeek = day,
                    startMinute = start,
                    leadMinutes = lead,
                    firstMonday = monday,
                    weeks = weeks,
                )
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "课程提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "课前提醒与上课地点变化提醒（本地课表生成）"
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }

    private fun post(context: Context, notifId: Int, title: String, body: String) {
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            notifId,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try {
            nm.notify(notifId, notification)
        } catch (_: SecurityException) {
            // Android 13+ 未授予通知权限时静默丢弃，由 Dart 侧状态提示引导授权。
        }
    }
}

class CourseAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != CourseAlarm.ACTION_FIRE) return
        val id = intent.getIntExtra("id", -1)
        if (id <= 0) return
        CourseAlarm.onFire(context, id)
    }
}

/** 开机、改时间/时区、应用更新后重建课程闹钟（系统广播）。 */
class CourseAlarmBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        CourseAlarm.rescheduleAll(context)
    }
}
