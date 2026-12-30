import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/controlled_audio_service.dart';

const _length = Duration(minutes: 3);
const _paused = Duration(seconds: 90);

Song _song(String id) => Song(
  id: id,
  title: id,
  artist: 'Artist',
  album: 'Album',
  duration: _length,
  url: 'https://media.example/$id.mp3',
  isOnline: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ControlledAudioService audio;
  late PlayerProvider player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    audio = ControlledAudioService();
    AudioServiceLoader.setTestOverride(() async => audio);
    player = PlayerProvider();
    await player.audioReady.timeout(const Duration(seconds: 10));
    final play = player.playSong(_song('first'));
    await audio.waitForPlaylistLoads(1);
    await audio.completeSourceLoad(0);
    await play;
    audio
      ..emitDuration(_length)
      ..emitPosition(_paused);
    await pumpEventQueue();
  });

  tearDown(() async {
    player.dispose();
    await audio.dispose();
    AudioServiceLoader.setTestOverride(null);
  });

  test('恢復播放時重新載入同一首歌，時長與位置都不歸零', () async {
    await player.pause();
    audio.emitProcessingState(just_audio.ProcessingState.idle);
    await pumpEventQueue();

    final resume = player.resume();
    await audio.waitForPlaylistLoads(2);
    // 載入期間平台回報「沒有時長、位置從 0 開始」。
    audio
      ..emitDuration(null)
      ..emitPosition(Duration.zero);
    await pumpEventQueue();
    expect(player.duration, _length, reason: '沒有時長時播放條會畫在起點');
    expect(player.position, _paused);

    const refreshed = Duration(minutes: 3, seconds: 1);
    audio.emitDuration(refreshed);
    await audio.completeSourceLoad(1);
    await resume;
    await pumpEventQueue();
    expect(player.duration, refreshed, reason: '載入完成後採用新的時長');
    expect(player.position, _paused);
  });

  test('換成另一首歌時，舊的時長不保留', () async {
    final play = player.playSong(_song('second'));
    await audio.waitForPlaylistLoads(2);
    audio.emitDuration(null);
    await pumpEventQueue();
    expect(player.duration, isNull);
    await audio.completeSourceLoad(1);
    await play;
  });
}
