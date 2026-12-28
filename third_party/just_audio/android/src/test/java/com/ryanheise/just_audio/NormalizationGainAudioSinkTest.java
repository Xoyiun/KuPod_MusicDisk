package com.ryanheise.just_audio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotSame;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import org.junit.Before;
import org.junit.Test;

/** 下层没收完一段声音时，不论增益怎么变，都必须拿回同一个 buffer。 */
public class NormalizationGainAudioSinkTest {

  /** 与 DefaultAudioSink 同样的规则：没收完之前只接受同一个对象，否则抛错。 */
  private static final class StrictSink {
    ByteBuffer pending;
    int acceptBytes = Integer.MAX_VALUE;
    ByteBuffer last;
    final List<Short> samples = new ArrayList<>();

    AudioSink proxy() {
      return (AudioSink)
          Proxy.newProxyInstance(
              AudioSink.class.getClassLoader(),
              new Class<?>[] {AudioSink.class},
              (self, method, args) -> {
                switch (method.getName()) {
                  case "handleBuffer":
                    return handle((ByteBuffer) args[0]);
                  case "flush":
                  case "reset":
                    pending = null;
                    return null;
                  default:
                    return null;
                }
              });
    }

    private boolean handle(ByteBuffer buffer) {
      if (pending != null && pending != buffer) throw new IllegalArgumentException();
      last = buffer;
      int budget = acceptBytes;
      while (buffer.hasRemaining() && budget >= 2) {
        samples.add(buffer.getShort());
        budget -= 2;
      }
      pending = buffer.hasRemaining() ? buffer : null;
      return pending == null;
    }
  }

  private StrictSink inner;
  private NormalizationGainAudioSink sink;

  @Before
  public void setUp() throws Exception {
    inner = new StrictSink();
    sink = NormalizationGainAudioSink.wrap(inner.proxy());
    sink.configure(
        new Format.Builder()
            .setSampleMimeType(MimeTypes.AUDIO_RAW)
            .setPcmEncoding(C.ENCODING_PCM_16BIT)
            .setSampleRate(48000)
            .setChannelCount(1)
            .build(),
        0,
        null);
  }

  private static ByteBuffer pcm(int count, int value) {
    final ByteBuffer b = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i < count; i++) b.putShort((short) (value + i));
    b.flip();
    return b;
  }

  @Test
  public void turningGainOnWhileABufferIsPendingDoesNotSwapIt() throws Exception {
    final ByteBuffer first = pcm(4, 1000);
    inner.acceptBytes = 4;
    assertFalse(sink.handleBuffer(first, 0, 1));
    sink.setNormalizationGainDb(6.0206, 0);
    assertTrue(sink.handleBuffer(first, 0, 1));
    assertEquals(List.of((short) 1000, (short) 1001, (short) 1002, (short) 1003), inner.samples);

    // 下一段才套用新增益。
    inner.samples.clear();
    inner.acceptBytes = Integer.MAX_VALUE;
    final ByteBuffer second = pcm(2, 1000);
    assertTrue(sink.handleBuffer(second, 100, 1));
    assertNotSame(second, inner.last);
    assertEquals(2000, inner.samples.get(0), 2);
  }

  @Test
  public void turningGainOffWhileABufferIsPendingDoesNotSwapIt() throws Exception {
    sink.setNormalizationGainDb(6.0206, 0);
    final ByteBuffer first = pcm(4, 1000);
    inner.acceptBytes = 4;
    assertFalse(sink.handleBuffer(first, 0, 1));
    sink.setNormalizationGainDb(0, 0);
    assertTrue(sink.handleBuffer(first, 0, 1));
    // 剩下的一半接着播，不会从头重播这一段。
    assertEquals(4, inner.samples.size());
    assertEquals(2006, inner.samples.get(3), 2);
  }

  @Test
  public void flushForgetsThePendingBuffer() throws Exception {
    sink.setNormalizationGainDb(6.0206, 0);
    inner.acceptBytes = 2;
    assertFalse(sink.handleBuffer(pcm(4, 1000), 0, 1));
    sink.flush();
    inner.acceptBytes = Integer.MAX_VALUE;
    inner.samples.clear();
    assertTrue(sink.handleBuffer(pcm(1, 3000), 0, 1));
    assertEquals(6000, inner.samples.get(0), 2);
  }

  @Test
  public void unityGainPassesTheOriginalBuffer() throws Exception {
    final ByteBuffer b = pcm(2, 5);
    assertTrue(sink.handleBuffer(b, 0, 1));
    assertSame(b, inner.last);
  }
}
