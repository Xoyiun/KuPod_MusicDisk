import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/controlled_audio_service.dart';

/// 通知封面源每首歌只切換一次：網路圖 → 本地快取。
///
/// 每次更新都來回改寫封面 URI 時，原生會反覆重發媒體通知，換歌當下超過系統的
/// 通知頻率上限而被丟棄，封面就可能停在空白。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.kupod.musicdisk/floating_lyric');
  const remote = 'http://example.test/cover.jpg';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final artUrls = <String?>[];
  late Directory cacheDir;

  setUp(() {
    artUrls.clear();
    cacheDir = Directory.systemTemp.createTempSync('notification_artwork');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'updateNotification') {
        artUrls.add((call.arguments as Map)['artUrl'] as String?);
      }
      return true;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    PlayerProvider.resolveLocalArtworkPath = null;
    AudioServiceLoader.setTestOverride(null);
    cacheDir.deleteSync(recursive: true);
  });

  test('解析到本地封面後，後續更新不再退回網路圖', () async {
    SharedPreferences.setMockInitialValues({});
    String? cached;
    PlayerProvider.resolveLocalArtworkPath = (_) async => cached;
    final audio = ControlledAudioService();
    AudioServiceLoader.setTestOverride(() async => audio);
    final player = PlayerProvider();
    try {
      await player.audioReady;
      final play = player.playSong(
        Song(
          id: 'artwork-song',
          title: 'Title',
          artist: 'Artist',
          album: 'Album',
          duration: const Duration(minutes: 3),
          isOnline: true,
          url: 'http://example.test/song.mp3',
          artworkUri: remote,
        ),
      );
      await audio.waitForPlaylistLoads(1).timeout(const Duration(seconds: 5));
      await audio.completeSourceLoad(0);
      await play;
      await pumpEventQueue();
      expect(artUrls, isNotEmpty);
      expect(artUrls.toSet(), {remote}, reason: '尚未快取時沿用網路圖');

      artUrls.clear();
      final temp = File('${cacheDir.path}/temp.jpg')..writeAsBytesSync([1]);
      final tempUrl = temp.uri.toString();
      cached = tempUrl;
      // 同時發出的更新各自解析，也只能切換一次。
      player.refreshNotification();
      player.refreshNotification();
      await pumpEventQueue();
      expect(artUrls, [remote, remote, tempUrl]);

      artUrls.clear();
      player.refreshNotification();
      player.refreshNotification();
      await pumpEventQueue();
      expect(artUrls, [tempUrl, tempUrl]);

      // 整首快取完成後封面搬到正式目錄，舊路徑不能再下發。
      artUrls.clear();
      final moved = temp.renameSync('${cacheDir.path}/complete.jpg');
      final movedUrl = moved.uri.toString();
      cached = movedUrl;
      player.refreshNotification();
      await pumpEventQueue();
      player.refreshNotification();
      await pumpEventQueue();
      expect(artUrls, [remote, movedUrl, movedUrl]);
    } finally {
      player.dispose();
      await audio.dispose();
    }
  });
}
