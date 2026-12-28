/// 收听回顾领域模型与纯计算逻辑。
///
/// 只负责把数据源聚合出的摘要整理成回顾所需的结构；不读写数据库、不依赖
/// Flutter，便于单元测试覆盖时间窗、排行与年度洞察。
library;

/// 回顾时间窗：滚动窗口截至今天；[year] 表示自然年（可指定历史年份）。
enum ListeningRewindPeriod {
  weeks(28),
  quarter(91),
  halfYear(182),
  year(0);

  const ListeningRewindPeriod(this.days);

  final int days;
}

/// 一次回顾覆盖的本地日历区间（左闭右开），以及上一对比窗口。
class ListeningRewindRange {
  const ListeningRewindRange({
    required this.start,
    required this.end,
    required this.previousStart,
    required this.previousEnd,
  });

  factory ListeningRewindRange.of(
    ListeningRewindPeriod period,
    DateTime now, {
    int? year,
  }) {
    if (period == ListeningRewindPeriod.year) {
      final selectedYear = year ?? now.year;
      if (selectedYear < now.year) {
        return ListeningRewindRange(
          start: DateTime(selectedYear),
          end: DateTime(selectedYear + 1),
          previousStart: DateTime(selectedYear - 1),
          previousEnd: DateTime(selectedYear),
        );
      }
      final end = DateTime(now.year, now.month, now.day + 1);
      return ListeningRewindRange(
        start: DateTime(now.year),
        end: end,
        previousStart: DateTime(now.year - 1),
        previousEnd: DateTime(now.year - 1, now.month, now.day + 1),
      );
    }
    final end = DateTime(now.year, now.month, now.day + 1);
    final start = DateTime(end.year, end.month, end.day - period.days);
    return ListeningRewindRange(
      start: start,
      end: end,
      previousStart: DateTime(start.year, start.month, start.day - period.days),
      previousEnd: start,
    );
  }

  final DateTime start;
  final DateTime end;
  final DateTime previousStart;
  final DateTime previousEnd;

  DateTime get lastDay => DateTime(end.year, end.month, end.day - 1);
}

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

/// 本机没有、只在云端历史里出现的歌曲。
///
/// 云端每首歌只有最后播放时间与历年累计次数，分不出当年播放了几次，
/// 所以单独展示，不并入 [ListeningSummary]。
class ListeningCloudTrack {
  const ListeningCloudTrack({
    required this.track,
    required this.lastPlayed,
    required this.totalPlays,
  });

  final ListeningTrack track;
  final DateTime lastPlayed;

  /// 云端累计播放次数（不限于回顾时间窗）；0 = 云端未提供。
  final int totalPlays;
}

class ListeningSummary {
  const ListeningSummary({
    required this.plays,
    required this.tracks,
    required this.artists,
    required this.artistArtwork,
    required this.days,
  });

  final int plays;
  final List<ListeningTrackTotal> tracks;

  /// 拆分多歌手署名后的艺人播放次数。
  final Map<String, int> artists;
  final Map<String, String?> artistArtwork;

  /// 本地日期 `yyyy-MM-dd` → 当日播放次数。
  final Map<String, int> days;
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

/// 时间窗内最早收听日播放最多的一首歌。
class ListeningFirstPlay {
  const ListeningFirstPlay(this.track, this.day);

  final ListeningTrack track;
  final DateTime day;
}

/// 自然年回顾专属洞察。
class ListeningYearDetails {
  const ListeningYearDetails({
    this.monthlyTopArtists = const {},
    this.loyalArtist,
    this.loyalArtistDays = 0,
    this.firstPlay,
  });

  /// 月份（1–12）→ 当月播放最多的艺人。
  final Map<int, String> monthlyTopArtists;

  /// 年内收听天数最多的艺人。
  final String? loyalArtist;
  final int loyalArtistDays;
  final ListeningFirstPlay? firstPlay;
}

/// 酷狗年度报告给出的全年总数。
///
/// 报告的排行只含前几名，所以总数不能从排行推算，必须单独保存；缺失为 0。
class ListeningReportTotals {
  const ListeningReportTotals({
    this.minutes = 0,
    this.songs = 0,
    this.artists = 0,
    this.days = 0,
  });

  final int minutes;
  final int songs;
  final int artists;
  final int days;
}

/// 一个回顾窗口的完整洞察。
///
/// 全部以播放次数和天数计量：这些数据才能与酷狗云端对得上。
class ListeningRewind {
  const ListeningRewind({
    required this.range,
    required this.summary,
    this.previousPlays = 0,
    required this.topArtists,
    required this.topAlbums,
    this.newArtists = const [],
    this.longestStreak = 0,
    this.peakDay,
    this.peakDayPlays = 0,
    this.favoriteWeekday,
    this.replay,
    this.monthlyPlays = const {},
    this.year,
    this.report,
  });

  /// 单日重复少于该次数不生成「单曲循环」页。
  static const minimumReplays = 3;

  /// [newArtistNames] 为 null 表示窗口前没有历史记录，不能把所有艺人都算作新发现。
  factory ListeningRewind.compute({
    required ListeningRewindRange range,
    required ListeningSummary summary,
    required int previousPlays,
    Set<String>? newArtistNames,
    ListeningReplay? replay,
    ListeningYearDetails? year,
  }) {
    final artists = summary.artists.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) {
        final byPlays = b.value.compareTo(a.value);
        return byPlays != 0 ? byPlays : a.key.compareTo(b.key);
      });

    final albums = <(String, String), ListeningAlbumTotal>{};
    for (final total in summary.tracks) {
      final album = total.track.album.trim();
      if (album.isEmpty) continue;
      final key = (album.toLowerCase(), total.track.artist.toLowerCase());
      final existing = albums[key];
      albums[key] = ListeningAlbumTotal(
        album: existing?.album ?? album,
        artist: existing?.artist ?? total.track.artist,
        artwork: existing?.artwork ?? total.track.artwork,
        plays: (existing?.plays ?? 0) + total.plays,
      );
    }
    final topAlbums = albums.values.toList()
      ..sort((a, b) {
        final byPlays = b.plays.compareTo(a.plays);
        if (byPlays != 0) return byPlays;
        final byAlbum = a.album.compareTo(b.album);
        return byAlbum != 0 ? byAlbum : a.artist.compareTo(b.artist);
      });

    final days = <DateTime, int>{
      for (final entry in summary.days.entries)
        if (entry.value > 0) _parseDay(entry.key): entry.value,
    };
    final ordered = days.keys.toList()..sort();
    DateTime? peakDay;
    var peakPlays = 0;
    final weekdays = <int, int>{};
    final months = <int, int>{};
    var longestStreak = 0;
    var streak = 0;
    DateTime? previous;
    for (final day in ordered) {
      final plays = days[day]!;
      if (plays > peakPlays) {
        peakDay = day;
        peakPlays = plays;
      }
      weekdays[day.weekday] = (weekdays[day.weekday] ?? 0) + plays;
      months[day.month] = (months[day.month] ?? 0) + plays;
      final expected = previous == null
          ? null
          : DateTime(previous.year, previous.month, previous.day + 1);
      streak = expected == day ? streak + 1 : 1;
      if (streak > longestStreak) longestStreak = streak;
      previous = day;
    }
    int? favoriteWeekday;
    for (final entry in weekdays.entries) {
      if (favoriteWeekday == null ||
          entry.value > weekdays[favoriteWeekday]! ||
          (entry.value == weekdays[favoriteWeekday]! &&
              entry.key < favoriteWeekday)) {
        favoriteWeekday = entry.key;
      }
    }

    return ListeningRewind(
      range: range,
      summary: summary,
      previousPlays: previousPlays,
      topArtists: artists,
      topAlbums: topAlbums,
      newArtists: newArtistNames == null
          ? const []
          : [
              for (final artist in artists)
                if (newArtistNames.contains(artist.key)) artist.key,
            ],
      longestStreak: longestStreak,
      peakDay: peakDay,
      peakDayPlays: peakPlays,
      favoriteWeekday: favoriteWeekday,
      replay: replay != null && replay.plays >= minimumReplays ? replay : null,
      monthlyPlays: months,
      year: year,
    );
  }

  final ListeningRewindRange range;
  final ListeningSummary summary;
  final int previousPlays;

  /// 按播放次数降序排列的艺人；次数为 0 表示来源未提供。
  final List<MapEntry<String, int>> topArtists;
  final List<ListeningAlbumTotal> topAlbums;

  /// 窗口内首次听到的艺人，按播放次数降序。
  final List<String> newArtists;
  final DateTime? peakDay;
  final int peakDayPlays;

  /// [DateTime.monday] 到 [DateTime.sunday]。
  final int? favoriteWeekday;
  final int longestStreak;
  final ListeningReplay? replay;

  /// 月份（1–12）→ 播放次数；仅在一年内的自然年回顾中使用。
  final Map<int, int> monthlyPlays;

  /// 自然年回顾专属数据；滚动窗口为 null。
  final ListeningYearDetails? year;

  /// 非空 = 这份回顾来自酷狗年度报告，而不是本机记录。
  final ListeningReportTotals? report;

  bool get isEmpty => report == null && summary.plays <= 0;

  int? get biggestMonth {
    int? best;
    for (final entry in monthlyPlays.entries) {
      if (best == null || entry.value > monthlyPlays[best]!) {
        best = entry.key;
      }
    }
    return best;
  }

  /// 窗口覆盖的自然日数（含今天，历史年按整年）。
  int get dayCount => (range.end.difference(range.start).inHours / 24).round();

  int get activeDays =>
      report?.days ?? summary.days.values.where((plays) => plays > 0).length;

  int get songCount => report?.songs ?? summary.tracks.length;

  int get artistCount => report?.artists ?? topArtists.length;

  int get activeDayShare =>
      dayCount <= 0 ? 0 : (activeDays * 100 / dayCount).round().clamp(0, 100);

  /// 相比上一窗口的百分比变化；上一窗口无收听时为 null。
  int? get changePercent => previousPlays <= 0
      ? null
      : ((summary.plays - previousPlays) * 100 / previousPlays).round();

  /// 第一艺人占全部播放次数的百分比。
  int get topArtistShare => topArtists.isEmpty || summary.plays <= 0
      ? 0
      : (topArtists.first.value * 100 / summary.plays).round();
}

String listeningRewindDayKey(DateTime day) {
  final y = day.year.toString().padLeft(4, '0');
  final m = day.month.toString().padLeft(2, '0');
  final d = day.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime _parseDay(String value) => DateTime(
      int.parse(value.substring(0, 4)),
      int.parse(value.substring(5, 7)),
      int.parse(value.substring(8, 10)),
    );
