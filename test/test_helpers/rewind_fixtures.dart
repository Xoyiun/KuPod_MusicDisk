import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_artwork.dart';

/// 内容齐全的年度报告，会生成全部 12 页。
Map<String, dynamic> yearReportData() => {
  'play_all': {
    'a_info': {
      'play_duration_m': 6000,
      'play_song_cnt': 321,
      'play_singer_cnt': 88,
      'play_days': 200,
    },
  },
  'year_singer': {
    'a_info': {
      'singer_info': {'name': '年报歌手'},
      'top_singers': [
        for (final (index, name) in ['年报歌手', '乙', '丙', '丁', '戊'].indexed)
          {
            'singer_info': {'name': name},
            'play_cnt': 90 - index * 10,
          },
      ],
    },
  },
  'month_top1_singer': {
    'a_info': {
      'month_top1_singers': [
        for (var month = 1; month <= 12; month++)
          {
            'month': month,
            'singer_info': {'name': '月度歌手$month'},
          },
      ],
    },
  },
  'year_playlist': {
    'a_playlist': [
      for (var i = 1; i <= 5; i++)
        {
          'play_cnt': 60 - i,
          'song_info': {'songname': '年报歌$i', 'author_name': '年报歌手'},
        },
    ],
  },
  'year_album': {
    'play_cnt': 25,
    'album_info': {'name': '年报专辑', 'singer_name': '年报歌手'},
  },
  'first_song': {
    'a_info': {
      'time': '2026-01-02',
      'song_info': {'songname': '第一首', 'author_name': '乙'},
    },
  },
  'special_day': {
    'a_info': {
      'type': 1,
      'dt': '20260304',
      'loop_cnt': 9,
      'song_info': {'songname': '循环歌', 'author_name': '丙'},
    },
  },
};

ListeningRewind yearRewind() =>
    listeningRewindFromKugouReport(yearReportData(), 2026)!;

/// 禁用在线补全，避免访问不存在的内置服务产生挂起定时器。
ListeningRewindArtworkResolver offlineArtworkResolver() =>
    ListeningRewindArtworkResolver(
      historyLoader: () async => const [],
      detailsFetcher: (_) async => const {},
      songCoverSearcher: (_, _) async => null,
      artistAvatarFetcher: (_) async => null,
      onlineEnabled: () => false,
    );
