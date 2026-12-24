package androidx.media3.session;

import static org.junit.Assert.assertEquals;

import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.Timeline;
import org.junit.Test;

public class ExternalQueueTimelineTest {

  private static MediaItem item(String id) {
    return new MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(new MediaMetadata.Builder().setTitle("title " + id).build())
        .build();
  }

  private static ExternalQueueTimeline.Queue queue(String... ids) {
    MediaItem[] items = new MediaItem[ids.length];
    long[] queueIds = new long[ids.length];
    long[] durationsUs = new long[ids.length];
    for (int i = 0; i < ids.length; i++) {
      items[i] = item(ids[i]);
      queueIds[i] = 10 + i;
      durationsUs[i] = (i + 1) * 1_000_000L;
    }
    return new ExternalQueueTimeline.Queue(items, queueIds, durationsUs);
  }

  /** 播放器只載入一首的 Timeline。 */
  private static Timeline playerTimeline(MediaItem item, long durationUs) {
    return new Timeline() {
      @Override
      public int getWindowCount() {
        return 1;
      }

      @Override
      public Window getWindow(int index, Window window, long projectionUs) {
        return window.set(
            "player", item, null, C.TIME_UNSET, C.TIME_UNSET, C.TIME_UNSET, true, false, null, 0,
            durationUs, 0, 0, 0);
      }

      @Override
      public int getPeriodCount() {
        return 1;
      }

      @Override
      public Period getPeriod(int index, Period period, boolean setIds) {
        return period.set("player", "player", 0, durationUs, 0);
      }

      @Override
      public int getIndexOfPeriod(Object uid) {
        return 0;
      }

      @Override
      public Object getUidOfPeriod(int index) {
        return "player";
      }
    };
  }

  @Test
  public void reportsWholeQueueAndKeepsPlayerWindowForCurrentItem() {
    MediaItem playing = item("");
    ExternalQueueTimeline timeline =
        new ExternalQueueTimeline(
            queue("a", "b", "c"), /* currentIndex= */ 1, playerTimeline(playing, 9_000_000L), 0);

    assertEquals(3, timeline.getWindowCount());
    Timeline.Window current = timeline.getWindow(1, new Timeline.Window());
    assertEquals("b", current.mediaItem.mediaId);
    assertEquals("title ", current.mediaItem.mediaMetadata.title);
    assertEquals(9_000_000L, current.durationUs);
    assertEquals(1, current.firstPeriodIndex);
    Timeline.Window next = timeline.getWindow(2, new Timeline.Window());
    assertEquals("c", next.mediaItem.mediaId);
    assertEquals(3_000_000L, next.durationUs);
  }

  @Test
  public void currentItemWithoutTitleUsesQueueData() {
    ExternalQueueTimeline timeline =
        new ExternalQueueTimeline(
            queue("a", "b"), /* currentIndex= */ 1, playerTimeline(MediaItem.EMPTY, 1), 0);

    assertEquals(
        "title b", timeline.getWindow(1, new Timeline.Window()).mediaItem.mediaMetadata.title);
  }

  @Test
  public void periodsMapToTheirOwnWindow() {
    ExternalQueueTimeline timeline =
        new ExternalQueueTimeline(
            queue("a", "b", "c"), /* currentIndex= */ 1, playerTimeline(item("b"), 1), 0);

    for (int i = 0; i < 3; i++) {
      Timeline.Period period = timeline.getPeriod(i, new Timeline.Period(), /* setIds= */ true);
      assertEquals(i, period.windowIndex);
      assertEquals(i, timeline.getIndexOfPeriod(period.uid));
    }
  }

  @Test
  public void indexFollowsPlayingSongEvenWhenAppIndexIsStale() {
    assertEquals(2, queue("a", "b", "c").indexOf("c", /* activeQueueId= */ 11));
  }

  @Test
  public void duplicateSongsUseAppIndex() {
    assertEquals(2, queue("a", "b", "a").indexOf("a", /* activeQueueId= */ 12));
    assertEquals(0, queue("a", "b", "a").indexOf("a", /* activeQueueId= */ 11));
  }

  @Test
  public void songOutsideQueueIsNotMapped() {
    assertEquals(C.INDEX_UNSET, queue("a").indexOf("x", 10));
  }

  @Test
  public void appIndexIsUsedUntilSongIdIsKnown() {
    assertEquals(1, queue("a", "b").indexOf("", /* activeQueueId= */ 11));
    assertEquals(C.INDEX_UNSET, queue("a", "b").indexOf("", /* activeQueueId= */ -1));
  }
}
