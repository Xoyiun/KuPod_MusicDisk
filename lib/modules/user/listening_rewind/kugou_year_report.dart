/// 酷狗概念版年度听歌报告：读取、存档与转换。
///
/// 报告接口随每年的活动页变化，活动结束后可能关闭，所以第一次读到就按账号与
/// 年份存成本机文件，之后只读存档。字段含义取自各年报告页的脚本；缺少的
/// 分项直接省略，不影响其余内容。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../../services/kugou_api/kugou_api_client.dart';
import 'listening_rewind.dart';

/// 某一年的官方报告：活动代号 [code] 与原版网页地址 [page]。
typedef KugouYearReportEdition = ({String code, String page});

/// 有报告的年份，每一项都会出现在回顾选单里。
///
/// 新一年的报告上线后在这里追加一行；代号与地址取自当年的活动页，不要推测。
/// 往年的项目要保留，已存档的报告靠它继续打开。
const Map<int, KugouYearReportEdition> kugouYearReportEditions = {
  2026: (
    code: 'v2026_young',
    page: 'https://activity.kugou.com/2026/v-849a26a6/index.html',
  ),
  2025: (
    code: 'v2025_young',
    page: 'https://activity.kugou.com/report2026/v-4b1c22c0/index.html',
  ),
};

/// 请求一份报告；返回接口的原始响应。
typedef KugouYearReportFetcher =
    Future<Map<String, dynamic>?> Function(String code);

/// 当前登录账号；未登录为 null。
typedef KugouYearReportAccount = Future<String?> Function();

/// 一份已存档、可以打开原版网页的报告。
class KugouYearReportDocument {
  const KugouYearReportDocument({
    required this.year,
    required this.url,
    required this.account,
    required this.dataPath,
  });

  final int year;
  final String url;
  final String account;

  /// 报告内容文件；原版网页从这里取数据。
  final String dataPath;

  /// 网页、素材与每页图片的存放目录，在报告文件旁边。
  String get archivePath =>
      dataPath.substring(0, dataPath.length - '.json'.length);

  /// 整份素材是否下载过一轮；内容由原生下载器写入，是没下载成功的数量。
  bool get isDownloaded => File('$archivePath/downloaded').existsSync();

  /// 已存下的素材百分比；全部存齐才是 100。
  int get savedPercent {
    int? read(String name) {
      final file = File('$archivePath/$name');
      return file.existsSync() ? int.tryParse(file.readAsStringSync()) : null;
    }

    return read('downloaded') == 0 ? 100 : (read('percent') ?? 0).clamp(0, 99);
  }

  /// 看过的页面图片，按页序排列。
  Future<List<File>> pageImages() async {
    final dir = Directory('$archivePath/pages');
    if (!await dir.exists()) return const [];
    return [
      await for (final entry in dir.list())
        if (entry is File &&
            (entry.path.endsWith('.jpg') || entry.path.endsWith('.png')))
          entry,
    ]..sort((a, b) => a.path.compareTo(b.path));
  }
}

/// 每个账号、每年一份的本机报告存档。
class KugouYearReportStore {
  KugouYearReportStore({
    Future<Directory> Function()? directory,
    KugouYearReportFetcher? fetcher,
    KugouYearReportAccount? account,
  }) : _directory = directory ?? _defaultDirectory,
       _fetcher = fetcher ?? KugouApiClient().getYouthYearReport,
       _account = account ?? _currentAccount;

  final Future<Directory> Function() _directory;
  final KugouYearReportFetcher _fetcher;
  final KugouYearReportAccount _account;

  /// 与播放记录库同在应用数据目录，不放缓存：清理缓存时不会被删掉。
  /// 原版网页、素材与每页图片也存在这里。
  static Future<Directory> _defaultDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/year_reports');
  }

  static Future<String?> _currentAccount() async {
    final client = KugouApiClient();
    return await client.isLoggedInWhenReady() ? client.userid : null;
  }

  Future<File> _file(String account, int year) async => File(
    '${(await _directory()).path}/'
    '${Uri.encodeComponent(account)}_$year.json',
  );

  /// 酷狗的回顾数据都需要登录。
  Future<bool> isLoggedIn() async => await _account() != null;

  /// [year] 的 `year_data`；未登录、当年没有报告或读取失败时返回 null。
  Future<Map<String, dynamic>?> load(int year) async =>
      _map((await _loadReport(year))?['year_data']);

  /// 准备 [year] 的原版网页；没有报告时返回 null。
  Future<KugouYearReportDocument?> document(int year) async {
    final account = await _account();
    final url = kugouYearReportEditions[year]?.page;
    if (account == null || url == null) return null;
    if (await _loadReport(year) == null) return null;
    final data = await _file(account, year);
    // 报告没能存下来时，网页没有内容可读。
    if (!await data.exists()) return null;
    return KugouYearReportDocument(
      year: year,
      url: url,
      account: account,
      dataPath: data.path,
    );
  }

  /// 目前账号各年份的原版页面；只列位置，不联网。
  Future<Map<int, KugouYearReportDocument>> documents() async {
    final account = await _account();
    if (account == null) return const {};
    return {
      for (final MapEntry(key: year, value: edition)
          in kugouYearReportEditions.entries)
        year: KugouYearReportDocument(
          year: year,
          url: edition.page,
          account: account,
          dataPath: (await _file(account, year)).path,
        ),
    };
  }

  /// 先读存档，没有才联网并存档。
  Future<Map<String, dynamic>?> _loadReport(int year) async {
    final account = await _account();
    if (account == null) return null;
    final saved = await _readSaved(account, year);
    if (saved != null) return saved;

    final code = kugouYearReportEditions[year]?.code;
    if (code == null) return null;
    try {
      final response = await _fetcher(code);
      // 请求期间切换了账号：这份响应属于哪个账号已无法确定，直接放弃。
      if (await _account() != account) return null;
      final data = _reportOf(response);
      if (data == null) return null;
      await _save(account, year, data);
      return data;
    } catch (e) {
      debugPrint('[YearReport] 读取 $year 年报告失败 err=$e');
      return null;
    }
  }

  /// 保留整份内容（昵称、头像与注册时间原版网页也要用），只去掉可让他人
  /// 查看报告的读取码。
  static Map<String, dynamic>? _reportOf(Map<String, dynamic>? response) {
    if (response == null || !KugouApiClient.isBizOk(response)) return null;
    final code = response['errcode'];
    if (code != null && code != 0 && code != '0') return null;
    final data = _map(response['data'])?..remove('key');
    final yearData = _map(data?['year_data']);
    return yearData == null || yearData.isEmpty ? null : data;
  }

  Future<Map<String, dynamic>?> _readSaved(String account, int year) async {
    try {
      final file = await _file(account, year);
      if (!await file.exists()) return null;
      return _map(jsonDecode(await file.readAsString()));
    } catch (e) {
      debugPrint('[YearReport] 读取 $year 年存档失败 err=$e');
      return null;
    }
  }

  Future<void> _save(
    String account,
    int year,
    Map<String, dynamic> data,
  ) async {
    try {
      final file = await _file(account, year);
      await file.parent.create(recursive: true);
      // 先写临时文件再改名，避免中途被杀留下半份存档。
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      // 存档失败不影响本次查看，下次打开会再读取一次。
      debugPrint('[YearReport] 保存 $year 年报告失败 err=$e');
    }
  }
}

/// 把 [year] 的报告内容转换成回顾；没有全年总数时返回 null。
ListeningRewind? listeningRewindFromKugouReport(
  Map<String, dynamic> data,
  int year,
) {
  // 只有 2026 年起的报告分 A/B 面，用它区分两种格式。
  if (_map(data['play_all'])?.containsKey('a_info') != true) {
    return _rewindFrom2025(data, year);
  }
  final all = _section(data, 'play_all');
  final minutes = _int(all?['play_duration_m']);
  final songs = _int(all?['play_song_cnt']);
  if (minutes <= 0 && songs <= 0) return null;

  final artwork = <String, String?>{};
  final artists = <String, int>{};
  void addArtist(Object? info, int plays) {
    final singer = _map(info);
    final name = _text(singer?['name']);
    if (name.isEmpty) return;
    artwork[name] ??= _picture(singer?['pic']);
    if (plays > (artists[name] ?? -1)) artists[name] = plays;
  }

  // 年度第一歌手没有次数字段；排在最前，次数由排行里的同名歌手补上。
  final singer = _section(data, 'year_singer');
  addArtist(singer?['singer_info'], 0);
  for (final item in _list(singer?['top_singers'])) {
    addArtist(item['singer_info'], _int(item['play_cnt']));
  }
  final topArtists = artists.entries.toList();

  final monthlyTopArtists = <int, String>{};
  final months = _section(data, 'month_top1_singer');
  for (final item in _list(months?['month_top1_singers'])) {
    final month = _month(item['month']);
    final info = _map(item['singer_info']);
    final name = _text(info?['name']);
    if (month == null || name.isEmpty) continue;
    monthlyTopArtists[month] = name;
    artwork[name] ??= _picture(info?['pic']);
  }

  final tracks = <ListeningTrackTotal>[];
  final seen = <String>{};
  void addTrack(Object? info, int plays) {
    final track = _track(info);
    if (track == null || !seen.add('${track.title}\u001f${track.artist}')) {
      return;
    }
    tracks.add(ListeningTrackTotal(track: track, plays: plays));
  }

  final song = _section(data, 'year_song');
  addTrack(song?['song_info'], _int(song?['play_cnt']));
  for (final item in _list(_map(data['year_playlist'])?['a_playlist'])) {
    addTrack(item['song_info'], _int(item['play_cnt']));
  }

  final album = _map(data['year_album']);
  final albumInfo = _map(album?['album_info']);
  final albumName = _text(albumInfo?['name']);

  final first = _section(data, 'first_song');
  final firstTrack = _track(first?['song_info']);
  final firstDay = _date(first?['time']);

  final special = _section(data, 'special_day');
  final loopTrack = _int(special?['type']) == 1
      ? _track(special?['song_info'])
      : null;
  final loopDay = _date(special?['dt']);
  final loopPlays = _int(special?['loop_cnt']);

  return ListeningRewind(
    label: '$year 年',
    tracks: tracks,
    topArtists: topArtists,
    artistArtwork: artwork,
    topAlbums: [
      if (albumName.isNotEmpty)
        ListeningAlbumTotal(
          album: albumName,
          artist: _text(albumInfo?['singer_name']),
          artwork: _picture(albumInfo?['pic']),
          plays: _int(album?['play_cnt']),
        ),
    ],
    report: ListeningYearReport(
      year: year,
      minutes: minutes,
      songs: songs,
      artists: _int(all?['play_singer_cnt']),
      days: _int(all?['play_days']),
      monthlyTopArtists: monthlyTopArtists,
      firstPlay: firstTrack == null || firstDay == null
          ? null
          : ListeningFirstPlay(firstTrack, firstDay),
      replay:
          loopTrack != null &&
              loopDay != null &&
              loopPlays >= ListeningYearReport.minimumReplays
          ? ListeningReplay(loopTrack, loopDay, loopPlays)
          : null,
    ),
  );
}

/// 2025 年的格式：没有歌手总数与歌手排行，歌手与专辑只有收听分钟数。
ListeningRewind? _rewindFrom2025(Map<String, dynamic> data, int year) {
  final all = _map(data['play_all']);
  final minutes = _int(all?['play_time']);
  final songs = _int(all?['play_cnt']);
  if (minutes <= 0 && songs <= 0) return null;

  final artwork = <String, String?>{};
  final singer = _map(data['top1_singer']);
  final singerName = _text(singer?['singer_name']);
  if (singerName.isNotEmpty) {
    artwork[singerName] = _picture(singer?['singer_pic']);
  }
  final monthlyTopArtists = <int, String>{};
  for (final item in _list(data['moth_dur'])) {
    final month = _month(item['month']);
    final name = _text(item['singer_name']);
    if (month == null || name.isEmpty) continue;
    monthlyTopArtists[month] = name;
    artwork[name] ??= _picture(item['singer_pic']);
  }

  final tracks = <ListeningTrackTotal>[];
  for (final item in _list(data['year_play_list'])) {
    final track = _track(item['song_info']);
    if (track == null) continue;
    tracks.add(ListeningTrackTotal(track: track, plays: _int(item['num'])));
  }

  final first = _map(data['first_song']);
  final firstTrack = _track(first?['song_info']);
  final firstDay = _date(first?['first_play_time']);
  final loop = _map(data['play_loop_day']);
  final loopTrack = _track(loop?['song_info']);
  final loopDay = _date(loop?['last_time']) ?? _date(loop?['date']);
  final loopPlays = _int(loop?['play_cnt']);

  return ListeningRewind(
    label: '$year 年',
    tracks: tracks,
    topArtists: [if (singerName.isNotEmpty) MapEntry(singerName, 0)],
    artistArtwork: artwork,
    topAlbums: [
      for (final item in _list(data['top10_album']))
        if (_text(item['album_name']).isNotEmpty)
          ListeningAlbumTotal(
            album: _text(item['album_name']),
            artist: _text(item['singer_name']),
            artwork: _picture(item['album_pic']),
            plays: 0,
          ),
    ],
    report: ListeningYearReport(
      year: year,
      minutes: minutes,
      songs: songs,
      days: _int(data['login_days']),
      monthlyTopArtists: monthlyTopArtists,
      firstPlay: firstTrack == null || firstDay == null
          ? null
          : ListeningFirstPlay(firstTrack, firstDay),
      replay:
          loopTrack != null &&
              loopDay != null &&
              loopPlays >= ListeningYearReport.minimumReplays
          ? ListeningReplay(loopTrack, loopDay, loopPlays)
          : null,
    ),
  );
}

Map<String, dynamic>? _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

List<Map<String, dynamic>> _list(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) Map<String, dynamic>.from(item),
];

/// 报告的每一页分 A/B 两面，统计用的主要内容在 A 面。
Map<String, dynamic>? _section(Map<String, dynamic> data, String key) =>
    _map(_map(data[key])?['a_info']);

String _text(Object? value) => value == null ? '' : '$value'.trim();

int _int(Object? value) =>
    value is num ? value.round() : num.tryParse(_text(value))?.round() ?? 0;

String? _picture(Object? value) {
  final url = _text(value);
  return url.isEmpty ? null : url.replaceAll('{size}', '400');
}

/// 月份可能是 `1`、`01` 或带年份的 `2026-01`，取最后两位数字。
int? _month(Object? value) {
  final digits = _text(value).replaceAll(RegExp(r'\D'), '');
  final month = int.tryParse(
    digits.length > 2 ? digits.substring(digits.length - 2) : digits,
  );
  return month != null && month >= 1 && month <= 12 ? month : null;
}

/// 日期可能是 `2026-01-02`、`20260102` 或秒/毫秒时间戳。
DateTime? _date(Object? value) {
  final text = _text(value);
  if (RegExp(r'^\d{10}$|^\d{13}$').hasMatch(text)) {
    final stamp = int.parse(text);
    final at = DateTime.fromMillisecondsSinceEpoch(
      text.length == 10 ? stamp * 1000 : stamp,
    );
    return DateTime(at.year, at.month, at.day);
  }
  final match = RegExp(r'(\d{4})\D?(\d{1,2})\D?(\d{1,2})').firstMatch(text);
  if (match == null) return null;
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return DateTime(int.parse(match[1]!), month, day);
}

ListeningTrack? _track(Object? value) {
  final info = _map(value);
  final title = _text(info?['songname']);
  if (title.isEmpty) return null;
  final mix = _text(info?['mixsongid']);
  return ListeningTrack(
    key: title,
    title: title,
    artist: _text(info?['author_name']),
    album: '',
    artwork: _picture(info?['pic']),
    mixsongid: mix.isEmpty ? null : mix,
  );
}
