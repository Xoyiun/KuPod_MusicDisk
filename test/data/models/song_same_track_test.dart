import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/data/repositories/history_repository.dart';
import 'package:kupod_musicdisk/providers/favorites_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(
  String id, {
  String? audioId,
  bool isOnline = true,
  bool isCloud = false,
}) => Song(
  id: id,
  title: 't',
  artist: 'a',
  album: '',
  duration: Duration.zero,
  isOnline: isOnline,
  isCloud: isCloud,
  albumAudioId: audioId,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('時光機與歌單 hash 不同但 MixSongID 相同時為同一首', () {
    final ranked = KugouListenRanking.fromJson({
      'status': 1,
      'data': {
        'lists': [
          {'hash': 'AAAA', 'name': 'x', 'mixsongid': 42, 'listen_count': 3},
        ],
      },
    }).songs.single.song;
    final inPlaylist = KugouSongDetail.fromJson({
      'hash': 'BBBB',
      'name': 'x',
      'mixsongid': '42',
    }).toSong();

    expect(ranked.isSameTrackAs(inPlaylist), isTrue);
    expect(ranked.indexInTracks([_song('cccc'), inPlaylist]), 1);
  });

  test('缺 MixSongID、雲盤與本地歌曲不會被誤併', () {
    expect(_song('a').isSameTrackAs(_song('b')), isFalse);
    expect(
      _song('a', audioId: '0').isSameTrackAs(_song('b', audioId: '0')),
      isFalse,
    );
    expect(
      _song('a', audioId: '1').isSameTrackAs(_song('b', audioId: '2')),
      isFalse,
    );
    expect(
      _song('a', audioId: '1')
          .isSameTrackAs(_song('b', audioId: '1', isCloud: true)),
      isFalse,
    );
    expect(
      _song('a', audioId: '1')
          .isSameTrackAs(_song('b', audioId: '1', isOnline: false)),
      isFalse,
    );
  });

  test('定位時 hash 完全相同者優先', () {
    final target = _song('b', audioId: '1');
    expect(target.indexInTracks([_song('a', audioId: '1'), target]), 1);
  });

  test('收藏狀態不受 hash 大小寫或音質影響', () {
    final favorites = FavoritesProvider(syncOnStart: false);
    addTearDown(favorites.dispose);
    favorites.addFavoriteSongs([_song('ABCD', audioId: '42')]);

    expect(favorites.isFavorite('abcd'), isTrue);
    expect(favorites.isFavoriteSong(_song('ffff', audioId: '42')), isTrue);
    expect(favorites.isFavoriteSong(_song('ffff', audioId: '43')), isFalse);
  });

  test('移除收藏後，另一音質也不再顯示已收藏', () async {
    final favorites = FavoritesProvider(syncOnStart: false);
    favorites.addFavoriteSongs([_song('abcd', audioId: '42')]);

    await favorites.removeFavorite('ABCD');

    expect(favorites.isFavoriteSong(_song('ffff', audioId: '42')), isFalse);
  });

  test('實測資料：聽歌紀錄與我喜歡的〈娃儿！莫怕〉為同一首', () {
    final history = _song(
      '6f7c5d04f1aea93e57219892a0f986d1',
      audioId: '837249645',
    );
    final liked = _song(
      '9bebef44fe09c86ef703a0ef603882b2',
      audioId: '837249645',
    );
    expect(history.isSameTrackAs(liked), isTrue);
  });

  test('接口歌曲與播放中歌曲比對：不受大小寫影響，未播放時為否', () {
    final detail = KugouSongDetail.fromJson({
      'hash': 'ABCD',
      'songname': 'x',
      'mixsongid': 42,
    });
    expect(detail.isSameTrackAs(null), isFalse);
    expect(detail.isSameTrackAs(_song('abcd')), isTrue);
    expect(detail.isSameTrackAs(_song('ffff', audioId: '42')), isTrue);
    expect(detail.isSameTrackAs(_song('ffff', audioId: '43')), isFalse);
  });

  test('播放紀錄：同一首的不同音質只留最新一筆', () async {
    HistoryRepository.debugResetForTest();
    final repo = HistoryRepository();
    await repo.addHistory(_song('aaaa', audioId: '42'));
    await repo.addHistory(_song('cccc', audioId: '7'));
    await repo.addHistory(_song('bbbb', audioId: '42'));

    final ids = (await repo.getHistory()).map((s) => s.id);
    expect(ids, ['bbbb', 'cccc']);
  });
}
