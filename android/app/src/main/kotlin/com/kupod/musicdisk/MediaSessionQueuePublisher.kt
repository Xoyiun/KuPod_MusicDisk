package com.kupod.musicdisk

import android.net.Uri
import android.os.Bundle
import androidx.media3.session.MediaSessionService
import androidx.media3.session.legacy.MediaDescriptionCompat
import androidx.media3.session.legacy.MediaSessionCompat
import com.ryanheise.just_audio.AudioPlayer
import java.util.Objects

/**
 * 標準 MediaSession 播放佇列廣播控制器（對齊 YouTube Music `MediaSession` 佇列發布模型）。
 *
 * 設計重點：
 * 1. **滑動視窗裁切**：比照 YouTube Music（預設上限 25 首），以當前播放索引為中心裁切，
 *    避免大型歌單塞爆 Binder IPC、藍牙 AVRCP 與 Wear OS / 車機控制器記憶體。
 * 2. **內容雜湊去重**：以視窗內條目、標題與 `activeQueueItemId` 的雜湊判斷是否真的變動，
 *    避免重複呼叫 `setQueue` / `setPlaybackState` 造成系統端抖動。
 * 3. **完整描述欄位**：補齊 `mediaId`、`title`、`subtitle`（歌手）、`description`（專輯）
 *    與 `iconUri`（有效封面 URI），並保證每筆 `queueId` 唯一。
 * 4. **權威播放項同步**：同步寫入 `activeQueueItemId` 與佇列本身，讓 `PlaybackState`
 *    的 `activeQueueItemId` 與 `ACTION_SKIP_TO_QUEUE_ITEM` 精準對應外部佇列而非單曲 Timeline。
 */
object MediaSessionQueuePublisher {

    /** 對齊 YouTube Music 預設佇列廣播上限。 */
    const val MAX_QUEUE_WINDOW_SIZE = 25

    /** 播放項距離視窗邊緣少於這個數量時，才重新以它為中心。 */
    private const val WINDOW_EDGE_MARGIN = 5

    /** 預設佇列標題。 */
    const val DEFAULT_QUEUE_TITLE = "目前佇列"

    /** `UNKNOWN_QUEUE_ID` 在 Java 層為 `int (-1)`，轉成 `Long` 供 Kotlin 嚴格型別使用。 */
    private val UNKNOWN_QUEUE_ID: Long = MediaSessionCompat.QueueItem.UNKNOWN_ID.toLong()

    @Volatile
    private var lastPublishedHash: Int = 0

    @Volatile
    private var hasPublishedOnce: Boolean = false

    @Volatile
    private var publishedMediaIds: Map<Long, String> = emptyMap()

    /** 上次發布的視窗起點；沿用它可避免每次換歌都讓手錶上的清單整段平移。 */
    @Volatile
    private var lastWindowStart: Int = 0

    /**
     * 發布播放佇列至活躍的 `MediaSession`。
     *
     * @param items 完整目前播放佇列快照。
     * @param activeIndex 當前播放曲目在 [items] 中的索引（未知或無效時傳 `< 0`）。
     * @param title 佇列標題。
     * @param force 若為 `true`，略過雜湊去重強制重發。
     */
    @JvmStatic
    @JvmOverloads
    fun publish(
        items: List<VivoMixLibrary.Item>,
        activeIndex: Int = -1,
        title: CharSequence = DEFAULT_QUEUE_TITLE,
        force: Boolean = false,
    ) {
        if (items.isEmpty()) {
            val hash = Objects.hash(0, title, UNKNOWN_QUEUE_ID)
            if (!force && hasPublishedOnce && hash == lastPublishedHash) return
            hasPublishedOnce = true
            lastPublishedHash = hash
            publishedMediaIds = emptyMap()
            MediaSessionService.setExternalQueue(
                null,
                title,
                UNKNOWN_QUEUE_ID,
            )
            AudioPlayer.applyExternalQueueToActiveSession()
            return
        }

        val safeActiveIndex = if (activeIndex in items.indices) activeIndex else -1
        val (windowStart, windowEnd) = computeWindowBounds(
            size = items.size,
            activeIndex = safeActiveIndex,
            maxWindowSize = MAX_QUEUE_WINDOW_SIZE,
            previousStart = lastWindowStart,
        )
        lastWindowStart = windowStart

        val queueItems = ArrayList<MediaSessionCompat.QueueItem>(windowEnd - windowStart)
        val idMap = HashMap<Long, String>(windowEnd - windowStart)
        var contentHash = Objects.hash(windowStart, windowEnd, title)

        for (index in windowStart until windowEnd) {
            val item = items[index]
            val queueId = index.toLong()
            // 防禦重複 queueId（比照 MediaSessionCompat 唯一性約束）
            if (!idMap.containsKey(queueId)) {
                val iconUri = parseValidArtworkUri(item.artworkUri)
                val extras = Bundle().apply {
                    if (item.durationMs > 0L) {
                        putLong("android.media.metadata.DURATION", item.durationMs)
                    }
                    putString("com.kupod.musicdisk.SONG_ID", item.songId)
                }
                val description = MediaDescriptionCompat.Builder()
                    .setMediaId(item.mediaId)
                    .setTitle(item.title)
                    .setSubtitle(item.artist)
                    .setDescription(item.album)
                    .setIconUri(iconUri)
                    .setExtras(extras)
                    .build()
                queueItems.add(MediaSessionCompat.QueueItem(description, queueId))
                idMap[queueId] = if (item.songId.isNotEmpty()) "queue:${item.songId}" else item.mediaId
                contentHash = Objects.hash(
                    contentHash,
                    queueId,
                    item.mediaId,
                    item.title,
                    item.artist,
                    item.album,
                    iconUri?.toString(),
                    item.durationMs,
                )
            }
        }

        val activeQueueId = if (safeActiveIndex >= 0 && idMap.containsKey(safeActiveIndex.toLong())) {
            safeActiveIndex.toLong()
        } else {
            UNKNOWN_QUEUE_ID
        }
        val finalHash = Objects.hash(contentHash, activeQueueId)

        if (!force && hasPublishedOnce && finalHash == lastPublishedHash) {
            return
        }

        hasPublishedOnce = true
        lastPublishedHash = finalHash
        publishedMediaIds = idMap

        android.util.Log.i(
            "KuPodQueue",
            "publish: total=${items.size} window=[$windowStart,$windowEnd) activeId=$activeQueueId title=$title",
        )
        MediaSessionService.setExternalQueue(queueItems, title, activeQueueId)
        AudioPlayer.applyExternalQueueToActiveSession()
    }

    /**
     * 當佇列清單本身未變、僅切換目前播放索引時呼叫；
     * 自動滑動 25 首視窗並即時更新 `activeQueueItemId`。
     */
    @JvmStatic
    fun updateActiveIndex(activeIndex: Int) {
        val current = VivoMixLibrary.currentList()
        if (current.isEmpty()) return
        publish(current, activeIndex)
    }

    /**
     * 將系統/藍牙/手錶/車機回傳的 `onSkipToQueueItem(queueId)` 對應回 `mediaId`。
     */
    @JvmStatic
    fun resolveMediaIdForQueueId(queueId: Long): String? {
        if (queueId < 0L || queueId > Int.MAX_VALUE) return null
        return publishedMediaIds[queueId]
            ?: VivoMixLibrary.currentList().getOrNull(queueId.toInt())?.let {
                if (it.songId.isNotEmpty()) "queue:${it.songId}" else it.mediaId
            }
    }

    /** 清除去重快取（例如登出或重置會話時呼叫）。 */
    @JvmStatic
    fun reset() {
        hasPublishedOnce = false
        lastPublishedHash = 0
        publishedMediaIds = emptyMap()
        MediaSessionService.setExternalQueue(
            null,
            null,
            UNKNOWN_QUEUE_ID,
        )
    }

    /**
     * 以 `activeIndex` 為中心計算長度不超過 `maxWindowSize` 的半開區間 `[start, end)`。
     * 對齊 YouTube Music `Lhex;->j` 的 `Math.max` / `Math.min` 視窗裁切策略。
     *
     * 傳入 [previousStart] 時，播放項離視窗邊緣還有 [WINDOW_EDGE_MARGIN] 首以上就沿用原視窗。
     */
    internal fun computeWindowBounds(
        size: Int,
        activeIndex: Int,
        maxWindowSize: Int = MAX_QUEUE_WINDOW_SIZE,
        previousStart: Int = -1,
    ): Pair<Int, Int> {
        if (size <= 0 || maxWindowSize <= 0) return 0 to 0
        if (size <= maxWindowSize) return 0 to size
        if (activeIndex < 0) return 0 to maxWindowSize
        if (previousStart in 0..(size - maxWindowSize)) {
            val previousEnd = previousStart + maxWindowSize
            val first = if (previousStart == 0) 0 else previousStart + WINDOW_EDGE_MARGIN
            val last = if (previousEnd == size) size else previousEnd - WINDOW_EDGE_MARGIN
            if (activeIndex in first until last) return previousStart to previousEnd
        }
        val half = maxWindowSize / 2
        val start = (activeIndex - half).coerceIn(0, size - maxWindowSize)
        val end = (start + maxWindowSize).coerceAtMost(size)
        return start to end
    }

    private fun parseValidArtworkUri(raw: String?): Uri? {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty()) return null
        val uri = try {
            Uri.parse(value)
        } catch (_: Throwable) {
            return null
        }
        val scheme = uri.scheme?.lowercase() ?: return null
        return if (scheme in VALID_ICON_SCHEMES) uri else null
    }

    private val VALID_ICON_SCHEMES = setOf("http", "https", "content", "file", "android.resource")
}
