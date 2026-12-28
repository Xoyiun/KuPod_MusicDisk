package com.ryanheise.just_audio;

import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;

/**
 * 无缝衔接：只剪掉每首歌**最前面和最后面**的静音，曲中的停顿一律保留。
 *
 * <p>判断「现在是不是歌的开头 / 结尾」只认明确的信号，不从音频内容或链路重建去猜：
 *
 * <ul>
 *   <li>开头：{@link #requestStart}（从 0 载入 / 拖回 0）或 {@link #onTrackBoundary}
 *       （原生队列换到下一首）。变速、拖到曲中同样会重建处理链，但不带这两个信号，
 *       因此不会误剪曲中静音。
 *   <li>结尾：只有 {@link #onTrackBoundary}。后面没有下一首时剪了也不会提早结束
 *       （播放器仍会等到曲长走完），所以不剪。
 * </ul>
 *
 * <p>剪掉的片头长度由 {@link #getLeadingTrimmedFrames} 回报，AudioSink 把它加回播放位置，
 * 歌词与进度条才能继续对准原曲时间。结尾不用回报：换到下一首时位置会重新对时。
 *
 * <p>除 {@link #setEnabled} 与 {@link #requestStart} 外，都在播放线程调用。
 */
public final class EdgeSilenceAudioProcessor extends BaseAudioProcessor {
    private static final double SILENCE_THRESHOLD_DBFS = -60.0;
    private static final int BLOCKS_PER_SECOND = 100;
    /** 片头超过 5 秒仍无声就当成作品的一部分，整段保留。 */
    private static final int MAX_LEADING_BLOCKS = 5 * BLOCKS_PER_SECOND;
    private static final int MAX_TRAILING_BLOCKS = 10 * BLOCKS_PER_SECOND;
    private static final int TRAILING_RING_SLOTS = MAX_TRAILING_BLOCKS + 1;
    /** 结尾最多剪掉已播内容的两成，避免把很短的曲目剪没。 */
    private static final double MAX_TRAILING_RATIO = 0.2;

    private static final int REQUEST_NONE = -1;
    private static final int REQUEST_MIDDLE = 0;
    private static final int REQUEST_START = 1;

    /** 换歌时实际剪掉了多少静音；在播放线程回调。 */
    public interface Listener {
        void onSilenceSkipped(long skippedUs);
    }

    @Nullable private final Listener listener;
    private volatile boolean enabled;
    private volatile int startRequest = REQUEST_NONE;
    private volatile long leadingTrimmedFrames;

    private boolean boundaryPending;
    /** 上一首被剪掉的结尾（微秒），等下一首出声时一起通知；负数表示没有等待中的换歌。 */
    private long boundaryTrimmedUs = -1;
    /** 下一段数据是否从歌的开头开始；重建可能连续发生多次，直到真的收到数据才算用掉。 */
    private boolean nextDataAtStart;

    private int channelCount = 2;
    private int bytesPerFrame = 4;
    private int blockFrames = 1;
    private int blockBytes = 4;
    private double silenceSumLimit;
    private byte[] partial = new byte[4];
    private int partialBytes;
    private final ByteArrayOutputStream leading = new ByteArrayOutputStream();
    private int leadingBlocks;
    private byte[] trailingRing = new byte[0];
    private int trailingHead;
    private int trailingCount;
    private long totalFrames;
    private boolean atStart;
    private boolean everAudible;

    public EdgeSilenceAudioProcessor(@Nullable Listener listener) {
        this.listener = listener;
    }

    public void setEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    /** 载入或拖动之前调用：{@code fromStart} 表示接下来的音频从歌的开头开始。 */
    public void requestStart(boolean fromStart) {
        startRequest = fromStart ? REQUEST_START : REQUEST_MIDDLE;
    }

    /** 原生队列即将从上一首换到下一首。 */
    public void onTrackBoundary() {
        boundaryPending = true;
        boundaryTrimmedUs = 0;
    }

    /** 这一首被剪掉的片头长度（帧）；链路重建后归零。 */
    public long getLeadingTrimmedFrames() {
        return leadingTrimmedFrames;
    }

    @Override
    public boolean isActive() {
        // 始终留在链里：Media3 只在重建时更新启用中的处理器，返回 false 会让
        // 播放中打开开关要等到下次重建才生效。关闭时逐字节透传。
        return true;
    }

    @Override
    public AudioFormat onConfigure(AudioFormat format) throws UnhandledAudioFormatException {
        if (format.encoding != C.ENCODING_PCM_16BIT
                || format.sampleRate <= 0
                || format.channelCount <= 0) {
            throw new UnhandledAudioFormatException(format);
        }
        return format;
    }

    @Override
    protected void onFlush() {
        final int request = startRequest;
        if (request != REQUEST_NONE) {
            startRequest = REQUEST_NONE;
            boundaryTrimmedUs = -1;
            nextDataAtStart = request == REQUEST_START;
        } else if (boundaryPending) {
            nextDataAtStart = true;
        }
        boundaryPending = false;
        leadingTrimmedFrames = 0;
        // 新格式在 configure 之后、flush 时才生效；在这里更新尺寸，
        // 才不会用新格式去切上一首还没排空的数据。
        if (inputAudioFormat.sampleRate > 0 && inputAudioFormat.channelCount > 0) {
            applyFormat(inputAudioFormat);
        }
        clearHeld();
        atStart = nextDataAtStart;
    }

    private void applyFormat(AudioFormat format) {
        final int frames = Math.max(1, format.sampleRate / BLOCKS_PER_SECOND);
        if (channelCount == format.channelCount
                && blockFrames == frames
                && trailingRing.length > 0) {
            return;
        }
        channelCount = format.channelCount;
        bytesPerFrame = channelCount * 2;
        blockFrames = frames;
        blockBytes = blockFrames * bytesPerFrame;
        partial = new byte[blockBytes];
        trailingRing = new byte[blockBytes * TRAILING_RING_SLOTS];
        final double threshold =
                Short.MAX_VALUE * Math.pow(10.0, SILENCE_THRESHOLD_DBFS / 20.0) * channelCount;
        silenceSumLimit = threshold * threshold * blockFrames;
    }

    private void clearHeld() {
        partialBytes = 0;
        leading.reset();
        leadingBlocks = 0;
        trailingHead = 0;
        trailingCount = 0;
        totalFrames = 0;
        everAudible = false;
    }

    private boolean hasHeld() {
        return partialBytes > 0 || leadingBlocks > 0 || trailingCount > 0;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        if (!inputBuffer.hasRemaining()) return;
        nextDataAtStart = false;
        if (!enabled) {
            atStart = false;
            if (!hasHeld()) {
                final ByteBuffer target = replaceOutputBuffer(inputBuffer.remaining());
                target.put(inputBuffer);
                target.flip();
                return;
            }
            // 播放中关掉开关：先把扣住的静音原样放出来，不能少一段。
            final ByteArrayOutputStream out = new ByteArrayOutputStream();
            releaseHeld(out);
            final byte[] rest = new byte[inputBuffer.remaining()];
            inputBuffer.get(rest);
            out.write(rest, 0, rest.length);
            emit(out);
            return;
        }
        final ByteArrayOutputStream out = new ByteArrayOutputStream(inputBuffer.remaining());
        while (inputBuffer.hasRemaining()) {
            final int take = Math.min(blockBytes - partialBytes, inputBuffer.remaining());
            inputBuffer.get(partial, partialBytes, take);
            partialBytes += take;
            if (partialBytes == blockBytes) {
                partialBytes = 0;
                processBlock(out);
            }
        }
        emit(out);
    }

    @Override
    protected void onQueueEndOfStream() {
        final ByteArrayOutputStream out = new ByteArrayOutputStream();
        // 排空也可能只是因为变速或时间修正，那不是歌的结尾，扣住的内容要全部放出来。
        // 整段都没有声音也不剪：剪成零长度会让播放器直接跳过这一首。
        if (enabled && everAudible && boundaryPending) {
            finishTrack(out);
        } else {
            releaseHeld(out);
        }
        emit(out);
    }

    private void processBlock(ByteArrayOutputStream out) {
        totalFrames += blockFrames;
        if (!isSilentBlock()) {
            if (atStart) {
                atStart = false;
                leadingTrimmedFrames = (long) leadingBlocks * blockFrames;
                leading.reset();
                leadingBlocks = 0;
            }
            if (!everAudible) {
                everAudible = true;
                reportBoundary();
            }
            releaseTrailing(trailingCount, out);
            out.write(partial, 0, blockBytes);
            return;
        }
        if (atStart) {
            leading.write(partial, 0, blockBytes);
            leadingBlocks++;
            if (leadingBlocks == MAX_LEADING_BLOCKS) {
                atStart = false;
                releaseLeading(out);
            }
            return;
        }
        final int slot = (trailingHead + trailingCount) % TRAILING_RING_SLOTS;
        System.arraycopy(partial, 0, trailingRing, slot * blockBytes, blockBytes);
        trailingCount++;
        if (trailingCount > MAX_TRAILING_BLOCKS) releaseTrailing(1, out);
    }

    private void finishTrack(ByteArrayOutputStream out) {
        final int allowed = (int) Math.min(
                MAX_TRAILING_BLOCKS,
                (long) (totalFrames * MAX_TRAILING_RATIO / blockFrames));
        final int dropped = Math.min(trailingCount, allowed);
        releaseTrailing(trailingCount - dropped, out);
        // 与丢弃结尾同一时刻记下长度；格式可能在换到下一首时改变，所以先换算成时间。
        boundaryTrimmedUs = blocksToUs(dropped);
        // 不足一块（<10ms）的尾巴：前面的静音被剪掉时一起丢，否则照放。
        if (trailingCount == 0) out.write(partial, 0, partialBytes);
        clearHeld();
    }

    /** 换歌后第一次出声：上一首的结尾与这一首的开头都已确定，合并通知一次。 */
    private void reportBoundary() {
        if (boundaryTrimmedUs < 0) return;
        final long skippedUs =
                boundaryTrimmedUs + blocksToUs((int) (leadingTrimmedFrames / blockFrames));
        boundaryTrimmedUs = -1;
        if (skippedUs > 0 && listener != null) listener.onSilenceSkipped(skippedUs);
    }

    private static long blocksToUs(int blocks) {
        return blocks * (C.MICROS_PER_SECOND / BLOCKS_PER_SECOND);
    }

    /** 按原本的顺序放出所有扣住的内容。 */
    private void releaseHeld(ByteArrayOutputStream out) {
        releaseLeading(out);
        releaseTrailing(trailingCount, out);
        out.write(partial, 0, partialBytes);
        partialBytes = 0;
    }

    private void releaseLeading(ByteArrayOutputStream out) {
        final byte[] held = leading.toByteArray();
        out.write(held, 0, held.length);
        leading.reset();
        leadingBlocks = 0;
    }

    private void releaseTrailing(int count, ByteArrayOutputStream out) {
        for (int i = 0; i < count; i++) {
            out.write(trailingRing, trailingHead * blockBytes, blockBytes);
            trailingHead = (trailingHead + 1) % TRAILING_RING_SLOTS;
        }
        trailingCount -= count;
    }

    private boolean isSilentBlock() {
        double sumSquares = 0.0;
        for (int base = 0; base < blockBytes; base += bytesPerFrame) {
            int monoSum = 0;
            for (int c = 0; c < channelCount; c++) {
                final int lo = partial[base + c * 2] & 0xff;
                final int hi = partial[base + c * 2 + 1];
                monoSum += Math.abs((hi << 8) | lo);
            }
            sumSquares += (double) monoSum * monoSum;
        }
        return sumSquares < silenceSumLimit;
    }

    private void emit(ByteArrayOutputStream out) {
        if (out.size() == 0) return;
        final ByteBuffer target = replaceOutputBuffer(out.size());
        target.put(out.toByteArray());
        target.flip();
    }
}
