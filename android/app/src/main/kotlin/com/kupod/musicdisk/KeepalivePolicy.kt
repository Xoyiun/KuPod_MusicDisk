package com.kupod.musicdisk

import android.content.Context

/** 「常駐保活通知」與「暫停後自動停止保活」：決定暫停後 1002 還要保留多久。 */
internal object KeepalivePolicy {
    private const val PREF_ENABLED = "flutter.settings_keepalive_notification_enabled"
    private const val PREF_IDLE_STOP_MINUTES = "flutter.settings_idle_keepalive_stop_minutes"
    private const val DEFAULT_IDLE_STOP_MINUTES = 10L

    /** 沒有時限（使用者關閉了自動停止）。 */
    const val NO_LIMIT = Long.MAX_VALUE

    /** 還要保留的毫秒數；0 表示不需要。每次現讀設定，改動即時生效。 */
    fun remainingMs(context: Context, pausedAtMs: Long, nowMs: Long): Long {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        return remainingMs(
            enabled = prefs.getBoolean(PREF_ENABLED, false),
            idleStopMinutes = prefs.getLong(PREF_IDLE_STOP_MINUTES, DEFAULT_IDLE_STOP_MINUTES),
            pausedAtMs = pausedAtMs,
            nowMs = nowMs,
        )
    }

    internal fun remainingMs(
        enabled: Boolean,
        idleStopMinutes: Long,
        pausedAtMs: Long,
        nowMs: Long,
    ): Long = when {
        !enabled || pausedAtMs == 0L -> 0L
        idleStopMinutes <= 0L -> NO_LIMIT
        else -> (pausedAtMs + idleStopMinutes * 60_000L - nowMs).coerceAtLeast(0L)
    }
}
