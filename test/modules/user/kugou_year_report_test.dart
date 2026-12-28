import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind.dart';

/// 字段结构取自 2026 年报告页脚本；没有真实响应样本，数值为构造数据。
Map<String, dynamic> _yearData() => {
  'play_all': {
    'a_info': {
      'play_duration_m': 12345,
      'play_song_cnt': '678',
      'play_singer_cnt': 90,
      'play_days': 300,
    },
  },
  'year_singer': {
    'a_info': {
      'singer_info': {'name': '甲', 'pic': 'https://img/{size}/a.jpg'},
      'top_singers': [
        {'singer_info': {'name': '甲'}, 'play_cnt': 80},
        {'singer_info': {'name': '乙'}, 'play_cnt': 60},
      ],
    },
  },
  'month_top1_singer': {
    'a_info': {
      'month_top1_singers': [
        {'month': '01', 'singer_info': {'name': '甲'}},
        {'month': '2026-12', 'singer_info': {'name': '丙', 'pic': 'c.jpg'}},
        {'month': 13, 'singer_info': {'name': '丁'}},
      ],
    },
  },
  'year_song': {
    'a_info': {
      'play_cnt': 40,
      'song_info': {'songname': '歌一', 'author_name': '甲', 'mixsongid': 1},
    },
  },
  'year_playlist': {
    'a_playlist': [
      {'play_cnt': 40, 'song_info': {'songname': '歌一', 'author_name': '甲'}},
      {'play_cnt': 30, 'song_info': {'songname': '歌二', 'author_name': '乙'}},
      {'play_cnt': 20, 'song_info': null},
    ],
  },
  'year_album': {
    'play_cnt': 25,
    'album_info': {'name': '专辑', 'singer_name': '甲'},
  },
  'first_song': {
    'a_info': {
      'time': '2026-01-02 08:30:00',
      'song_info': {'songname': '歌二', 'author_name': '乙'},
    },
  },
  'special_day': {
    'a_info': {
      'type': 1,
      'dt': '20260304',
      'loop_cnt': 9,
      'song_info': {'songname': '歌一', 'author_name': '甲'},
    },
  },
};

class _Paths extends PathProviderPlatform {
  _Paths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => '$root/data';

  @override
  Future<String?> getApplicationCachePath() async => '$root/cache';

  @override
  Future<String?> getTemporaryPath() async => '$root/cache';
}

void main() {
  final range = ListeningRewindRange.of(
    ListeningRewindPeriod.year,
    DateTime(2026, 12, 29),
  );

  test('报告转换：总数、排行、月度歌手、第一首歌与单曲循环', () {
    final rewind = listeningRewindFromKugouReport(_yearData(), range)!;
    expect(rewind.isEmpty, isFalse);
    expect(rewind.report!.minutes, 12345);
    expect(rewind.songCount, 678);
    expect(rewind.artistCount, 90);
    expect(rewind.activeDays, 300);
    expect(rewind.topArtists.map((e) => (e.key, e.value)), [
      ('甲', 80),
      ('乙', 60),
    ]);
    expect(rewind.summary.artistArtwork['甲'], 'https://img/400/a.jpg');
    expect(rewind.summary.tracks.map((t) => t.track.title), ['歌一', '歌二']);
    expect(rewind.topAlbums.single.plays, 25);
    expect(rewind.year!.monthlyTopArtists, {1: '甲', 12: '丙'});
    expect(rewind.year!.firstPlay!.day, DateTime(2026, 1, 2));
    expect(rewind.replay!.day, DateTime(2026, 3, 4));
    expect(rewind.replay!.plays, 9);
  });

  test('只有总数也能显示，没有总数则不采用', () {
    final rewind = listeningRewindFromKugouReport({
      'play_all': {
        'a_info': {'play_duration_m': 10},
      },
      'year_song': 'unexpected',
    }, range)!;
    expect(rewind.summary.tracks, isEmpty);
    expect(rewind.year!.firstPlay, isNull);
    expect(listeningRewindFromKugouReport(const {}, range), isNull);
  });

  test('每年的官方入口都有代号与酷狗官方地址', () {
    expect(kugouYearReportEditions, contains(2026));
    for (final edition in kugouYearReportEditions.values) {
      expect(edition.code, isNotEmpty);
      expect(Uri.parse(edition.page).host, 'activity.kugou.com');
      // 地址会比对与存档，不能带账号参数。
      expect(Uri.parse(edition.page).hasQuery, isFalse);
    }
  });

  test('默认存进应用数据目录，而不是缓存目录', () async {
    final root = await Directory.systemTemp.createTemp('year_report_paths');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    });

    await KugouYearReportStore(
      account: () async => '7',
      fetcher: (_) async => {
        'status': 1,
        'data': {'year_data': _yearData()},
      },
    ).load(2026);
    expect(
      File('${root.path}/data/year_reports/7_2026.json').existsSync(),
      isTrue,
    );
    expect(Directory('${root.path}/cache').existsSync(), isFalse);
  });

  group('本机存档', () {
    late Directory dir;
    late List<String> requests;
    String? account;
    Map<String, dynamic>? response;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('year_report_test');
      requests = [];
      account = '7';
      response = {
        'status': 1,
        'errcode': 0,
        'data': {'nickname': '不存档', 'key': 'secret', 'year_data': _yearData()},
      };
    });
    tearDown(() => dir.delete(recursive: true));

    KugouYearReportStore store() => KugouYearReportStore(
      directory: () async => Directory('${dir.path}/reports'),
      account: () async => account,
      fetcher: (code) async {
        requests.add(code);
        return response;
      },
    );

    test('首次读取后存档，之后离线可看，且不保存读取码', () async {
      expect((await store().load(2026))!['play_all'], isNotNull);
      response = null;
      expect((await store().load(2026))!['play_all'], isNotNull);
      expect(requests, ['v2026_young']);
      final file = Directory('${dir.path}/reports').listSync().single as File;
      expect(file.readAsStringSync(), isNot(contains('secret')));
    });

    test('账号互不可见，未知年份不请求但能读旧存档', () async {
      await store().load(2026);
      account = '8';
      response = null;
      expect(await store().load(2026), isNull);
      expect(requests.length, 2);

      File('${dir.path}/reports/8_2024.json').writeAsStringSync('{"year_data":{"a":1}}');
      expect(await store().load(2025), isNull);
      expect(await store().load(2024), {'a': 1});
      expect(requests.length, 2);
      expect(await store().years(), unorderedEquals([2026, 2024]));

      account = null;
      expect(await store().years(), isEmpty);
      expect(await store().load(2026), isNull);
    });

    test('业务失败或存档损坏时不写入坏资料，下次可重试', () async {
      response = {'status': 0, 'errcode': 20018};
      expect(await store().load(2026), isNull);
      expect(Directory('${dir.path}/reports').existsSync(), isFalse);

      Directory('${dir.path}/reports').createSync();
      File('${dir.path}/reports/7_2026.json').writeAsStringSync('{bad');
      response = {
        'status': 1,
        'data': {'year_data': _yearData()},
      };
      expect(await store().load(2026), isNotNull);
      expect(requests.length, 2);
    });

    test('请求期间切换账号时放弃结果', () async {
      final switching = KugouYearReportStore(
        directory: () async => Directory('${dir.path}/reports'),
        account: () async => account,
        fetcher: (_) async {
          account = '8';
          return response;
        },
      );
      expect(await switching.load(2026), isNull);
      expect(Directory('${dir.path}/reports').existsSync(), isFalse);
    });
  });
}
