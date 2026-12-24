package com.kupod.musicdisk

import android.content.Context

/**
 * 記住「行程死亡前是否正在播放」，供系統重啟 [AudioPlaybackService] 時決定要不要續播。
 *
 * 正常暫停、停止都會清除標記；只有行程被系統強殺才會留下。標記取出即失效，
 * 避免續播後再次崩潰時反覆拉起。
 */
internal object PlaybackRecovery {
    private const val PREFS_NAME = "playback_recovery"
    private const val KEY_LAST_PLAYING_AT = "last_playing_at"

    /** 超過這段時間才被重啟就不再續播，避免音樂在使用者意料之外響起。 */
    internal const val MAX_AGE_MS = 5 * 60 * 1000L

    fun markPlaying(context: Context) {
        prefs(context).edit().putLong(KEY_LAST_PLAYING_AT, System.currentTimeMillis()).apply()
    }

    fun clear(context: Context) {
        prefs(context).edit().remove(KEY_LAST_PLAYING_AT).apply()
    }

    fun consume(context: Context): Boolean {
        val lastPlayingAt = prefs(context).getLong(KEY_LAST_PLAYING_AT, 0L)
        clear(context)
        return shouldResume(lastPlayingAt, System.currentTimeMillis())
    }

    internal fun shouldResume(lastPlayingAt: Long, now: Long): Boolean =
        lastPlayingAt > 0L && now - lastPlayingAt in 0..MAX_AGE_MS

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
}
