import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/controlled_audio_service.dart';

/// 平台报错后仍保持「想要播放」，恢复出声时不会再发 playing=true；
/// 界面必须靠处理态回到播放中，否则会出现有声音却显示暂停。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ControlledAudioService audio;
  late PlayerProvider player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    audio = ControlledAudioService();
    AudioServiceLoader.setTestOverride(() async => audio);
    player = PlayerProvider(isAndroidForTest: true, isWindowsForTest: false);
    await player.audioReady.timeout(const Duration(seconds: 10));
    final play = player.playPlaylist([
      Song(
        id: 'a',
        title: 'A',
        artist: 'Artist',
        album: 'Album',
        duration: const Duration(seconds: 200),
        url: 'https://media.example/a.mp3',
        isOnline: true,
      ),
    ], 0);
    await audio.waitForPlaylistLoads(1);
    await audio.completeSourceLoad(0);
    await play;
    audio.emitPlaying(true);
    await pumpEventQueue();
    audio.emitError(just_audio.PlayerException(1004, 'boom', 0));
    audio.emitProcessingState(just_audio.ProcessingState.idle);
    await pumpEventQueue();
  });

  tearDown(() async {
    player.dispose();
    await audio.dispose();
    AudioServiceLoader.setTestOverride(null);
  });

  test('报错后显示暂停，重新出声时回到播放中', () async {
    expect(player.isPlaying, isFalse);
    audio.emitProcessingState(just_audio.ProcessingState.ready);
    await pumpEventQueue();
    expect(player.isPlaying, isTrue);
  });

  test('报错后用户按了暂停：迟到的就绪事件不得改回播放中', () async {
    // 平台还没真正停下，此刻上报的仍是「就绪、想要播放」。
    final pausing = audio.pauseCompleter = Completer<void>();
    final pause = player.pause();
    await pumpEventQueue();
    audio.emitProcessingState(just_audio.ProcessingState.ready);
    await pumpEventQueue();
    expect(player.isPlaying, isFalse);
    pausing.complete();
    await pause;
  });

  test('同一首歌重新装载后补回响度，音量均衡继续有效', () async {
    audio.emitPosition(const Duration(seconds: 1));
    await pumpEventQueue();
    audio.volumeNormalizationEnabled = true;
    final resume = player.resume();
    await audio.waitForPlaylistLoads(2);
    PlayerProvider.resolveLocalAudioPath = (_, quality) async => (
      path: 'C:/tmp/a.mp3',
      quality: quality,
      loudnessLufs: -20.0,
      loudnessPeakDb: -6.0,
    );
    addTearDown(() => PlayerProvider.resolveLocalAudioPath = null);
    await audio.completeSourceLoad(1);
    await resume;
    await pumpEventQueue();
    expect(audio.appliedLoudness, [(lufs: -20.0, peakDb: -6.0)]);
  });
}
