package com.kupod.musicdisk

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/** 年报下载通知的内容与按钮。 */
object YearReportNotifications {
    private const val TAG = "YearReport"
    private const val CHANNEL_ID = "kupod_musicdisk_year_report_download"

    const val ACTION_PAUSE = "com.kupod.musicdisk.YEAR_REPORT_PAUSE"
    const val ACTION_RESUME = "com.kupod.musicdisk.YEAR_REPORT_RESUME"
    const val ACTION_STOP = "com.kupod.musicdisk.YEAR_REPORT_STOP"

    /** 下载中的通知由前台服务持有；暂停与结果另用一个编号，不受它结束影响。 */
    fun runningId(request: YearReportRequest) = idOf("running", request.archivePath)
    private fun noticeId(archivePath: String) = idOf("notice", archivePath)

    private fun idOf(kind: String, path: String) = "$kind:$path".hashCode()

    fun running(context: Context, request: YearReportRequest, percent: Int): Notification =
        builder(context, request, "正在下载 ${request.year} 年报")
            .setContentText(if (percent < 0) "正在准备…" else "$percent%")
            .setProgress(100, percent.coerceAtLeast(0), percent < 0)
            .setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, "暂停", action(context, ACTION_PAUSE, request))
            .addAction(0, "停止", action(context, ACTION_STOP, request))
            .build()

    fun showPaused(context: Context, request: YearReportRequest, percent: Int) = show(
        context,
        request,
        builder(context, request, "${request.year} 年报下载已暂停")
            .setContentText("已下载 ${percent.coerceAtLeast(0)}%")
            .setProgress(100, percent.coerceAtLeast(0), false)
            .addAction(0, "继续", action(context, ACTION_RESUME, request))
            .addAction(0, "停止", action(context, ACTION_STOP, request))
            // 划掉暂停的通知就不会再有继续的入口，等同停止。
            .setDeleteIntent(action(context, ACTION_STOP, request)),
    )

    /** [failed] 是没下载成功的数量；连网页都取不到时为 null。 */
    fun showResult(context: Context, request: YearReportRequest, failed: Int?) {
        val complete = failed == 0
        val builder = builder(
            context, request, "${request.year} 年报${if (complete) "已下载完成" else "没有下载完整"}",
        ).setAutoCancel(true).setContentText(
            when (failed) {
                0 -> "没有网络也能重看"
                null -> "请检查网络后重试"
                else -> "有 $failed 项没有下载成功"
            },
        )
        if (!complete) builder.addAction(0, "重试", action(context, ACTION_RESUME, request))
        show(context, request, builder)
    }

    fun cancelNotice(context: Context, archivePath: String) =
        NotificationManagerCompat.from(context).cancel(noticeId(archivePath))

    private fun show(
        context: Context,
        request: YearReportRequest,
        builder: NotificationCompat.Builder,
    ) = notify(context, noticeId(request.archivePath), builder.build())

    fun notify(context: Context, id: Int, notification: Notification) {
        try {
            NotificationManagerCompat.from(context).notify(id, notification)
        } catch (e: SecurityException) {
            // 用户没有给通知权限：下载照常进行，只是看不到通知。
            Log.w(TAG, "没有通知权限", e)
        }
    }

    private fun builder(context: Context, request: YearReportRequest, title: String) =
        NotificationCompat.Builder(context, ensureChannel(context))
            .setSmallIcon(R.drawable.ic_stat_kupod)
            .setContentTitle(title)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(openApp(context, request))

    private fun ensureChannel(context: Context): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, "年报下载", NotificationManager.IMPORTANCE_LOW,
                ).apply { setShowBadge(false) },
            )
        }
        return CHANNEL_ID
    }

    private const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

    private fun openApp(context: Context, request: YearReportRequest): PendingIntent? =
        context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
            PendingIntent.getActivity(context, noticeId(request.archivePath), it, FLAGS)
        }

    /** 附上完整的下载内容：App 进程结束后，暂停的通知仍能继续下载。 */
    private fun action(context: Context, action: String, request: YearReportRequest) =
        PendingIntent.getBroadcast(
            context,
            noticeId(request.archivePath),
            request.writeTo(Intent(context, YearReportActionReceiver::class.java).setAction(action)),
            FLAGS,
        )
}

/** 通知上的暂停、继续与停止。 */
class YearReportActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val request = YearReportRequest.readFrom(intent) ?: return
        YearReportDownloads.attach(context)
        when (intent.action) {
            YearReportNotifications.ACTION_PAUSE -> YearReportDownloads.pause(request.archivePath)
            YearReportNotifications.ACTION_RESUME -> YearReportDownloads.start(request)
            YearReportNotifications.ACTION_STOP -> YearReportDownloads.stop(request.archivePath)
        }
    }
}

/**
 * 下载期间的前台服务，让 App 退到后台或锁屏时也能继续；下载本身在 [YearReportDownloads]。
 */
class YearReportDownloadService : Service() {
    private var foregroundId: Int? = null
    private val shown = mutableSetOf<Int>()
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        starting = false
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kupod:year_report_download")
            .apply { acquire(WAKE_LOCK_TIMEOUT_MS) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 启动后必须先进入前台，即使下载在服务起来之前就结束了。
        val request = intent?.let(YearReportRequest::readFrom)
        if (foregroundId == null && request != null) {
            enterForeground(
                YearReportNotifications.runningId(request),
                YearReportNotifications.running(this, request, -1),
            )
        }
        refresh()
        return START_NOT_STICKY
    }

    /** 让通知与下载中的项目一致；没有下载时结束服务。 */
    fun refresh() {
        val running = YearReportDownloads.running().associateBy {
            YearReportNotifications.runningId(it.request)
        }
        if (running.isEmpty()) {
            shown.forEach { NotificationManagerCompat.from(this).cancel(it) }
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            // 之后新的下载要重新启动服务，不能交给正在结束的这一个。
            instance = null
            stopSelf()
            return
        }
        for ((id, job) in running) {
            val notification = YearReportNotifications.running(this, job.request, job.percent)
            // 前台通知所属的下载结束后，由另一份下载接手。
            if (foregroundId !in running) enterForeground(id, notification)
            else YearReportNotifications.notify(this, id, notification)
        }
        (shown - running.keys).forEach { NotificationManagerCompat.from(this).cancel(it) }
        shown.clear()
        shown += running.keys
    }

    private fun enterForeground(id: Int, notification: Notification) {
        foregroundId = id
        shown += id
        try {
            ServiceCompat.startForeground(
                this, id, notification,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                } else {
                    0
                },
            )
        } catch (e: Exception) {
            Log.w(TAG, "无法进入前台，改为普通下载", e)
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 用户开启了「划掉后台自动退出」时照做，否则继续下载。
        if (SwipeExitPolicy.shouldSwipeExit(applicationContext)) {
            SwipeExitPolicy.executeExit(applicationContext)
            return
        }
        super.onTaskRemoved(rootIntent)
    }

    /** Android 15 起系统限制每天的后台下载时长，到时必须立刻结束服务。 */
    override fun onTimeout(startId: Int, fgsType: Int) {
        YearReportDownloads.pauseAll()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        wakeLock?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "YearReport"
        private const val WAKE_LOCK_TIMEOUT_MS = 60 * 60 * 1000L

        private var instance: YearReportDownloadService? = null

        /** 已要求启动、还没建立；期间的变化由它启动后自己读取。 */
        private var starting = false

        /** 下载状态改变时调用；[request] 是目前任一份下载中的年报。 */
        fun sync(context: Context, request: YearReportRequest?) {
            val service = instance
            if (service != null) return service.refresh()
            if (starting || request == null) return
            try {
                ContextCompat.startForegroundService(
                    context,
                    request.writeTo(Intent(context, YearReportDownloadService::class.java)),
                )
                starting = true
            } catch (e: Exception) {
                // App 在后台时系统可能不允许启动；下载照常进行，只是没有通知。
                Log.w(TAG, "无法启动下载服务", e)
            }
        }
    }
}
