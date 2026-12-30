import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// 平台回報的事件帶著「上次更新的位置與時間」。緩衝進度變化時會重送同一組舊值，
/// 若剛好落在暫停／恢復的瞬間，不能拿來當現在位置（播放條會彈到起點再回來）。
class _Platform extends JustAudioPlatform {
  late _FakePlayer player;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = _FakePlayer(request.id);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);

  final _events = StreamController<PlaybackEventMessage>.broadcast();
  Duration _position = Duration.zero;
  DateTime _updatedAt = DateTime.now();
  bool _playing = false;

  /// 等同原生端的 bufferWatcher：位置與時間都不更新，只重送。
  void sendWithoutUpdating() => _events.add(
    PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updateTime: _updatedAt,
      updatePosition: _position,
      bufferedPosition: const Duration(minutes: 1),
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ),
  );

  void _update() {
    final now = DateTime.now();
    if (_playing) _position += now.difference(_updatedAt);
    _updatedAt = now;
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => const Stream.empty();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _position = request.initialPosition ?? Duration.zero;
    _updatedAt = DateTime.now();
    sendWithoutUpdating();
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    sendWithoutUpdating();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    _update();
    _playing = true;
    sendWithoutUpdating();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    sendWithoutUpdating();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    _update();
    _playing = false;
    sendWithoutUpdating();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    sendWithoutUpdating();
    _position = request.position ?? Duration.zero;
    _updatedAt = DateTime.now();
    sendWithoutUpdating();
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('暫停、恢復、跳轉時收到舊事件，位置不會彈走', () async {
    final platform = _Platform();
    JustAudioPlatform.instance = platform;
    final player = AudioPlayer(
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
      handleAudioSessionActivation: false,
    );
    await player.setAudioSource(
      AudioSource.uri(Uri.parse('https://audio.invalid/a.mp3')),
    );
    unawaited(player.play());
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final positions = <int>[];
    final sub = player.positionStream.listen(
      (p) => positions.add(p.inMilliseconds),
    );
    await player.pause();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final paused = player.position.inMilliseconds;
    expect(positions.every((p) => p > 400), isTrue, reason: '暫停：$positions');

    positions.clear();
    unawaited(player.play());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // 舊事件的時間停在暫停那刻，直接採用會多算整段暫停的時間。
    expect(
      positions.every((p) => p >= paused - 60 && p < paused + 300),
      isTrue,
      reason: '恢復（暫停於 $paused）：$positions',
    );

    positions.clear();
    await player.seek(const Duration(minutes: 2));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      positions.every((p) => p >= 120000 && p < 121000),
      isTrue,
      reason: '跳轉：$positions',
    );
    await sub.cancel();
  });
}
