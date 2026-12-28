package com.ryanheise.just_audio;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import org.junit.Before;
import org.junit.Test;

/** 只剪歌曲最前与最后的静音；曲中、拖动、变速都不得少掉任何一段。 */
public class EdgeSilenceAudioProcessorTest {

  private static final int SR = 48000;
  private static final int CH = 2;
  private static final int FRAME = CH * 2;

  private final List<Long> notices = new ArrayList<>();
  private EdgeSilenceAudioProcessor processor;

  @Before
  public void setUp() throws Exception {
    processor = new EdgeSilenceAudioProcessor(notices::add);
    processor.setEnabled(true);
    processor.configure(new AudioProcessor.AudioFormat(SR, CH, C.ENCODING_PCM_16BIT));
  }

  private static byte[] pcm(double seconds, int amplitude) {
    final int frames = (int) Math.round(SR * seconds);
    final ByteBuffer b = ByteBuffer.allocate(frames * FRAME).order(ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i < frames; i++) {
      final short v = (short) (i % 2 == 0 ? amplitude : -amplitude);
      b.putShort(v);
      b.putShort(v);
    }
    return b.array();
  }

  private static byte[] silence(double seconds) {
    return pcm(seconds, 0);
  }

  private static byte[] tone(double seconds) {
    return pcm(seconds, 8000);
  }

  private static byte[] join(byte[]... parts) {
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] p : parts) out.write(p, 0, p.length);
    return out.toByteArray();
  }

  private void drain(ByteArrayOutputStream out) {
    final ByteBuffer b = processor.getOutput();
    final byte[] bytes = new byte[b.remaining()];
    b.get(bytes);
    out.write(bytes, 0, bytes.length);
  }

  /** 用不对齐 10ms 的小块送入，贴近解码器的实际输出。 */
  private byte[] feed(byte[] data) {
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    final int chunk = 1152 * FRAME;
    for (int i = 0; i < data.length; i += chunk) {
      processor.queueInput(
          ByteBuffer.wrap(data, i, Math.min(chunk, data.length - i))
              .slice()
              .order(ByteOrder.LITTLE_ENDIAN));
      drain(out);
    }
    return out.toByteArray();
  }

  private byte[] end() {
    final ByteArrayOutputStream out = new ByteArrayOutputStream();
    processor.queueEndOfStream();
    drain(out);
    return out.toByteArray();
  }

  private static double seconds(byte[] b) {
    return b.length / (double) (SR * FRAME);
  }

  @Test
  public void trimsLeadingAndTrailingSilenceAndReportsLeading() {
    processor.requestStart(true);
    processor.flush();
    byte[] out = feed(join(silence(1), tone(10), silence(1.5)));
    processor.onTrackBoundary();
    out = join(out, end());
    assertArrayEquals(tone(10), out);
    assertEquals(SR, processor.getLeadingTrimmedFrames());
  }

  @Test
  public void keepsPausesInsideTheTrack() {
    final byte[] song = join(tone(3), silence(2), tone(3));
    processor.requestStart(true);
    processor.flush();
    byte[] out = feed(song);
    processor.onTrackBoundary();
    assertArrayEquals(song, join(out, end()));
    assertEquals(0, processor.getLeadingTrimmedFrames());
  }

  @Test
  public void seekIntoSilenceKeepsEverything() {
    processor.requestStart(false);
    processor.flush();
    final byte[] rest = join(silence(1), tone(5));
    assertArrayEquals(rest, join(feed(rest), end()));
    assertEquals(0, processor.getLeadingTrimmedFrames());
  }

  @Test
  public void rebuildInsideASilentPassageLosesNothing() {
    // 变速：曲中静音还扣着时处理链排空并重建。
    processor.requestStart(true);
    processor.flush();
    final byte[] before = join(tone(5), silence(0.8));
    final byte[] after = join(silence(0.7), tone(5));
    byte[] out = join(feed(before), end());
    processor.flush();
    out = join(out, feed(after), end());
    assertArrayEquals(join(before, after), out);
  }

  @Test
  public void nextTrackAfterBoundaryIsTrimmedAgain() {
    processor.requestStart(true);
    processor.flush();
    byte[] first = feed(join(tone(10), silence(1)));
    processor.onTrackBoundary();
    first = join(first, end());
    assertArrayEquals(tone(10), first);
    // sink 在换歌时可能连续重建两次（新格式 + 对时），开头信号不能因此丢失。
    processor.flush();
    processor.queueEndOfStream();
    processor.flush();
    final byte[] second = join(feed(join(silence(0.5), tone(4))), end());
    assertArrayEquals(tone(4), second);
    assertEquals(SR / 2, processor.getLeadingTrimmedFrames());
    assertEquals(Arrays.asList(1_500_000L), notices);
  }

  @Test
  public void lastTrackKeepsItsTailAndInitialLoadGivesNoNotice() {
    final byte[] body = join(tone(5), silence(1));
    processor.requestStart(true);
    processor.flush();
    assertArrayEquals(body, join(feed(join(silence(1), body)), end()));
    assertEquals(new ArrayList<Long>(), notices);
  }

  @Test
  public void longSilentIntroIsKept() {
    final byte[] song = join(silence(6), tone(5));
    processor.requestStart(true);
    processor.flush();
    assertArrayEquals(song, join(feed(song), end()));
    assertEquals(0, processor.getLeadingTrimmedFrames());
  }

  @Test
  public void entirelySilentTrackIsKept() {
    processor.requestStart(true);
    processor.flush();
    byte[] out = feed(silence(3));
    processor.onTrackBoundary();
    assertArrayEquals(silence(3), join(out, end()));
  }

  @Test
  public void trailingTrimNeverExceedsOneFifth() {
    processor.requestStart(true);
    processor.flush();
    byte[] out = feed(join(tone(4), silence(6)));
    processor.onTrackBoundary();
    assertEquals(8.0, seconds(join(out, end())), 0.02);
  }

  @Test
  public void disabledIsByteExactAndTurningOffReleasesHeldAudio() {
    processor.setEnabled(false);
    processor.requestStart(true);
    processor.flush();
    final byte[] song = join(silence(1), tone(1), silence(1));
    assertArrayEquals(song, join(feed(song), end()));

    processor.setEnabled(true);
    processor.requestStart(true);
    processor.flush();
    byte[] out = feed(silence(1));
    processor.setEnabled(false);
    out = join(out, feed(tone(1)), end());
    assertArrayEquals(join(silence(1), tone(1)), out);
  }
}
