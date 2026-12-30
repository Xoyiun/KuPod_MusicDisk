package com.kupod.musicdisk

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** 一份年报的下载内容。 */
data class YearReportRequest(val url: String, val dataPath: String, val archivePath: String) {
    /** 存档文件夹以 `_<年份>` 结尾。 */
    val year: String get() = archivePath.takeLast(4)

    fun writeTo(intent: Intent): Intent = intent
        .putExtra("url", url)
        .putExtra("dataPath", dataPath)
        .putExtra("archivePath", archivePath)

    companion object {
        fun readFrom(intent: Intent): YearReportRequest? {
            return YearReportRequest(
                intent.getStringExtra("url") ?: return null,
                intent.getStringExtra("dataPath") ?: return null,
                intent.getStringExtra("archivePath") ?: return null,
            )
        }
    }
}

/**
 * 进行中的年报下载。不属于任何页面，关掉年报也会继续；[YearReportDownloadService] 让它在后台
 * 不被系统中断，并在通知上提供暂停与停止。中断后再下载会跳过已存好的素材。
 *
 * 除了 [fetch]，都只在主线程使用。
 */
object YearReportDownloads {
    private const val TAG = "YearReport"
    private const val CHANNEL = "com.kupod.musicdisk/year_report_download"

    /** 完整跑过一轮后写入，内容是没下载成功的数量；Dart 侧据此判断要不要再询问。 */
    private const val MARKER = "downloaded"

    /** 下载到的百分比，供选单在重开 App 后显示。 */
    private const val PERCENT = "percent"

    /** [quiet]：本来就存齐，只是打开年报时再核对一轮，不显示通知。 */
    class Job(val request: YearReportRequest, val quiet: Boolean) {
        @Volatile
        var stopped = false

        /** 已写入存档的百分比，没变就不重写；总数还没算出来时为 -1。 */
        var percent = -1
    }

    private val main = Handler(Looper.getMainLooper())
    private val jobs = mutableMapOf<String, Job>()

    /** 还在写入的存档，每个执行绪一项；停止后要等手上的素材写完才移除。 */
    private val active = mutableListOf<String>()

    /** 正在导入或删除的存档，期间不开始下载。 */
    private val locked = mutableSetOf<String>()
    private var channel: MethodChannel? = null
    private var context: Context? = null

    fun attach(context: Context) {
        this.context = context.applicationContext
    }

    fun register(context: Context, engine: FlutterEngine) {
        attach(context)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                fun archivePath() = call.argument<String>("archivePath")!!
                fun archivePaths() = call.argument<List<String>>("archivePaths")!!
                when (call.method) {
                    "start" -> {
                        start(call.argument("url")!!, call.argument("dataPath")!!, archivePath())
                        result.success(null)
                    }
                    "stop" -> {
                        stop(archivePath())
                        result.success(null)
                    }
                    "active" -> result.success(active.distinct())
                    "lock" -> {
                        val free = archivePaths().none { it in active }
                        if (free) {
                            locked += archivePaths()
                            // 存档即将改变，暂停或失败的通知不再适用。
                            archivePaths().forEach(::cancelNotice)
                        }
                        result.success(free)
                    }
                    "unlock" -> {
                        locked -= archivePaths().toSet()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** 要显示通知的下载。 */
    fun running(): List<Job> = jobs.values.filterNot { it.quiet }

    fun start(url: String, dataPath: String, archivePath: String) =
        start(YearReportRequest(url, dataPath, archivePath))

    /** 开始或继续下载；同一份年报已在下载时沿用原来的，不会重复。 */
    fun start(request: YearReportRequest) {
        val archivePath = request.archivePath
        if (jobs.containsKey(archivePath)) return
        cancelNotice(archivePath)
        if (archivePath in locked) {
            main.post { notifyFinished(archivePath, null) }
            return
        }
        val job = Job(request, quiet = readFailed(archivePath) == 0)
        jobs[archivePath] = job
        active += archivePath
        notifyActive()
        syncService()
        Thread({
            val failed = try {
                YearReportDownload(
                    YearReportArchive(File(archivePath, "web"), ::fetch),
                    request.url,
                    File(request.dataPath).readText(),
                    cancelled = { job.stopped },
                    onProgress = { done, total ->
                        main.post { if (!job.stopped) report(job, done, total) }
                    },
                ).run().also {
                    if (!job.stopped) markDownloaded(archivePath, it)
                }
            } catch (e: Exception) {
                Log.w(TAG, "年报下载失败", e)
                null
            }
            main.post {
                active -= archivePath
                notifyActive()
                if (job.stopped) return@post
                jobs.remove(archivePath)
                syncService()
                val context = context
                if (!job.quiet && context != null) {
                    YearReportNotifications.showResult(context, request, failed)
                }
                notifyFinished(archivePath, failed)
            }
        }, "year-report-download").start()
    }

    /** 暂停：停止下载，但保留可以继续的通知。 */
    fun pause(archivePath: String) {
        val job = jobs.remove(archivePath) ?: return
        job.stopped = true
        syncService()
        // 总数还没算出来就暂停时，沿用上次存下的百分比。
        val percent = job.percent.takeIf { it >= 0 } ?: readNumber(archivePath, PERCENT) ?: 0
        context?.let { YearReportNotifications.showPaused(it, job.request, percent) }
        channel?.invokeMethod("paused", mapOf("archivePath" to archivePath))
    }

    fun pauseAll() = running().forEach { pause(it.request.archivePath) }

    fun stop(archivePath: String) {
        jobs.remove(archivePath)?.stopped = true
        cancelNotice(archivePath)
        syncService()
        channel?.invokeMethod("stopped", mapOf("archivePath" to archivePath))
    }

    private fun cancelNotice(archivePath: String) {
        context?.let { YearReportNotifications.cancelNotice(it, archivePath) }
    }

    private fun syncService() {
        context?.let { YearReportDownloadService.sync(it, running().firstOrNull()?.request) }
    }

    private fun notifyActive() {
        channel?.invokeMethod("active", mapOf("archivePaths" to active.distinct()))
    }

    private fun notifyFinished(archivePath: String, failed: Int?) {
        channel?.invokeMethod(
            "finished", mapOf("archivePath" to archivePath, "failed" to failed),
        )
    }

    private fun readFailed(archivePath: String): Int? = readNumber(archivePath, MARKER)

    private fun readNumber(archivePath: String, name: String): Int? =
        File(archivePath, name).takeIf { it.isFile }?.readText()?.toIntOrNull()

    /** 已经存齐的不会因为离线重看时补不到零星文件而变回不完整。 */
    private fun markDownloaded(archivePath: String, failed: Int) {
        val before = readFailed(archivePath)
        if (before == null || failed < before) File(archivePath, MARKER).writeText("$failed")
    }

    private fun report(job: Job, done: Int, total: Int) {
        val archivePath = job.request.archivePath
        val percent = done * 100 / total
        if (percent != job.percent) {
            job.percent = percent
            runCatching { File(archivePath, PERCENT).writeText("$percent") }
            syncService()
        }
        channel?.invokeMethod(
            "progress", mapOf("archivePath" to archivePath, "done" to done, "total" to total),
        )
    }

    /** 服务器明确没有时返回 null；连不上或服务器暂时出错时抛出 [IOException]。 */
    fun fetch(url: String): YearReportArchive.Fetched? {
        if (!YearReportArchive.isReportHost(url)) return null
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Referer", "https://activity.kugou.com/")
            val status = connection.responseCode
            if (status == 429 || status >= 500) throw IOException("HTTP $status")
            if (status != 200) return null
            return YearReportArchive.Fetched(
                connection.contentType ?: "application/octet-stream",
                connection.inputStream.use { it.readBytes() },
            )
        } finally {
            connection.disconnect()
        }
    }
}
