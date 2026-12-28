import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:kupod_musicdisk/core/services/audio_service_io.dart'
    show gaplessSourceIndexOf;
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/gapless_next.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/controlled_audio_service.dart';

const _length = Duration(seconds: 200);
const _nearEnd = Duration(seconds: 170);

Song _song(String id) => Song(
  id: id,
  title: id.toUpperCase(),
  artist: 'Artist',
  album: 'Album',
  duration: _length,
  url: 'https://media.example/$id.mp3',
  isOnline: true,
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ControlledAudioService audio;
  late PlayerProvider player;

  Future<void> tick(Duration position) async {
    audio.emitPosition(position);
    await _settle();
  }

  Future<void> start({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues({
      'settings_gapless_enabled': true,
      ...prefs,
    });
    audio = ControlledAudioService();
    AudioServiceLoader.setTestOverride(() async => audio);
    player = PlayerProvider(isAndroidForTest: true, isWindowsForTest: false);
    addTearDown(() async {
      player.dispose();
      await audio.dispose();
      AudioServiceLoader.setTestOverride(null);
    });
    await player.audioReady.timeout(const Duration(seconds: 10));
    await player.refreshCrossfadeSettings();
    final play = player.playPlaylist([_song('a'), _song('b'), _song('c')], 0);
    await audio.waitForPlaylistLoads(1);
    await audio.completeSourceLoad(0);
    await play;
    audio.emitPlaying(true);
    audio.emitDuration(_length);
    // 每首歌的第一个位置事件会重读设置，先走过这一步。
    await tick(const Duration(seconds: 1));
  }

  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => call.method == 'check' ? <String>['wifi'] : null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(
        onListen: (_, events) => events.success(<String>['wifi']),
      ),
    );
  });

  test('快播完时只接一次；自动播到后换成新歌，不重新装载', () async {
    await start();
    expect(audio.edgeSilenceSkipEnabled, isTrue);
    await tick(const Duration(seconds: 100));
    expect(audio.gaplessAppends, isEmpty, reason: '离结尾还远');

    await tick(_nearEnd);
    await tick(_nearEnd + const Duration(seconds: 1));
    expect(audio.gaplessAppends, hasLength(1));
    expect(audio.gaplessAppends.single.tag['songKey'], 'b');
    expect(player.currentSong?.id, 'a');

    // 位置到达结尾但播放器正在自己换歌：不得触发兜底切歌。
    await tick(_length);
    expect(audio.playlistLoads, hasLength(1));

    final tag = audio.gaplessAppends.single.tag;
    audio.emitCurrentTag(tag);
    await _settle();
    expect(player.currentSong?.id, 'b');
    expect(player.currentIndex, 1);
    expect(audio.playlistLoads, hasLength(1));
    expect(audio.gaplessClears, 1, reason: '清掉播完的那一项');

    // 同一项的重复通知不得再推进；下一首照常继续接。
    audio.emitCurrentTag(tag);
    await tick(const Duration(seconds: 1));
    await tick(_nearEnd);
    expect(player.currentSong?.id, 'b');
    expect(audio.gaplessAppends, hasLength(2));
    expect(audio.gaplessAppends.last.tag['songKey'], 'c');
  });

  test('关闭时不接，也不剪静音', () async {
    await start(prefs: {'settings_gapless_enabled': false});
    await tick(_nearEnd);
    expect(audio.gaplessAppends, isEmpty);
    expect(audio.edgeSilenceSkipEnabled, isNot(true));
  });

  test('拖动进度会撤掉已接的下一首，再到结尾时重新接', () async {
    await start();
    await tick(_nearEnd);
    await player.seek(const Duration(seconds: 10));
    await _settle();
    expect(audio.gaplessClears, 1);
    await tick(_nearEnd);
    expect(audio.gaplessAppends, hasLength(2));
  });

  test('改成单曲循环后撤掉，且不再接', () async {
    await start();
    await tick(_nearEnd);
    await player.selectPlayMode(PlayerPlayMode.one);
    await tick(_nearEnd + const Duration(seconds: 1));
    expect(audio.gaplessClears, 1);
    expect(audio.gaplessAppends, hasLength(1));
  });

  test('接歌失败不重试，播完走普通切歌', () async {
    await start();
    audio.nextGaplessAppendError = StateError('boom');
    await tick(_nearEnd);
    await tick(_nearEnd + const Duration(seconds: 1));
    expect(audio.gaplessAppends, isEmpty);
    await tick(_length - const Duration(milliseconds: 100));
    audio.emitCompleted();
    await audio.waitForPlaylistLoads(2).timeout(const Duration(seconds: 5));
    await audio.completeSourceLoad(1);
    await _settle();
    expect(player.currentSong?.id, 'b');
  });

  test('下一首在播放器里出错：当前曲不算失败，改用普通切歌', () async {
    await start();
    await tick(_nearEnd);
    audio.setDiagnosticSnapshot(
      position: _nearEnd,
      bufferedPosition: _length,
      speed: 1,
    );
    await tick(_length - const Duration(seconds: 1));
    audio.emitError(just_audio.PlayerException(2004, 'http', 1));
    await audio.waitForPlaylistLoads(2).timeout(const Duration(seconds: 5));
    await audio.completeSourceLoad(1);
    await _settle();
    expect(player.currentSong?.id, 'b');
  });

  test('撤销与换歌撞在一起：按现在的队列决定下一首', () async {
    await start();
    await tick(_nearEnd);
    final tag = audio.gaplessAppends.single.tag;
    await player.seek(_length - const Duration(milliseconds: 50));
    audio.emitCurrentTag(tag);
    await audio.waitForPlaylistLoads(2).timeout(const Duration(seconds: 5));
    await audio.completeSourceLoad(1);
    await _settle();
    expect(player.currentSong?.id, 'b');
  });

  test('两种过渡都开着时以无缝衔接为准', () async {
    await start(prefs: {'settings_crossfade_enabled': true});
    expect(player.crossfadeEnabled, isFalse);
    await tick(_nearEnd);
    expect(audio.gaplessAppends, hasLength(1));
  });

  test('换歌事件分类', () {
    GaplessTransition c(int? item, int? playing, int? attached, bool valid) =>
        classifyGaplessTransition(
          itemToken: item,
          playingToken: playing,
          attachedToken: attached,
          attachedValid: valid,
        );
    expect(c(null, null, 1, true), GaplessTransition.none);
    expect(c(1, 1, 2, true), GaplessTransition.none);
    expect(c(2, 1, 2, true), GaplessTransition.advance);
    expect(c(2, 1, 2, false), GaplessTransition.stale);
    expect(c(2, 1, null, false), GaplessTransition.stale);
  });

  test('曲目序号换算成来源序号', () {
    expect(gaplessSourceIndexOf(0, [1, 1]), 0);
    expect(gaplessSourceIndexOf(1, [1, 1]), 1);
    expect(gaplessSourceIndexOf(2, [3, 1]), 0);
    expect(gaplessSourceIndexOf(3, [3, 1]), 1);
    expect(gaplessSourceIndexOf(4, [3, 1]), isNull);
  });
}
