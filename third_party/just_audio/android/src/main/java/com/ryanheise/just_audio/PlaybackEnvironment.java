package com.ryanheise.just_audio;

import android.app.ActivityManager;
import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Build;
import androidx.media3.exoplayer.ExoPlayer;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** 会让「显示播放中却没有声音」的系统状态，仅供诊断日志使用。 */
final class PlaybackEnvironment {

    private PlaybackEnvironment() {}

    static Map<String, Object> read(Context context, ExoPlayer player) {
        final Map<String, Object> state = new LinkedHashMap<>();
        state.put("mediaForeground", AudioPlayer.isMediaNotificationForeground());
        final ActivityManager.RunningAppProcessInfo process =
                new ActivityManager.RunningAppProcessInfo();
        ActivityManager.getMyMemoryState(process);
        // 100=前台 125=前台服务 200=可见 400=可随时清除
        state.put("importance", process.importance);
        state.put("playWhenReady", player.getPlayWhenReady());
        state.put("hasFocus", player.hasAudioFocus());
        state.put("suppression", player.getPlaybackSuppressionReason());
        state.put("playerVolume", Math.round(player.getVolume() * 100) / 100.0);
        final AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        if (audio == null) return state;
        state.put("musicVolume", audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                + "/" + audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC));
        // 0=一般 1=响铃 2=通话 3=网络通话
        state.put("audioMode", audio.getMode());
        state.put("outputs", outputTypes(audio));
        return state;
    }

    /** AudioDeviceInfo.TYPE_* 数值；只记类型，不记设备名称。 */
    private static List<Integer> outputTypes(AudioManager audio) {
        final List<Integer> types = new ArrayList<>();
        if (Build.VERSION.SDK_INT < 33) return types;
        final AudioAttributes music = new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build();
        for (AudioDeviceInfo device : audio.getAudioDevicesForAttributes(music)) {
            types.add(device.getType());
        }
        return types;
    }
}
