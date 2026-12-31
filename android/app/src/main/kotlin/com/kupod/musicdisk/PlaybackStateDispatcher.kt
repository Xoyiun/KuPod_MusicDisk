package com.kupod.musicdisk

/**
 * 播放狀態與服務生命週期的單一轉移入口。
 *
 * 把「通知已滑掉狀態的解除時機（playbackRequested）」、「啟動中暫存狀態（pendingState）」
 * 與「服務啟動／前台降級／啟動被拒」集中到同一個不依賴 Android 框架的狀態調度器裡，
 * 避免新增異常分支時漏掉解除標記，也讓核心流程能直接用 JUnit 驗證。
 */
class PlaybackStateDispatcher<S : Any>(
    private val port: Port<S>,
) {
    interface Port<S : Any> {
        /** 服務實例目前是否已建立。 */
        fun isServiceRunning(): Boolean

        /** 收到明確播放意圖；必須在任何服務啟動嘗試與狀態套用之前執行。 */
        fun notifyPlaybackRequested()

        /** 服務已在線，直接套用狀態。 */
        fun applyState(state: S)

        /**
         * 嘗試啟動服務。
         * @param fallbackToForeground `false` 為普通啟動，`true` 為前景應急啟動（1002）。
         * @return 系統是否接受啟動請求；被系統拒絕（IllegalStateException）時回傳 `false`。
         */
        fun startService(fallbackToForeground: Boolean): Boolean

        /** 普通啟動與前景應急啟動皆被系統拒絕時的補救出口（例如透過 injectCover 補回通知 1001）。 */
        fun onStartRejected(state: S)

        /** 明確結束播放時清理服務與通知。 */
        fun onStopPlayback()
    }

    var pendingState: S? = null
        private set

    fun submit(state: S, isPlaying: Boolean) {
        // 不變量：只要收到播放意圖，立刻先解除「通知已滑掉」狀態。
        // 無論後續服務已在線、正常啟動、降級為 1002 或被系統拒絕啟動，通知 1001 都必須能恢復。
        if (isPlaying) {
            port.notifyPlaybackRequested()
        }

        if (port.isServiceRunning()) {
            pendingState = null
            port.applyState(state)
            return
        }

        // 暫停不為此拉起服務；但啟動途中的暫停必須覆蓋掉待套用的播放態。
        if (!isPlaying && pendingState == null) {
            return
        }

        pendingState = state
        if (port.startService(fallbackToForeground = false)) {
            return
        }
        if (port.startService(fallbackToForeground = true)) {
            return
        }

        pendingState = null
        port.onStartRejected(state)
    }

    fun consumePending(): S? {
        val state = pendingState
        pendingState = null
        return state
    }

    fun clearPending() {
        pendingState = null
    }

    fun stop() {
        pendingState = null
        port.onStopPlayback()
    }
}
