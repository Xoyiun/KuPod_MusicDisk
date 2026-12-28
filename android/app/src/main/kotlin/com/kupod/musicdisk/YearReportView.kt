package com.kupod.musicdisk

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * 嵌在 Flutter 页面里的酷狗年报原版网页：边看边存，之后完全离线重看。
 *
 * 页面的所有请求都由 [YearReportArchive] 应答，不会直接联网；年报内容来自 Dart 已存的
 * 文件，登录凭证不会交给网页。各页切换的歌曲片段需要酷狗客户端验证，取不到时页面会
 * 播放自带的背景音乐。关闭、分享与保存的界面都在 Dart 侧，这里只交出图片文件。
 */
@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
class YearReportView(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
    params: Map<*, *>,
) : PlatformView {

    private val assets = context.assets
    private val pageUrl = params["url"] as String
    private val userId = params["userId"] as String
    private val dataFile = File(params["dataPath"] as String)
    private val statusBarDp = params["statusBarHeight"] as Double
    private val pagesDir = File(params["archivePath"] as String, "pages")
    private val archive = YearReportArchive(File(params["archivePath"] as String, "web"), ::fetch)

    private val channel = MethodChannel(messenger, "$VIEW_TYPE/$id")
    private val main = Handler(Looper.getMainLooper())
    private val images = Executors.newSingleThreadExecutor()
    private val container = FrameLayout(context)
    private val webView = WebView(context)
    private var prefetching = false

    /** 正在进行的干净截图数；全部截完才让按钮重新出现。 */
    private var shots = 0

    @Volatile
    private var closed = false

    @Volatile
    private var foreground = true

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "capture" -> savePageImage { result.success(it?.path) }
                "pause" -> result.success(setForeground(false))
                "resume" -> result.success(setForeground(true))
                else -> result.notImplemented()
            }
        }
        webView.setBackgroundColor(Color.BLACK)
        webView.keepScreenOn = true
        webView.settings.javaScriptEnabled = true
        webView.settings.domStorageEnabled = true
        webView.settings.mediaPlaybackRequiresUserGesture = false
        webView.settings.allowFileAccess = false
        webView.settings.allowContentAccess = false
        // 页面按手机宽度排版，系统字号放大会撑破布局。
        webView.settings.textZoom = 100
        webView.addJavascriptInterface(Bridge(), "KuPodReport")
        webView.webViewClient = Client()
        // 手指按下时这一页的动画已经放完，正好是离开前的完整画面。
        webView.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) savePageImage {}
            false
        }
        container.setBackgroundColor(Color.BLACK)
        container.addView(webView)
        container.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                // 只避开三键导航栏；手势导航条不挡点击，页面照常铺满。
                val bottom = ViewCompat.getRootWindowInsets(view)
                    ?.getInsets(WindowInsetsCompat.Type.tappableElement())?.bottom ?: 0
                container.setPadding(0, 0, 0, bottom)
            }

            override fun onViewDetachedFromWindow(view: View) = Unit
        })
        webView.loadUrl(pageUrl)
    }

    override fun getView(): View = container

    override fun dispose() {
        closed = true
        channel.setMethodCallHandler(null)
        images.shutdown()
        container.removeAllViews()
        webView.destroy()
    }

    /** WebView.onPause 不会停止网页的声音，要由桥接脚本停掉。 */
    private fun setForeground(value: Boolean) {
        foreground = value
        if (value) webView.onResume()
        webView.evaluateJavascript(
            "window.__kupodForeground&&window.__kupodForeground($value)", null,
        )
        if (!value) webView.onPause()
    }

    /** 从任意线程通知 Dart；视图销毁后不再发送。 */
    private fun notify(method: String, argument: Any? = null) {
        main.post { if (!closed) channel.invokeMethod(method, argument) }
    }

    // ---------- 页面请求 ----------

    private inner class Client : WebViewClient() {
        override fun shouldInterceptRequest(
            view: WebView,
            request: WebResourceRequest,
        ): WebResourceResponse {
            val url = request.url.toString()
            return try {
                when {
                    request.method != "GET" -> empty(204, "No Content")
                    request.url.path == "/__kupod/report" -> reportResponse()
                    !YearReportArchive.isReportHost(url) -> empty(204, "No Content")
                    request.isForMainFrame -> mainPage(url)
                    else -> archive.get(url)
                        ?.let { response(it.contentType, it.file.inputStream()) }
                        ?: empty(404, "Not Found")
                }
            } catch (e: Exception) {
                Log.w(TAG, "资源读取失败 ${request.url.host}${request.url.path}", e)
                if (request.isForMainFrame) notify("failed", "首次打开需要联网")
                empty(404, "Not Found")
            }
        }

        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
            request.url.toString().substringBefore('#') != pageUrl

        override fun onPageFinished(view: WebView, url: String) {
            if (prefetching) return
            prefetching = true
            Thread {
                try {
                    archive.prefetchStatic { closed }
                } catch (e: Exception) {
                    Log.w(TAG, "补齐素材失败", e)
                }
            }.start()
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            notify("failed", "年报页面意外关闭，请重新打开")
            return true
        }
    }

    /** 存档保留原始页面，桥接脚本只在显示时插入。 */
    private fun mainPage(url: String): WebResourceResponse {
        val entry = archive.get(url)
        if (entry == null) {
            notify("failed", "首次打开需要联网")
            return empty(404, "Not Found")
        }
        val bridge = assets.open("year_report_bridge.js").use { it.readBytes().decodeToString() }
        val html = entry.file.readText()
            .replaceFirst("<head>", "<head><script>" + bridge + "</script>")
        return response("text/html; charset=utf-8", html.toByteArray().inputStream())
    }

    private fun reportResponse(): WebResourceResponse {
        val body = JSONObject()
            .put("status", 1)
            .put("errcode", 0)
            .put("data", JSONObject(dataFile.readText()))
        return response("application/json", body.toString().toByteArray().inputStream())
    }

    private fun response(contentType: String, stream: InputStream): WebResourceResponse {
        val charset = contentType.substringAfter("charset=", "").trim().ifEmpty { null }
        return WebResourceResponse(
            contentType.substringBefore(';').trim(), charset, 200, "OK", CORS, stream,
        )
    }

    private fun empty(status: Int, reason: String) = WebResourceResponse(
        "text/plain", null, status, reason, CORS, ByteArrayInputStream(ByteArray(0)),
    )

    private fun fetch(url: String): YearReportArchive.Fetched? {
        if (closed || !YearReportArchive.isReportHost(url)) return null
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Referer", "https://activity.kugou.com/")
            if (connection.responseCode != 200) return null
            return YearReportArchive.Fetched(
                connection.contentType ?: "application/octet-stream",
                connection.inputStream.use { it.readBytes() },
            )
        } finally {
            connection.disconnect()
        }
    }

    // ---------- 页面指令 ----------

    private inner class Bridge {
        @JavascriptInterface
        fun isForeground(): Boolean = foreground

        @JavascriptInterface
        fun collectSongs() = notify("collect")

        @JavascriptInterface
        fun superCall(command: String, json: String): String {
            when (command) {
                // 用户信息：只给账号编号，页面据此判断是本人的年报。
                "101" -> return JSONObject().put("status", 1).put("kugouID", userId)
                    .put("userid", userId).put("token", "").toString()
                "122" -> return JSONObject().put("status", 1).put("version", "11621").toString()
                "124" -> return JSONObject().put("status", 1).put("appid", "3116")
                    .put("clientver", "11621").put("mid", "-").put("uuid", "-")
                    .put("dfid", "-").toString()
                // 页面延伸到透明状态栏下方，标题栏按这个高度让开。
                "231" -> return JSONObject().put("status", 1)
                    .put("dpStatusBarHeight", statusBarDp)
                    .put("dpTitleBarHeight", TITLE_BAR_DP).toString()
                // 返回按钮：Android 版页面用 247，iOS 版用 158。
                "247", "158" -> notify("close")
                "115", "750" -> {
                    val image = imageData(json)
                    main.post { if (image == null) sharePage() else shareImage(image) }
                }
            }
            return "{\"status\":1}"
        }
    }

    /** 结果页的「保存图片」会交出合成好的图；其他页的分享只带链接，返回 null。 */
    private fun imageData(json: String): ByteArray? = runCatching {
        val args = JSONObject(json)
        val data = (args.optJSONObject("shareData") ?: args).optString("imageData")
            .substringAfter("base64,")
        if (data.isEmpty()) null else Base64.decode(data, Base64.DEFAULT)
    }.getOrNull()

    private fun sharePage() = savePageImage { notify("share", it?.path) }

    private fun shareImage(bytes: ByteArray) {
        if (closed) return
        images.execute {
            val isPng = bytes.size > 1 && bytes[1] == 'P'.code.toByte()
            val file = File(pagesDir, if (isPng) "99-result.png" else "99-result.jpg")
            val saved = runCatching {
                pagesDir.mkdirs()
                file.writeBytes(bytes)
            }.onFailure { Log.w(TAG, "总结图保存失败", it) }.isSuccess
            notify("share", if (saved) file.path else null)
        }
    }

    // ---------- 页面截图 ----------

    /**
     * 把当前页存进 pages/，[done] 收到这一页的图片；加载中或翻页动画中收到 null。
     *
     * 截图要先隐去按钮与滑动提示再等几帧，快速翻页时可能来不及；所以从没存过的页面会先
     * 直接留一张，再用干净的画面覆盖。
     */
    private fun savePageImage(done: (File?) -> Unit) {
        if (closed) return done(null)
        currentPage { name, rotated ->
            if (name.isEmpty()) return@currentPage done(null)
            val file = File(pagesDir, "$name.jpg")
            if (file.isFile) saveClean(name, file, done)
            else copyPage { first ->
                if (first == null) return@copyPage done(null)
                // 不等写完就接着截，翻页前才来得及留下干净的画面。
                write(first, rotated, file)
                saveClean(name, file, done)
            }
        }
    }

    private fun saveClean(name: String, file: File, done: (File?) -> Unit) {
        if (closed) return done(null)
        if (shots++ == 0) webView.evaluateJavascript("window.__kupodControls(false)", null)
        webView.postVisualStateCallback(0, object : WebView.VisualStateCallback() {
            override fun onComplete(requestId: Long) {
                webView.invalidate()
                // 网页画面要先送进 Flutter 的纹理，再由 Flutter 合成到屏幕。
                afterFrames(FRAMES_TO_SCREEN) {
                    copyPage { bitmap ->
                        if (closed) return@copyPage
                        if (--shots == 0) {
                            webView.evaluateJavascript("window.__kupodControls(true)", null)
                        }
                        currentPage { now, rotated ->
                            // 等待期间翻走了，画面已不是这一页。
                            if (bitmap != null && now == name) write(bitmap, rotated, file)
                            afterWrites { done(file.takeIf { it.isFile }) }
                        }
                    }
                }
            }
        })
    }

    /** [done] 收到页面标识，以及网页是否把内容转了 90 度（画面宽大于高时）。 */
    private fun currentPage(done: (String, Boolean) -> Unit) =
        webView.evaluateJavascript("window.__kupodPage?window.__kupodPage():''") { value ->
            if (closed) return@evaluateJavascript
            val state = value.trim('"').split(' ')
            val name = state[0].takeIf { it != "null" && PAGE_NAME.matches(it) }.orEmpty()
            done(name, state.getOrNull(1) == "rotated")
        }

    private fun afterFrames(count: Int, action: () -> Unit) {
        if (count == 0) action() else container.postOnAnimation { afterFrames(count - 1, action) }
    }

    /** 从 Flutter 的画面上取下网页区域，WebGL 内容也包含在内。 */
    private fun copyPage(done: (Bitmap?) -> Unit) {
        val surface = flutterSurface()
        if (closed || surface == null || webView.width == 0 || webView.height == 0) {
            return done(null)
        }
        val origin = IntArray(2).also(surface::getLocationInWindow)
        val at = IntArray(2).also(webView::getLocationInWindow)
        val left = at[0] - origin[0]
        val top = at[1] - origin[1]
        val area = Rect(left, top, left + webView.width, top + webView.height)
        val bitmap = Bitmap.createBitmap(webView.width, webView.height, Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(surface, area, bitmap, { code ->
                done(if (code == PixelCopy.SUCCESS) bitmap else null)
            }, main)
        } catch (e: IllegalArgumentException) {
            // 正在切到后台，画面已经释放。
            done(null)
        }
    }

    private fun flutterSurface(): SurfaceView? {
        var parent = container.parent
        while (parent != null && parent !is FlutterView) parent = parent.parent
        val flutterView = parent as? ViewGroup ?: return null
        return (0 until flutterView.childCount).map(flutterView::getChildAt)
            .firstNotNullOfOrNull { it as? SurfaceView }
    }

    private fun write(bitmap: Bitmap, rotated: Boolean, file: File) {
        if (closed) return
        images.execute {
            runCatching {
                pagesDir.mkdirs()
                val upright = if (rotated) turnBack(bitmap) else bitmap
                val tmp = File(pagesDir, "${file.name}.tmp")
                tmp.outputStream().use { upright.compress(Bitmap.CompressFormat.JPEG, 92, it) }
                if (upright !== bitmap) upright.recycle()
                check(tmp.renameTo(file))
            }.onFailure { Log.w(TAG, "页面截图保存失败", it) }
            bitmap.recycle()
        }
    }

    /** 排在已提交的写入之后，回到主线程执行。 */
    private fun afterWrites(action: () -> Unit) =
        images.execute { main.post { if (!closed) action() } }

    /** 网页把内容顺时针转了 90 度，存图时转回正的。 */
    private fun turnBack(bitmap: Bitmap): Bitmap = Bitmap.createBitmap(
        bitmap, 0, 0, bitmap.width, bitmap.height, Matrix().apply { postRotate(-90f) }, true,
    )

    private class Factory(private val messenger: BinaryMessenger) :
        PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
            YearReportView(context, messenger, viewId, args as Map<*, *>)
    }

    companion object {
        private const val TAG = "YearReport"
        private const val VIEW_TYPE = "com.kupod.musicdisk/year_report"
        private const val FRAMES_TO_SCREEN = 4

        /** 页面在 App 外使用的标题栏高度。 */
        private const val TITLE_BAR_DP = 44
        private val PAGE_NAME = Regex("[A-Za-z0-9_-]+")
        private val CORS = mapOf("Access-Control-Allow-Origin" to "*")

        fun register(engine: FlutterEngine) {
            engine.platformViewsController.registry
                .registerViewFactory(VIEW_TYPE, Factory(engine.dartExecutor.binaryMessenger))
        }
    }
}
