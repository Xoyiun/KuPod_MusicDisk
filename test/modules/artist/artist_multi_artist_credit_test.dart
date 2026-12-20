// 歌手页多歌手合唱曲归属（/artist/audios/new 每首带 authors）。
//
// 钉住 buildArtistPageSongs 的归属规则：
// 1. 当前页歌手出现在 authors 里（不管第几位）→ artistId 归给当前页歌手；
// 2. 没有作者列表的旧数据保持原口径：沿用歌曲自带 artistId，缺省才用页面歌手；
// 3. artists 里有别的歌手但不含当前页歌手 → 不抢归属。
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/artist/artist_song_list_builder.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';

Map<String, dynamic> _songJson(
  String hash, {
  String? authorName,
  String? artistId,
  List<Map<String, String>>? authors,
}) =>
    {
      'hash': hash,
      'songname': '歌$hash',
      'author_name': ?authorName,
      'SingerId': ?artistId,
      'authors': ?authors,
    };

void main() {
  test('合唱曲：当前页歌手是第二位作者时，artistId 归给当前页歌手', () {
    final fetched = [
      KugouSongDetail.fromJson(_songJson('H1', authors: [
        {'author_id': '1001', 'author_name': '甲歌手'},
        {'author_id': '2002', 'author_name': '乙歌手'},
      ])),
    ];

    final songs = buildArtistPageSongs(fetched, '2002');

    expect(songs.single.artistId, '2002');
    expect(songs.single.artist, '甲歌手、乙歌手');
    expect(songs.single.artistCredits, hasLength(2));
  });

  test('合唱曲：当前页歌手是首位作者时同样归给它', () {
    final fetched = [
      KugouSongDetail.fromJson(_songJson('H1', authors: [
        {'author_id': '1001', 'author_name': '甲歌手'},
        {'author_id': '2002', 'author_name': '乙歌手'},
      ])),
    ];

    final songs = buildArtistPageSongs(fetched, '1001');
    expect(songs.single.artistId, '1001');
  });

  test('旧数据无 authors：沿用歌曲自带 artistId，缺省才兜底页面歌手', () {
    final fetched = [
      KugouSongDetail.fromJson(_songJson('H1', authorName: '甲', artistId: '77')),
      KugouSongDetail.fromJson(_songJson('H2', authorName: '乙')),
    ];

    final songs = buildArtistPageSongs(fetched, '2002');

    expect(songs[0].artistId, '77');
    expect(songs[1].artistId, '2002');
  });

  test('authors 不含当前页歌手时不抢归属', () {
    final fetched = [
      KugouSongDetail.fromJson(_songJson('H1', authors: [
        {'author_id': '1001', 'author_name': '甲歌手'},
        {'author_id': '3003', 'author_name': '丙歌手'},
      ])),
    ];

    final songs = buildArtistPageSongs(fetched, '2002');

    // 沿用首位作者 id（旧口径）；页面歌手不在署名里，说明这不是本页的歌。
    expect(songs.single.artistId, '1001');
  });
}