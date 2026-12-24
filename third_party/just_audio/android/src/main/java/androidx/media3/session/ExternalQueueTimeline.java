package androidx.media3.session;

import android.os.Bundle;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.Timeline;
import androidx.media3.common.util.Util;
import androidx.media3.session.legacy.MediaDescriptionCompat;
import androidx.media3.session.legacy.MediaSessionCompat.QueueItem;
import java.util.List;

/**
 * 對 Media3 控制端呈現的完整佇列。
 *
 * <p>ExoPlayer 只載入當前曲目，佇列由 App 維護；直接回報播放器的 Timeline，Media3 控制端（例如
 * Galaxy Watch）就只看得到一首。當前項沿用播放器的真實視窗，其餘項取自 {@link
 * MediaSessionService#externalQueue}。
 */
/* package */ final class ExternalQueueTimeline extends Timeline {

  private static final String EXTRA_SONG_ID = "com.kupod.musicdisk.SONG_ID";
  private static final String EXTRA_DURATION = "android.media.metadata.DURATION";

  /** 佇列轉換結果；佇列物件不變時可重複使用。 */
  static final class Queue {
    final MediaItem[] items;
    final long[] queueIds;
    final long[] durationsUs;

    Queue(MediaItem[] items, long[] queueIds, long[] durationsUs) {
      this.items = items;
      this.queueIds = queueIds;
      this.durationsUs = durationsUs;
    }

    static Queue from(List<QueueItem> source) {
      int size = source.size();
      MediaItem[] items = new MediaItem[size];
      long[] queueIds = new long[size];
      long[] durationsUs = new long[size];
      for (int i = 0; i < size; i++) {
        QueueItem item = source.get(i);
        MediaDescriptionCompat description = item.getDescription();
        @Nullable Bundle extras = description.getExtras();
        @Nullable String songId = extras == null ? null : extras.getString(EXTRA_SONG_ID);
        long durationMs = extras == null ? 0 : extras.getLong(EXTRA_DURATION, 0);
        items[i] =
            new MediaItem.Builder()
                .setMediaId(songId == null ? "" : songId)
                .setMediaMetadata(
                    new MediaMetadata.Builder()
                        .setTitle(description.getTitle())
                        .setArtist(description.getSubtitle())
                        .setAlbumTitle(description.getDescription())
                        .setArtworkUri(description.getIconUri())
                        .setIsBrowsable(false)
                        .setIsPlayable(true)
                        .build())
                .build();
        queueIds[i] = item.getQueueId();
        durationsUs[i] = durationMs > 0 ? Util.msToUs(durationMs) : C.TIME_UNSET;
      }
      return new Queue(items, queueIds, durationsUs);
    }

    /**
     * 找出曲目在佇列中的位置，不在佇列時回傳 {@link C#INDEX_UNSET}。
     *
     * <p>換歌時 App 的索引較晚送達，所以以曲目 id 為準；同一首重複出現或還沒有 id 時才用 App 的索引。
     */
    int indexOf(String mediaId, long activeQueueId) {
      int first = C.INDEX_UNSET;
      for (int i = 0; i < items.length; i++) {
        if (!mediaId.isEmpty() && !items[i].mediaId.equals(mediaId)) {
          continue;
        }
        if (queueIds[i] == activeQueueId) {
          return i;
        }
        if (first == C.INDEX_UNSET && !mediaId.isEmpty()) {
          first = i;
        }
      }
      return first;
    }
  }

  final Queue queue;
  final int currentIndex;
  final Timeline playerTimeline;
  private final int playerIndex;
  private final MediaItem currentItem;

  ExternalQueueTimeline(
      Queue queue, int currentIndex, Timeline playerTimeline, int playerIndex) {
    this.queue = queue;
    this.currentIndex = currentIndex;
    this.playerTimeline = playerTimeline;
    this.playerIndex = playerIndex;
    MediaItem playing = playerTimeline.getWindow(playerIndex, new Window()).mediaItem;
    MediaItem queued = queue.items[currentIndex];
    // 新來源剛載入時播放器還沒有標題，先用佇列中的資料，避免歌單裡出現空白項。
    this.currentItem =
        playing.mediaMetadata.title == null
            ? queued
            : playing.buildUpon().setMediaId(queued.mediaId).build();
  }

  @Override
  public int getWindowCount() {
    return queue.items.length;
  }

  @Override
  public Window getWindow(int windowIndex, Window window, long defaultPositionProjectionUs) {
    if (windowIndex == currentIndex) {
      playerTimeline.getWindow(playerIndex, window, defaultPositionProjectionUs);
      window.uid = queue.queueIds[windowIndex];
      window.mediaItem = currentItem;
      window.firstPeriodIndex = windowIndex;
      window.lastPeriodIndex = windowIndex;
      return window;
    }
    return window.set(
        queue.queueIds[windowIndex],
        queue.items[windowIndex],
        /* manifest= */ null,
        /* presentationStartTimeMs= */ C.TIME_UNSET,
        /* windowStartTimeMs= */ C.TIME_UNSET,
        /* elapsedRealtimeEpochOffsetMs= */ C.TIME_UNSET,
        /* isSeekable= */ true,
        /* isDynamic= */ false,
        /* liveConfiguration= */ null,
        /* defaultPositionUs= */ 0,
        queue.durationsUs[windowIndex],
        /* firstPeriodIndex= */ windowIndex,
        /* lastPeriodIndex= */ windowIndex,
        /* positionInFirstPeriodUs= */ 0);
  }

  @Override
  public int getPeriodCount() {
    return queue.items.length;
  }

  @Override
  public Period getPeriod(int periodIndex, Period period, boolean setIds) {
    @Nullable Object uid = setIds ? queue.queueIds[periodIndex] : null;
    if (periodIndex == currentIndex) {
      int playerPeriod = playerTimeline.getWindow(playerIndex, new Window()).firstPeriodIndex;
      playerTimeline.getPeriod(playerPeriod, period, setIds);
      period.id = uid;
      period.uid = uid;
      period.windowIndex = periodIndex;
      return period;
    }
    return period.set(
        uid, uid, periodIndex, queue.durationsUs[periodIndex], /* positionInWindowUs= */ 0);
  }

  @Override
  public int getIndexOfPeriod(Object uid) {
    if (uid instanceof Long) {
      for (int i = 0; i < queue.queueIds.length; i++) {
        if (queue.queueIds[i] == (Long) uid) {
          return i;
        }
      }
    }
    return C.INDEX_UNSET;
  }

  @Override
  public Object getUidOfPeriod(int periodIndex) {
    return queue.queueIds[periodIndex];
  }
}
