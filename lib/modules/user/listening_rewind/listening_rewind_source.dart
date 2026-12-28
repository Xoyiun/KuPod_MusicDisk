/// 收听回顾的数据来源。
///
/// 页面只依赖 [ListeningRewindSource]；要换来源（例如服务端听歌记录）时新增
/// 一个实现，并改 [ListeningRewindSource.new] 的默认实现即可。
///
/// 默认的 [SyncedListeningRewindSource] 年度优先使用酷狗年度报告；没有报告时
/// 使用本机记录，并列出只在云端历史缓存里出现的歌曲。
///
/// [LocalListeningRewindSource] 从 [ListenStatsDb] 的 `play_records` 聚合，
/// 所有查询都通过 [ListenStatsDb.readForCurrentUser] 固定当前账号；
/// 只统计有效播放（`valid = 1`）的次数。
library;

import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../../../data/db/listen_stats_db.dart';
import '../../../data/models/song.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../providers/listen_stats_provider.dart';
import '../../../services/kugou_api/kugou_api_client.dart';
import '../../../services/kugou_api/kugou_models.dart';
import 'kugou_year_report.dart';
import 'listening_rewind.dart';

abstract interface class ListeningRewindSource {
  /// App 使用的默认来源。
  factory ListeningRewindSource() =>
      SyncedListeningRewindSource(ListenStatsDb.instance);

  /// 当前账号有收听数据的年份（降序）；空列表 = 没有任何数据。
  Future<List<int>> availableYears();

  /// 读取一个时间窗的完整回顾。[year] 只在 [period] 为年度时生效。
  Future<ListeningRewind> read({
    required ListeningRewindPeriod period,
    int? year,
    DateTime? now,
  });

  /// [range] 内本机没有记录的云端歌曲；没有云端数据时为空列表。
  Future<List<ListeningCloudTrack>> cloudOnlyTracks(ListeningRewindRange range);
}

/// 读取当前账号的云端历史。
typedef ListeningCloudHistoryLoader = Future<List<KugouHistoryEntry>> Function();

/// 可同步的数据优先：年度用酷狗年度报告，其余用本机记录加云端历史补充。
///
/// 云端历史只读播放历史页已存在本机的缓存；任何情况都不修改本机播放记录。
class SyncedListeningRewindSource extends LocalListeningRewindSource {
  SyncedListeningRewindSource(
    super.db, {
    ListeningCloudHistoryLoader? cloudHistory,
    KugouYearReportStore? reports,
  }) : _cloudHistory = cloudHistory ?? _readCachedHistory,
       _reports = reports ?? KugouYearReportStore();

  final ListeningCloudHistoryLoader _cloudHistory;
  final KugouYearReportStore _reports;

  @override
  Future<List<int>> availableYears() async {
    final years = <int>{
      ...await super.availableYears(),
      ...await _reports.years(),
    };
    return years.toList()..sort((a, b) => b.compareTo(a));
  }

  @override
  Future<ListeningRewind> read({
    required ListeningRewindPeriod period,
    int? year,
    DateTime? now,
  }) async {
    if (period == ListeningRewindPeriod.year) {
      final current = now ?? DateTime.now();
      final report = await _reports.load(year ?? current.year);
      final rewind = report == null
          ? null
          : listeningRewindFromKugouReport(
              report,
              ListeningRewindRange.of(period, current, year: year),
            );
      if (rewind != null) return rewind;
    }
    return super.read(period: period, year: year, now: now);
  }

  static Future<List<KugouHistoryEntry>> _readCachedHistory() async {
    final client = KugouApiClient();
    if (!await client.isLoggedInWhenReady()) return const [];
    final userid = client.userid;
    if (userid == null) return const [];
    return ListenStatsProvider.readCachedHistory(
      userid: userid,
      source: await SettingsRepository().getPlayHistoryReadSource(),
    );
  }

  @override
  Future<List<ListeningCloudTrack>> cloudOnlyTracks(
    ListeningRewindRange range,
  ) async {
    final start = range.start.millisecondsSinceEpoch;
    final end = range.end.millisecondsSinceEpoch;
    final entries = [
      for (final entry in await _cloudHistory())
        if (entry.timestampSec * 1000 >= start &&
            entry.timestampSec * 1000 < end)
          entry,
    ]..sort((a, b) {
        final byPlays = b.playCount.compareTo(a.playCount);
        return byPlays != 0
            ? byPlays
            : b.timestampSec.compareTo(a.timestampSec);
      });
    if (entries.isEmpty) return const [];

    // 含无效播放：本机听过几秒的歌也不算「本机没有」。
    final seen = await db.readForCurrentUser((database, userId) async {
      final rows = await database.rawQuery(
        'SELECT DISTINCT song_id, mixsongid, title, artist FROM play_records '
        'WHERE user_id = ? AND played_at >= ? AND played_at < ?',
        <Object?>[userId, start, end],
      );
      return <String>{
        for (final row in rows)
          ..._identities(
            songId: row['song_id'] as String?,
            mixsongid: row['mixsongid'] as String?,
            title: row['title'] as String?,
            artist: row['artist'] as String?,
          ),
      };
    });

    final result = <ListeningCloudTrack>[];
    for (final entry in entries) {
      final song = entry.song;
      final title = song.title.trim();
      if (title.isEmpty) continue;
      final ids = _identities(
        songId: song.id,
        mixsongid: song.albumAudioId,
        title: title,
        artist: song.artist,
      );
      final known = ids.any(seen.contains);
      seen.addAll(ids);
      if (known) continue;
      result.add(
        ListeningCloudTrack(
          track: ListeningTrack(
            key: title,
            title: title,
            artist: song.artist.trim(),
            album: song.album.trim(),
            artwork: song.artworkUri,
            songId: song.id,
            mixsongid: song.albumAudioId,
          ),
          lastPlayed: DateTime.fromMillisecondsSinceEpoch(
            entry.timestampSec * 1000,
          ),
          totalPlays: entry.playCount,
        ),
      );
    }
    return result;
  }

  /// 同一首歌在两边可能只有部分标识相同，任一相符即视为同一首。
  static Set<String> _identities({
    String? songId,
    String? mixsongid,
    String? title,
    String? artist,
  }) {
    final id = songId?.trim().toLowerCase() ?? '';
    final mix = mixsongid?.trim() ?? '';
    final name = title?.trim().toLowerCase() ?? '';
    final by = artist?.trim().toLowerCase() ?? '';
    return {
      if (id.isNotEmpty) 'sid:$id',
      if (mix.isNotEmpty && mix != '0') 'mix:$mix',
      if (name.isNotEmpty) 'ta:$name\u001f$by',
    };
  }
}

/// 本机播放记录。
class LocalListeningRewindSource implements ListeningRewindSource {
  LocalListeningRewindSource(this.db);

  final ListenStatsDb db;

  @override
  Future<List<ListeningCloudTrack>> cloudOnlyTracks(
    ListeningRewindRange range,
  ) async => const [];

  @override
  Future<List<int>> availableYears() {
    return db.readForCurrentUser((database, userId) async {
      final rows = await database.rawQuery(
        'SELECT DISTINCT CAST(strftime(\'%Y\', played_at / 1000, '
        "'unixepoch', 'localtime') AS INTEGER) AS y "
        'FROM play_records WHERE user_id = ? AND valid = 1 '
        'AND strftime(\'%Y\', played_at / 1000, '
        "'unixepoch', 'localtime') IS NOT NULL "
        'ORDER BY y DESC',
        <Object?>[userId],
      );
      return <int>[
        for (final row in rows)
          if (row['y'] is int) row['y']! as int,
      ];
    });
  }

  @override
  Future<ListeningRewind> read({
    required ListeningRewindPeriod period,
    int? year,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final selectedYear = period == ListeningRewindPeriod.year ? year : null;
    final range = ListeningRewindRange.of(
      period,
      current,
      year: selectedYear,
    );
    final yearly = period == ListeningRewindPeriod.year;
    return db.readForCurrentUser((database, userId) async {
      final rows = await _queryDailyRows(
        database,
        userId,
        from: range.previousStart,
        to: range.end,
      );
      final startKey = listeningRewindDayKey(range.start);
      final endKey = listeningRewindDayKey(range.end);
      final previousStartKey = listeningRewindDayKey(range.previousStart);
      final previousEndKey = listeningRewindDayKey(range.previousEnd);

      var previousPlays = 0;
      final currentRows = <_DailyRow>[];
      for (final row in rows) {
        if (_inDayRange(row.day, startKey, endKey)) {
          currentRows.add(row);
        } else if (_inDayRange(
          row.day,
          previousStartKey,
          previousEndKey,
        )) {
          previousPlays += row.plays;
        }
      }

      final tracks = <String, _TrackAggregate>{};
      final days = <String, int>{};
      final dailyTrack = <(String, String), _DailyTrackAggregate>{};
      for (final row in currentRows) {
        days[row.day] = (days[row.day] ?? 0) + row.plays;
        final track = tracks.putIfAbsent(
          row.trackKey,
          () => _TrackAggregate(row),
        );
        track.merge(row);
        final key = (row.day, row.trackKey);
        final dayAgg = dailyTrack.putIfAbsent(
          key,
          () => _DailyTrackAggregate(row.day, row.trackKey),
        );
        dayAgg.plays += row.plays;
      }

      final trackTotals = tracks.values
          .map(
            (track) => ListeningTrackTotal(
              track: track.toTrack(),
              plays: track.plays,
            ),
          )
          .toList()
        ..sort(_compareTrackTotals);

      var totalPlays = 0;
      final artistTotals = <String, int>{};
      final artistArtwork = <String, String?>{};
      for (final total in trackTotals) {
        totalPlays += total.plays;
        for (final artist in splitSongArtistNames(total.track.artist)) {
          artistTotals[artist] = (artistTotals[artist] ?? 0) + total.plays;
          final existing = artistArtwork[artist];
          if (existing == null || existing.isEmpty) {
            artistArtwork[artist] = total.track.artwork;
          }
        }
      }

      final summary = ListeningSummary(
        plays: totalPlays,
        tracks: trackTotals,
        artists: artistTotals,
        artistArtwork: artistArtwork,
        days: days,
      );

      Set<String>? newArtistNames;
      final historyRows = await database.rawQuery(
        'SELECT COUNT(*) AS count FROM play_records '
        'WHERE user_id = ? AND valid = 1 AND played_at < ?',
        <Object?>[userId, range.start.millisecondsSinceEpoch],
      );
      final hasHistory = ((historyRows.first['count'] as int?) ?? 0) > 0;
      if (hasHistory) {
        final firstHeard = await database.rawQuery(
          "SELECT COALESCE(artist, '') AS artist, "
          "MIN(date(played_at / 1000, 'unixepoch', 'localtime')) AS first_day "
          'FROM play_records WHERE user_id = ? AND valid = 1 '
          'AND played_at < ? GROUP BY artist',
          <Object?>[userId, range.end.millisecondsSinceEpoch],
        );
        final firstDays = <String, String>{};
        for (final row in firstHeard) {
          final day = row['first_day'] as String?;
          if (day == null) continue;
          for (final artist in splitSongArtistNames(row['artist'] as String?)) {
            if (isUnknownArtist(artist)) continue;
            final previous = firstDays[artist];
            if (previous == null || day.compareTo(previous) < 0) {
              firstDays[artist] = day;
            }
          }
        }
        newArtistNames = <String>{
          for (final entry in firstDays.entries)
            if (entry.value.compareTo(startKey) >= 0) entry.key,
        };
      }

      ListeningReplay? replay;
      _DailyTrackAggregate? bestReplay;
      for (final agg in dailyTrack.values) {
        if (bestReplay == null ||
            agg.plays > bestReplay.plays ||
            (agg.plays == bestReplay.plays &&
                agg.day.compareTo(bestReplay.day) < 0)) {
          bestReplay = agg;
        }
      }
      if (bestReplay != null) {
        final aggregate = tracks[bestReplay.trackKey];
        if (aggregate != null) {
          replay = ListeningReplay(
            aggregate.toTrack(),
            _parseDayKey(bestReplay.day),
            bestReplay.plays,
          );
        }
      }

      final yearDetails = yearly
          ? _buildYearDetails(currentRows, tracks)
          : null;

      return ListeningRewind.compute(
        range: range,
        summary: summary,
        previousPlays: previousPlays,
        newArtistNames: newArtistNames,
        replay: replay,
        year: yearDetails,
      );
    });
  }

  Future<List<_DailyRow>> _queryDailyRows(
    DatabaseExecutor database,
    String userId, {
    required DateTime from,
    required DateTime to,
  }) async {
    final raw = await database.rawQuery(
      "SELECT date(played_at / 1000, 'unixepoch', 'localtime') AS day, "
      'COALESCE(song_id, \'\') AS song_id, '
      'COALESCE(mixsongid, \'\') AS mixsongid, '
      'title, COALESCE(artist, \'\') AS artist, '
      'COALESCE(album, \'\') AS album, '
      "COALESCE(MAX(artwork_uri), '') AS artwork_uri, "
      'COUNT(*) AS plays '
      'FROM play_records '
      'WHERE user_id = ? AND valid = 1 '
      'AND played_at >= ? AND played_at < ? '
      'GROUP BY day, COALESCE(song_id, \'\'), '
      'COALESCE(mixsongid, \'\'), title, COALESCE(artist, \'\'), '
      "COALESCE(album, '')",
      <Object?>[
        userId,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
      ],
    );
    final result = <_DailyRow>[];
    for (final row in raw) {
      final day = row['day'] as String?;
      if (day == null) continue;
      final title = ((row['title'] as String?) ?? '').trim();
      if (title.isEmpty) continue;
      final artist = ((row['artist'] as String?) ?? '').trim();
      final album = ((row['album'] as String?) ?? '').trim();
      final songId = ((row['song_id'] as String?) ?? '').trim();
      final mixsongid = ((row['mixsongid'] as String?) ?? '').trim();
      final artwork = ((row['artwork_uri'] as String?) ?? '').trim();
      final trackKey = songId.isNotEmpty
          ? 'sid:$songId'
          : mixsongid.isNotEmpty
          ? 'mix:$mixsongid'
          : 'ta:${title.toLowerCase()}\u001f${artist.toLowerCase()}';
      result.add(
        _DailyRow(
          day: day,
          trackKey: trackKey,
          songId: songId.isEmpty ? null : songId,
          mixsongid: mixsongid.isEmpty ? null : mixsongid,
          title: title,
          artist: artist,
          album: album,
          artwork: artwork.isEmpty ? null : artwork,
          plays: (row['plays'] as int?) ?? 0,
        ),
      );
    }
    return result;
  }

  ListeningYearDetails _buildYearDetails(
    List<_DailyRow> rows,
    Map<String, _TrackAggregate> tracks,
  ) {
    final monthly = <int, Map<String, int>>{};
    final daysByArtist = <String, Set<String>>{};
    final playsByArtist = <String, int>{};
    for (final row in rows) {
      final month = int.parse(row.day.substring(5, 7));
      final totals = monthly.putIfAbsent(month, () => <String, int>{});
      for (final artist in splitSongArtistNames(row.artist)) {
        if (isUnknownArtist(artist)) continue;
        totals[artist] = (totals[artist] ?? 0) + row.plays;
        daysByArtist.putIfAbsent(artist, () => <String>{}).add(row.day);
        playsByArtist[artist] = (playsByArtist[artist] ?? 0) + row.plays;
      }
    }

    final monthlyTopArtists = <int, String>{};
    for (final entry in monthly.entries) {
      final names = entry.value.keys.toList()
        ..sort((a, b) {
          final byPlays = entry.value[b]!.compareTo(entry.value[a]!);
          return byPlays != 0 ? byPlays : a.compareTo(b);
        });
      if (names.isNotEmpty) {
        monthlyTopArtists[entry.key] = names.first;
      }
    }

    String? loyalArtist;
    var loyalDays = 0;
    var loyalPlays = 0;
    for (final entry in daysByArtist.entries) {
      final days = entry.value.length;
      final plays = playsByArtist[entry.key] ?? 0;
      if (days > loyalDays ||
          (days == loyalDays && plays > loyalPlays) ||
          (days == loyalDays &&
              plays == loyalPlays &&
              (loyalArtist == null || entry.key.compareTo(loyalArtist) < 0))) {
        loyalArtist = entry.key;
        loyalDays = days;
        loyalPlays = plays;
      }
    }

    ListeningFirstPlay? firstPlay;
    String? firstDay;
    for (final row in rows) {
      if (firstDay == null || row.day.compareTo(firstDay) < 0) {
        firstDay = row.day;
      }
    }
    if (firstDay != null) {
      _DailyRow? best;
      for (final row in rows) {
        if (row.day != firstDay) continue;
        if (best == null ||
            row.plays > best.plays ||
            (row.plays == best.plays &&
                row.title.compareTo(best.title) < 0)) {
          best = row;
        }
      }
      if (best != null) {
        final track = tracks[best.trackKey]?.toTrack();
        if (track != null) {
          firstPlay = ListeningFirstPlay(track, _parseDayKey(firstDay));
        }
      }
    }

    return ListeningYearDetails(
      monthlyTopArtists: monthlyTopArtists,
      loyalArtist: loyalArtist,
      loyalArtistDays: loyalDays,
      firstPlay: firstPlay,
    );
  }
}

class _DailyRow {
  const _DailyRow({
    required this.day,
    required this.trackKey,
    required this.songId,
    required this.mixsongid,
    required this.title,
    required this.artist,
    required this.album,
    required this.artwork,
    required this.plays,
  });

  final String day;
  final String trackKey;
  final String? songId;
  final String? mixsongid;
  final String title;
  final String artist;
  final String album;
  final String? artwork;
  final int plays;
}

class _TrackAggregate {
  _TrackAggregate(_DailyRow row)
      : title = row.title,
        artist = row.artist,
        album = row.album,
        artwork = row.artwork,
        songId = row.songId,
        mixsongid = row.mixsongid;

  String title;
  String artist;
  String album;
  String? artwork;
  String? songId;
  String? mixsongid;
  int plays = 0;

  void merge(_DailyRow row) {
    plays += row.plays;
    if (artist.isEmpty && row.artist.isNotEmpty) artist = row.artist;
    if (album.isEmpty && row.album.isNotEmpty) album = row.album;
    if (songId == null && row.songId != null) songId = row.songId;
    if (mixsongid == null && row.mixsongid != null) mixsongid = row.mixsongid;
    if ((artwork == null || artwork!.isEmpty) &&
        row.artwork != null &&
        row.artwork!.isNotEmpty) {
      artwork = row.artwork;
    }
  }

  ListeningTrack toTrack() => ListeningTrack(
        key: title.isEmpty ? artist : title,
        title: title,
        artist: artist,
        album: album,
        artwork: artwork,
        songId: songId,
        mixsongid: mixsongid,
      );
}

class _DailyTrackAggregate {
  _DailyTrackAggregate(this.day, this.trackKey);

  final String day;
  final String trackKey;
  int plays = 0;
}

bool _inDayRange(String day, String start, String end) =>
    day.compareTo(start) >= 0 && day.compareTo(end) < 0;

DateTime _parseDayKey(String value) => DateTime(
      int.parse(value.substring(0, 4)),
      int.parse(value.substring(5, 7)),
      int.parse(value.substring(8, 10)),
    );

int _compareTrackTotals(ListeningTrackTotal a, ListeningTrackTotal b) {
  final byPlays = b.plays.compareTo(a.plays);
  if (byPlays != 0) return byPlays;
  final byTitle = a.track.title.compareTo(b.track.title);
  return byTitle != 0 ? byTitle : a.track.artist.compareTo(b.track.artist);
}
