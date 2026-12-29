/// 收听回顾领域模型。
///
/// 数据全部来自酷狗：年度报告，或听歌时光机的最近七天与永久累计排行。
/// 不依赖 Flutter，便于单元测试。
library;

import '../../../data/models/song.dart';
import '../../../services/kugou_api/kugou_models.dart';

class ListeningTrack {
  const ListeningTrack({
    required this.key,
    required this.title,
    required this.artist,
    required this.album,
    this.artwork,
    this.songId,
    this.mixsongid,
  });

  final String key;
  final String title;
  final String artist;
  final String album;
  final String? artwork;

  /// 原始歌曲/混合歌曲标识，用于封面补全（历史库旧记录可能无封面）。
  final String? songId;
  final String? mixsongid;

  ListeningTrack withArtwork(String? value) => ListeningTrack(
    key: key,
    title: title,
    artist: artist,
    album: album,
    artwork: value,
    songId: songId,
    mixsongid: mixsongid,
  );
}

class ListeningTrackTotal {
  const ListeningTrackTotal({
    required this.track,
    required this.plays,
  });

  final ListeningTrack track;
  final int plays;
}

class ListeningAlbumTotal {
  const ListeningAlbumTotal({
    required this.album,
    required this.artist,
    required this.plays,
    this.artwork,
  });

  final String album;
  final String artist;
  final String? artwork;
  final int plays;
}

/// 单日重复播放次数最多的歌曲。
class ListeningReplay {
  const ListeningReplay(this.track, this.day, this.plays);

  final ListeningTrack track;
  final DateTime day;
  final int plays;
}

/// 年度第一首歌。
class ListeningFirstPlay {
  const ListeningFirstPlay(this.track, this.day);

  final ListeningTrack track;
  final DateTime day;
}

/// 酷狗年度报告独有的内容；报告没有提供的数字为 0。
///
/// 报告的排行只含前几名，所以全年总数不能从排行推算。
class ListeningYearReport {
  const ListeningYearReport({
    required this.year,
    this.minutes = 0,
    this.songs = 0,
    this.artists = 0,
    this.days = 0,
    this.monthlyTopArtists = const {},
    this.firstPlay,
    this.replay,
  });

  /// 单日重复少于该次数不生成「单曲循环」页。
  static const minimumReplays = 3;

  final int year;
  final int minutes;
  final int songs;
  final int artists;
  final int days;

  /// 月份（1–12）→ 当月播放最多的艺人。
  final Map<int, String> monthlyTopArtists;
  final ListeningFirstPlay? firstPlay;
  final ListeningReplay? replay;

  /// 有音乐的天数占全年的百分比。
  int get activeDayShare {
    final total = DateTime.utc(
      year + 1,
    ).difference(DateTime.utc(year)).inDays;
    return (days * 100 / total).round().clamp(0, 100);
  }
}

/// 一份回顾：排行是共有的，[report] 只有年度报告才有。
class ListeningRewind {
  const ListeningRewind({
    required this.label,
    required this.tracks,
    required this.topArtists,
    required this.topAlbums,
    this.artistArtwork = const {},
    this.plays = 0,
    this.updatedOn,
    this.report,
  });

  /// 显示与分享用的名称，如「2026 年」「最近七天」。
  final String label;

  /// 按酷狗给出的名次排列；播放次数为 0 表示未提供。
  final List<ListeningTrackTotal> tracks;

  /// 按播放次数降序排列的艺人；次数为 0 表示未提供。
  final List<MapEntry<String, int>> topArtists;
  final Map<String, String?> artistArtwork;
  final List<ListeningAlbumTotal> topAlbums;

  /// 上榜歌曲的播放次数合计；年度报告为 0。
  final int plays;

  /// 时光机排行的统计日期。
  final String? updatedOn;
  final ListeningYearReport? report;

  bool get isEmpty => report == null && tracks.isEmpty;
}

/// 把听歌时光机的排行整理成回顾。
///
/// 排行最多 120 首，艺人与专辑只由上榜歌曲加总。
ListeningRewind listeningRewindFromRanking(
  List<KugouRankedSong> songs, {
  required String label,
  String? updatedOn,
}) {
  final tracks = <ListeningTrackTotal>[];
  final artists = <String, int>{};
  final artwork = <String, String?>{};
  final albums = <(String, String), ListeningAlbumTotal>{};
  var totalPlays = 0;
  for (final ranked in songs) {
    final song = ranked.song;
    final title = song.title.trim();
    if (title.isEmpty) continue;
    final plays = ranked.playCount ?? 0;
    final artist = song.artist.trim();
    final album = song.album.trim();
    totalPlays += plays;
    tracks.add(
      ListeningTrackTotal(
        track: ListeningTrack(
          key: title,
          title: title,
          artist: artist,
          album: album,
          artwork: song.artworkUri,
          songId: song.id,
          mixsongid: song.albumAudioId,
        ),
        plays: plays,
      ),
    );
    for (final name in splitSongArtistNames(artist)) {
      if (isUnknownArtist(name)) continue;
      artists[name] = (artists[name] ?? 0) + plays;
      artwork[name] ??= song.artworkUri;
    }
    if (album.isEmpty) continue;
    final key = (album.toLowerCase(), artist.toLowerCase());
    final existing = albums[key];
    albums[key] = ListeningAlbumTotal(
      album: existing?.album ?? album,
      artist: existing?.artist ?? artist,
      artwork: existing?.artwork ?? song.artworkUri,
      plays: (existing?.plays ?? 0) + plays,
    );
  }
  return ListeningRewind(
    label: label,
    tracks: tracks,
    topArtists: _byPlays(artists.entries, (entry) => entry.value),
    topAlbums: _byPlays(albums.values, (album) => album.plays),
    artistArtwork: artwork,
    plays: totalPlays,
    updatedOn: updatedOn,
  );
}

/// 按次数降序；次数相同时保持酷狗的名次先后。
List<T> _byPlays<T>(Iterable<T> items, int Function(T item) plays) {
  final indexed = items.indexed.toList()
    ..sort((a, b) {
      final order = plays(b.$2).compareTo(plays(a.$2));
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  return [for (final (_, item) in indexed) item];
}
