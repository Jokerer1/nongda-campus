package com.joker.nongda

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.util.Log
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * 校方应用的站内浏览容器。
 *
 * 为什么不用 Flutter 的 webview_flutter：那会引入平台上的一整套插件依赖，
 * 之前 share_plus 就是因为插件自带的 Kotlin Gradle Plugin 和宿主的
 * Built-in Kotlin 打架才被迫拆掉。这里直接用一个原生 Activity 承载，
 * 零额外依赖、零冲突。
 *
 * 三个已知要点：
 * 1. 这些页面（超星 openPcApp、财务系统 SSO）认的是它们自己的 cookie，
 *    和我们学校 CAS 的 TGC 不是一回事，所以首次进来仍要登录一次。
 * 2. 用 PC UA 打开——openPcApp 这名字说明它按桌面版渲染，手机 UA 会
 *    拿到不通用的排版。
 * 3. 非 http(s) 的跳转（alipays://、weixin://、tel:）交给系统处理，
 *    否则 WebView 里会白屏。
 */
class WebViewActivity : Activity() {

    /** 以 APK 的 debuggable 标志为准：release 构建关闭 WebView 调试口与原生日志。 */
    private val isDebuggable: Boolean by lazy {
        (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"

        /** 学号由 Dart 侧通过 EXTRA 传进来，注入用户信息时用。 */
        const val EXTRA_STUDENT_ID = "student_id"

        /**
         * 超星那套 cookie，形如 `k1=v1; k2=v2`。
         * Dart 侧在打开教学评价/学工/体育馆/一表通时传进来，
         * 我们逐条写进 CookieManager，页面就不用再登一次。
         */
        const val EXTRA_COOKIES = "cookies"

        private const val TAG = "NongdaWebView"

        /** 桌面版 UA，避免被识别成手机版拿到不适配的排版。 */
        private const val DESKTOP_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }

    private lateinit var webView: WebView
    private lateinit var progress: ProgressBar
    private var studentId: String = ""

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val url = intent.getStringExtra(EXTRA_URL).orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty()
        studentId = intent.getStringExtra(EXTRA_STUDENT_ID).orEmpty()
        val cookies = intent.getStringExtra(EXTRA_COOKIES).orEmpty()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
        }

        // 顶部一行：返回 + 标题。不用 ActionBar，避免主题差异。
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(12))
            setBackgroundColor(Color.parseColor("#FAF9F6"))
        }
        val back = TextView(this).apply {
            text = "←"
            textSize = 20f
            setTextColor(Color.parseColor("#1A1A1A"))
            setPadding(0, 0, dp(14), 0)
            setOnClickListener { finish() }
        }
        val heading = TextView(this).apply {
            text = title.ifEmpty { "校方应用" }
            textSize = 16f
            setTextColor(Color.parseColor("#1A1A1A"))
        }
        bar.addView(back)
        bar.addView(heading)

        progress = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            visibility = ProgressBar.GONE
        }

        webView = WebView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                databaseEnabled = true
                useWideViewPort = true
                loadWithOverviewMode = true
                userAgentString = DESKTOP_UA
            }
            // 仅在 debug 构建打开 CDP 调试口，方便抓包定位接口：
            //   adb forward tcp:9222 localabstract:webview_devtools_remote_<pid>
            //   curl http://localhost:9222/json
            // release 包关闭，避免任意调试端接入 WebView。
            WebView.setWebContentsDebuggingEnabled(isDebuggable)
            // 超星那套页面靠 window.androidjsbridge 这个注入对象判断「在不在超星 App 里」。
            // 页面加载后会调 jsBridge.setDevice('android')，之后所有请求都走
            // androidjsbridge.postNotification(name, json)，原生再用
            // jsBridge.trigger(name, data) 把结果送回去。我们照着这个协议实现一份。
            addJavascriptInterface(CxBridge(), "androidjsbridge")
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String?) {
                    super.onPageFinished(view, url)
                    view.evaluateJavascript(
                        "try{if(window.jsBridge)window.jsBridge.setDevice('android')}catch(e){}",
                        null,
                    )
                }

                override fun shouldOverrideUrlLoading(
                    view: WebView,
                    request: WebResourceRequest,
                ): Boolean {
                    val target = request.url
                    val scheme = target.scheme?.lowercase() ?: return false
                    // http/https 留在站内，其余（支付、拨号、深度链接）交给系统
                    if (scheme == "http" || scheme == "https") return false
                    return try {
                        startActivity(Intent(Intent.ACTION_VIEW, target))
                        true
                    } catch (_: Exception) {
                        true
                    }
                }
            }
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView, newProgress: Int) {
                    val bar = this@WebViewActivity.progress
                    if (newProgress >= 100) {
                        bar.visibility = ProgressBar.GONE
                    } else {
                        bar.visibility = ProgressBar.VISIBLE
                        bar.progress = newProgress
                    }
                }
            }
        }

        root.addView(bar)
        root.addView(
            progress,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(2),
            ),
        )
        root.addView(
            webView,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ),
        )
        setContentView(root)

        // 这几个页面靠自己的 cookie 保持登录态，第三方 cookie 也要允许。
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, true)

        // 把 Dart 侧存的超星 cookie 逐条种进去，页面打开就是已登录状态。
        // 必须在 loadUrl 之前写完，否则第一跳已经带着空 cookie 发出去了。
        if (cookies.isNotEmpty()) {
            val cm = CookieManager.getInstance()
            // 超星的域不止一个，主要 cookie 落在 .chaoxing.com 上，
            // 另外给具体页面域也写一份，避免同站策略下取不到。
            val hosts = listOf(
                "https://v1.chaoxing.com",
                "https://i.chaoxing.com",
                "https://passport2.chaoxing.com",
                "https://mooc1.chaoxing.com",
                "https://fysso.chaoxing.com",
            )
            cookies.split(";").map { it.trim() }.filter { it.contains("=") }.forEach { kv ->
                hosts.forEach { h -> cm.setCookie(h, "$kv; path=/") }
            }
            cm.flush()
            if (isDebuggable) {
                Log.i(TAG, "injected ${cookies.count { it == '=' }} cookies")
            }
        }

        if (url.isNotEmpty()) webView.loadUrl(url)
    }

    /**
     * 页面侧 `androidjsbridge.postNotification(name, json)` 的落地点。
     *
     * 目前只做两件事：把调用打到 logcat 便于对照页面行为；
     * 对 CLIENT_GET_USERINFO / CLIENT_LOGIN 回一份最小用户信息。
     * 页面拿到什么字段才算"登录成功"还没验证出来，先让它的回调有个返回，
     * 观察它是变成正常页面还是报别的错。
     */
    private inner class CxBridge {
        @android.webkit.JavascriptInterface
        fun postNotification(name: String?, payload: String?) {
            if (isDebuggable) {
                Log.i(TAG, "jsbridge <- $name $payload")
            }
            reply(name, payload)
        }

        /** 只有校方域（*.hunau.edu.cn）或超星域（chaoxing.com 后缀）才允许回包。 */
        private fun isTrustedUrl(url: String?): Boolean {
            if (url.isNullOrEmpty()) return false
            val uri = Uri.parse(url)
            val scheme = uri.scheme?.lowercase() ?: return false
            if (scheme != "http" && scheme != "https") return false
            val host = uri.host?.lowercase() ?: return false
            return host == "hunau.edu.cn" || host.endsWith(".hunau.edu.cn") ||
                host == "chaoxing.com" || host.endsWith(".chaoxing.com")
        }

        private fun reply(name: String?, payload: String?) {
            val data = when (name) {
                "CLIENT_GET_USERINFO", "CLIENT_LOGIN" -> {
                    """{"uid":"$studentId","name":"","accountKey":"","isLogin":true}"""
                }
                else -> return
            }
            val js = "try{if(window.jsBridge)window.jsBridge.trigger('" +
                name.replace("'", "") + "'," + data + ")}catch(e){}"
            webView.post {
                // url 为空 / 非 http(s) / 非可信域时都不回包，避免任意页面拿到学号。
                if (!isTrustedUrl(webView.url)) return@post
                webView.evaluateJavascript(js, null)
            }
        }
    }

    override fun onBackPressed() {
        if (this::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            super.onBackPressed()
        }
    }

    override fun onDestroy() {
        if (this::webView.isInitialized) {
            webView.destroy()
        }
        super.onDestroy()
    }
    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
