import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/controlled_audio_service.dart';

/// 暫停後由耳機／通知直接恢復播放（不經過 PlayerProvider.resume）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Song song(String id) => Song(
    id: id,
    title: id,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    url: 'https://media.example/$id.mp3',
    isOnline: true,
  );

  late ControlledAudioService audio;
  late PlayerProvider player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'settings_pause_fade_enabled': false,
    });
    audio = ControlledAudioService();
    AudioServiceLoader.setTestOverride(() async => audio);
    player = PlayerProvider(isAndroidForTest: true, isWindowsForTest: false);
    await player.audioReady;
    final first = song('first');
    final play = player.playPlaylist([first, song('second')], 0);
    await audio.waitForPlaylistLoads(1).timeout(const Duration(seconds: 5));
    await audio.completeSourceLoad(0);
    await play;
    audio.emitPlaying(true);
    await pumpEventQueue();
  });

  tearDown(() async {
    player.dispose();
    await audio.dispose();
    AudioServiceLoader.setTestOverride(null);
  });

  Future<void> complete() async {
    const end = Duration(minutes: 3);
    audio.emitDuration(end);
    audio.setDiagnosticSnapshot(
      position: end,
      bufferedPosition: end,
      speed: 1,
    );
    audio.emitPosition(end);
    await pumpEventQueue();
    audio.emitCompleted();
    await pumpEventQueue();
  }

  test('外部恢復播放後，播完會接著換下一首', () async {
    await player.pause();
    audio.emitPlaying(false);
    await pumpEventQueue();

    audio.emitPlaying(true);
    await pumpEventQueue();
    expect(audio.playCommandCount, 1, reason: '平台已在播，不重複下發');

    await complete();
    expect(player.currentSong?.id, 'second');
  });

  test('暫停尚未落地時遲到的 true 事件不會取消暫停', () async {
    final pausing = player.pause();
    audio.emitPlaying(true);
    await pausing;
    await pumpEventQueue();

    expect(audio.pauseCommandCount, 1);
    audio.emitProcessingState(just_audio.ProcessingState.ready);
    await complete();
    expect(player.currentSong?.id, 'first');
  });
}
