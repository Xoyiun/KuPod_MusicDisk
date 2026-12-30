import 'package:flutter_test/flutter_test.dart';

import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_artwork.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';

void main() {
  ListeningRewind buildRewind() {
    final onlineA = ListeningTrack(
      key: '歌A',
      title: '歌A',
      artist: '甲',
      album: '专辑A',
      artwork: null,
      songId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    );
    final onlineB = ListeningTrack(
      key: '歌B',
      title: '歌B',
      artist: '乙',
      album: '专辑B',
      artwork: 'stale-cover',
      songId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    );
    final local = ListeningTrack(
      key: '本地曲',
      title: '本地曲',
      artist: '甲',
      album: '专辑A',
      artwork: null,
      songId: 'local_0001',
    );
    return ListeningRewind(
      label: '2025 年',
      tracks: [
        ListeningTrackTotal(track: onlineA, plays: 5),
        ListeningTrackTotal(track: onlineB, plays: 3),
        ListeningTrackTotal(track: local, plays: 2),
      ],
      topArtists: const [MapEntry('甲', 7), MapEntry('乙', 3)],
      topAlbums: const [
        ListeningAlbumTotal(album: '专辑A', artist: '甲', plays: 7),
        ListeningAlbumTotal(
          album: '专辑B',
          artist: '乙',
          artwork: 'stale-cover',
          plays: 3,
        ),
      ],
      artistArtwork: const {'甲': null, '乙': 'photo-乙'},
      updatedOn: '2025-01-03',
      report: ListeningYearReport(
        year: 2025,
        minutes: 10,
        monthlyTopArtists: const {1: '甲'},
        firstPlay: ListeningFirstPlay(local, DateTime(2025, 1, 2)),
        replay: ListeningReplay(onlineA, DateTime(2025, 1, 2), 5),
      ),
    );
  }

  test('缺失封面由历史与在线详情补全，并回写到歌曲/歌手/专辑/单曲循环/第一首', () async {
    final fetched = <String>[];
    final avatarSearches = <String>[];
    final coverSearches = <String>[];
    final resolver = ListeningRewindArtworkResolver(
      historyLoader: () async => [
        Song(
          id: 'local_0001',
          title: '本地曲',
          artist: '甲',
          album: '专辑A',
          duration: const Duration(minutes: 3),
          artworkUri: 'history-local',
        ),
        Song(
          id: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          title: '歌B',
          artist: '乙',
          album: '专辑B',
          duration: const Duration(minutes: 3),
          artworkUri: 'history-b',
        ),
      ],
      detailsFetcher: (hashes) async {
        fetched.addAll(hashes);
        return const {
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa': 'online-a',
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb': 'online-b',
        };
      },
      songCoverSearcher: (title, artist) async {
        coverSearches.add(title);
        return null;
      },
      artistAvatarFetcher: (name) async {
        avatarSearches.add(name);
        return 'avatar-$name';
      },
      avatarCache: {},
      onlineEnabled: () => true,
    );

    final enriched = await resolver.enrich(buildRewind());
    expect(fetched, [
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    ]);
    final tracks = {
      for (final total in enriched.tracks)
        total.track.title: total.track.artwork,
    };
    expect(tracks['歌A'], 'online-a');
    expect(tracks['歌B'], 'online-b');
    expect(tracks['本地曲'], 'history-local');
    expect(enriched.artistArtwork['甲'], 'avatar-甲');
    // 酷狗已给照片的歌手不搜索，也不会被头像或歌曲封面盖掉。
    expect(enriched.artistArtwork['乙'], 'photo-乙');
    expect(avatarSearches, ['甲']);
    expect(coverSearches, isEmpty);
    final albums = {for (final a in enriched.topAlbums) a.album: a.artwork};
    expect(albums['专辑A'], 'online-a');
    expect(albums['专辑B'], 'online-b');
    expect(enriched.report?.replay?.track.artwork, 'online-a');
    expect(enriched.report?.firstPlay?.track.artwork, 'history-local');
    // 补封面只换图片，其余内容原样保留。
    expect(enriched.label, '2025 年');
    expect(enriched.updatedOn, '2025-01-03');
    expect(enriched.report?.minutes, 10);
    expect(enriched.report?.monthlyTopArtists, {1: '甲'});
  });

  test('离线时仅用历史兜底，在线失败不影响原有封面', () async {
    var detailsCalled = false;
    final coverSearches = <String>[];
    final resolver = ListeningRewindArtworkResolver(
      historyLoader: () async => [
        Song(
          id: 'local_0001',
          title: '本地曲',
          artist: '甲',
          album: '专辑A',
          duration: const Duration(minutes: 3),
          artworkUri: 'history-local',
        ),
      ],
      detailsFetcher: (hashes) async {
        detailsCalled = true;
        throw StateError('network down');
      },
      songCoverSearcher: (title, artist) async {
        coverSearches.add(title);
        return title == '歌A' ? 'search-cover-a' : null;
      },
      artistAvatarFetcher: (name) async => null,
      avatarCache: {},
      onlineEnabled: () => true,
    );
    final enriched = await resolver.enrich(buildRewind());
    expect(detailsCalled, isTrue);
    final tracks = {
      for (final total in enriched.tracks)
        total.track.title: total.track.artwork,
    };
    expect(tracks['歌A'], 'search-cover-a');
    expect(tracks['歌B'], 'stale-cover');
    expect(tracks['本地曲'], 'history-local');
    expect(enriched.artistArtwork['甲'], 'search-cover-a');
    expect(enriched.artistArtwork['乙'], 'photo-乙');
    expect(coverSearches, ['歌A']);

    detailsCalled = false;
    var avatarCalled = false;
    var searchCalled = false;
    final offline = ListeningRewindArtworkResolver(
      historyLoader: () async => throw StateError('prefs failed'),
      detailsFetcher: (hashes) async {
        detailsCalled = true;
        return const {};
      },
      songCoverSearcher: (title, artist) async {
        searchCalled = true;
        return null;
      },
      artistAvatarFetcher: (name) async {
        avatarCalled = true;
        return null;
      },
      onlineEnabled: () => false,
    );
    final unchanged = await offline.enrich(buildRewind());
    expect(detailsCalled, isFalse);
    expect(searchCalled, isFalse);
    expect(avatarCalled, isFalse);
    expect(unchanged.tracks.first.track.artwork, isNull);
  });

  test('时光机歌手先留空，查到头像后各份回顾共用，没查到的会再查', () async {
    ListeningRewind ranking() => listeningRewindFromRanking([
      for (final (index, artist) in ['甲', '乙'].indexed)
        KugouRankedSong(
          song: Song(
            id: 'song-$index',
            title: '歌$index',
            artist: artist,
            album: '',
            duration: const Duration(minutes: 3),
            artworkUri: 'cover-$artist',
          ),
          playCount: 5 - index,
        ),
    ], label: '最近七天');
    expect(ranking().artistArtwork, isEmpty);

    final searches = <String>[];
    final cache = <String, String>{};
    Future<ListeningRewind> enrich() => ListeningRewindArtworkResolver(
      historyLoader: () async => const [],
      detailsFetcher: (_) async => const {},
      songCoverSearcher: (_, _) async => fail('已有封面不该再搜索'),
      artistAvatarFetcher: (name) async {
        searches.add(name);
        return name == '甲' ? 'avatar-甲' : null;
      },
      avatarCache: cache,
      onlineEnabled: () => true,
    ).enrich(ranking());

    for (var i = 0; i < 2; i++) {
      final enriched = await enrich();
      expect(enriched.artistArtwork, {'甲': 'avatar-甲', '乙': 'cover-乙'});
    }
    expect(searches, ['甲', '乙', '乙']);
  });
}
