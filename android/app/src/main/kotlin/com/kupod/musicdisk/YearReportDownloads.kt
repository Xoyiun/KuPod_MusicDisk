package com.kupod.musicdisk

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * 进行中的年报下载。不属于任何页面，关掉年报也会继续；App 进程结束就停止，下次接着下载。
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

    private class Job {
        @Volatile
        var stopped = false

        /** 已写入存档的百分比，没变就不重写。 */
        var percent = -1
    }

    private val main = Handler(Looper.getMainLooper())
    private val jobs = mutableMapOf<String, Job>()
    private var channel: MethodChannel? = null

    fun register(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                val archivePath = call.argument<String>("archivePath")!!
                when (call.method) {
                    "start" -> {
                        start(call.argument("url")!!, call.argument("dataPath")!!, archivePath)
                        result.success(null)
                    }
                    "stop" -> {
                        jobs.remove(archivePath)?.stopped = true
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** 同一份年报已在下载时沿用原来的，不会重复。 */
    fun start(url: String, dataPath: String, archivePath: String) {
        if (jobs.containsKey(archivePath)) return
        val job = Job()
        jobs[archivePath] = job
        Thread({
            val failed = try {
                YearReportDownload(
                    YearReportArchive(File(archivePath, "web"), ::fetch),
                    url,
                    File(dataPath).readText(),
                    cancelled = { job.stopped },
                    onProgress = { done, total ->
                        main.post { if (!job.stopped) report(archivePath, job, done, total) }
                    },
                ).run().also {
                    if (!job.stopped) markDownloaded(File(archivePath, MARKER), it)
                }
            } catch (e: Exception) {
                Log.w(TAG, "年报下载失败", e)
                null
            }
            main.post {
                if (job.stopped) return@post
                jobs.remove(archivePath)
                channel?.invokeMethod(
                    "finished", mapOf("archivePath" to archivePath, "failed" to failed),
                )
            }
        }, "year-report-download").start()
    }

    /** 已经存齐的不会因为离线重看时补不到零星文件而变回不完整。 */
    private fun markDownloaded(marker: File, failed: Int) {
        val before = if (marker.isFile) marker.readText().toIntOrNull() else null
        if (before == null || failed < before) marker.writeText("$failed")
    }

    private fun report(archivePath: String, job: Job, done: Int, total: Int) {
        val percent = done * 100 / total
        if (percent != job.percent) {
            job.percent = percent
            runCatching { File(archivePath, PERCENT).writeText("$percent") }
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
