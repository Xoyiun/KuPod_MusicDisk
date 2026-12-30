import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/media_notification_service.dart';
import 'package:kupod_musicdisk/core/services/vivo_mix_sync.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/favorites_provider.dart';
import 'package:kupod_musicdisk/providers/library_provider.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';

Song _song({String title = 'A', String? artworkUri, int seconds = 200}) => Song(
      id: '1',
      title: title,
      artist: 'artist',
      album: 'album',
      duration: Duration(seconds: seconds),
      artworkUri: artworkUri,
    );

class _Player extends ChangeNotifier implements PlayerProvider {
  @override
  List<Song> get playlist => const [];
  @override
  int get currentIndex => -1;
  @override
  int get roomPlayModeValue => 1;
  @override
  Song? get currentSong => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Favorites extends ChangeNotifier implements FavoritesProvider {
  @override
  List<Song> get favoritesForBridge => const [];
  @override
  Future<List<Song>> loadCloudFavoriteSongs() async => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends LibraryProvider {
  int loads = 0;
  @override
  Future<void> loadSavedSongs() async => loads++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.kupod.musicdisk/floating_lyric');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('同 id 但標題、封面或時長變了也要重推', () {
    final base = VivoMixSync.fingerprint([_song()]);
    expect(VivoMixSync.fingerprint([_song()]), base);
    expect(VivoMixSync.fingerprint([_song(title: 'B')]), isNot(base));
    expect(
      VivoMixSync.fingerprint([_song(artworkUri: 'https://x/y.jpg')]),
      isNot(base),
    );
    expect(VivoMixSync.fingerprint([_song(seconds: 201)]), isNot(base));
  });

  test('啟動時不載入曲庫，有控制端瀏覽本地清單才載入', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    final library = _Library();
    VivoMixSync.instance.attach(
      player: _Player(),
      favorites: _Favorites(),
      library: library,
    );
    addTearDown(VivoMixSync.instance.dispose);
    expect(library.loads, 0);

    MediaNotificationService.onVivoMixLocalRequested!();
    MediaNotificationService.onVivoMixLocalRequested!();
    expect(library.loads, 1);
  });

  test('佇列推送會回報是否送達', () async {
    Future<bool> push() => MediaNotificationService.updateVivoMixLists(
          current: const [],
          favorites: const [],
          local: const [],
        );

    messenger.setMockMethodCallHandler(channel, (_) async => true);
    expect(await push(), isTrue);

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'failed'),
    );
    expect(await push(), isFalse);
  });
}
