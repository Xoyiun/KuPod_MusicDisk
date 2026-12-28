package com.ryanheise.just_audio;

import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.exoplayer.audio.DefaultAudioSink;

/** 把 {@link EdgeSilenceAudioProcessor} 剪掉的片头长度交给 AudioSink，用来修正播放位置。 */
final class EdgeTrimAudioProcessorChain extends DefaultAudioSink.DefaultAudioProcessorChain
        implements DefaultAudioSink.LeadingTrimReporter {

    private final EdgeSilenceAudioProcessor edgeSilence;

    /** [edgeSilence] 会接在 [processors] 之后，剪的是最终要送出的声音。 */
    EdgeTrimAudioProcessorChain(
            EdgeSilenceAudioProcessor edgeSilence, AudioProcessor... processors) {
        super(append(processors, edgeSilence));
        this.edgeSilence = edgeSilence;
    }

    private static AudioProcessor[] append(AudioProcessor[] processors, AudioProcessor last) {
        final AudioProcessor[] all = new AudioProcessor[processors.length + 1];
        System.arraycopy(processors, 0, all, 0, processors.length);
        all[processors.length] = last;
        return all;
    }

    @Override
    public long getLeadingTrimmedFrames() {
        return edgeSilence.getLeadingTrimmedFrames();
    }
}
