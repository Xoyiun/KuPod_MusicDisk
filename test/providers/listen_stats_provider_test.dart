import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/data/repositories/settings_repository.dart';
import 'package:kupod_musicdisk/providers/listen_stats_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';

import '../test_helpers/fake_secure_storage.dart';

/// /user/listen · /user/history 响应结构未文档化：本文件用防御式解析的
/// 多形态样例（info/list/songs 数组、嵌套 song 层、字段别名）锁定解析行为，
/// 实调确认真实字段后可收窄候选集，但不应破坏这些兜底。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late KugouApiClient client;
  late _ListenApiAdapter adapter;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'settings_play_history_read_source': 'standard',
    });
    installFakeSecureStorage();
    client = KugouApiClient();
    adapter = _ListenApiAdapter();
    client.dio.httpClientAdapter = adapter;
    final generation = KugouApiClient.markServerStarting();
    KugouApiClient.markServerReady(generation);
    await client.clearCookies();
  });

  tearDown(() {
    uninstallFakeSecureStorage();
  });

  // ==================== 模型防御式解析 ====================

  group('KugouListenRanking.fromJson 防御式解析', () {
    test('data.lists 数组（2026-10-11 实机确认真值键）+ count 字段', () {
      // 实机样本的数据层结构：data_date/servertime/lists/total_history/
      // total_week/hide_mixsongids（条目级字段以真实非空响应为准，此处用别名样例）
      final ranking = KugouListenRanking.fromJson(
        {
          'status': 1,
          'error_code': 0,
          'data': {
            'data_date': 20240629,
            'servertime': 1791731336,
            'lists': [
              {
                'hash': 'hash-a',
                'filename': '歌手A - 歌一',
                'count': 12,
              },
              {'hash': 'hash-b', 'ori_audio_name': '歌二', 'count': 3},
            ],
            'total_history': 3,
            'total_week': 0,
            'hide_mixsongids': <Object?>[],
          },
        },
        type: 1,
      );
      expect(ranking.ok, isTrue);
      expect(ranking.type, 1);
      expect(ranking.songs, hasLength(2));
      expect(ranking.songs[0].song.id, 'hash-a');
      expect(ranking.songs[0].playCount, 12);
      expect(ranking.songs[1].song.title, contains('歌二'));
      expect(ranking.songs[1].playCount, 3);
    });

    test('实机确认的空响应形态：lists 空数组 + ok=true（不是失败）', () {
      final ranking = KugouListenRanking.fromJson(
        const {
          'data': {
            'data_date': 20240629,
            'servertime': 1791731336,
            'lists': <Object?>[],
            'total_history': 3,
            'total_week': 0,
            'hide_mixsongids': <Object?>[],
          },
          'status': 1,
          'error_code': 0,
        },
      );
      expect(ranking.ok, isTrue);
      expect(ranking.songs, isEmpty);
    });

    test('data.info 数组 + count 字段（防御式候选）', () {
      final ranking = KugouListenRanking.fromJson(
        {
          'status': 1,
          'error_code': 0,
          'data': {
            'info': [
              {
                'hash': 'hash-a',
                'filename': '歌手A - 歌一',
                'count': 12,
              },
              {'hash': 'hash-b', 'ori_audio_name': '歌二', 'count': 3},
            ],
          },
        },
        type: 1,
      );
      expect(ranking.ok, isTrue);
      expect(ranking.type, 1);
      expect(ranking.songs, hasLength(2));
      expect(ranking.songs[0].song.id, 'hash-a');
      expect(ranking.songs[0].playCount, 12);
      expect(ranking.songs[1].song.title, contains('歌二'));
      expect(ranking.songs[1].playCount, 3);
    });

    test('data.list 数组 + play_count 别名 + 嵌套 song 层', () {
      final ranking = KugouListenRanking.fromJson(
        const {
          'data': {
            'list': [
              {
                'song': {
                  'hash': 'hash-c',
                  'songname': '歌三',
                  'author_name': '歌手C',
                  'play_count': 7,
                },
              },
            ],
          },
        },
      );
      expect(ranking.songs, hasLength(1));
      expect(ranking.songs[0].song.id, 'hash-c');
      expect(ranking.songs[0].song.artist, '歌手C');
      expect(ranking.songs[0].playCount, 7);
    });

    test('count 缺失 → playCount 为 null（UI 只显示排名）', () {
      final ranking = KugouListenRanking.fromJson(
        const {
          'data': {
            'songs': [
              {'hash': 'hash-d', 'name': '歌四'},
            ],
          },
        },
      );
      expect(ranking.songs, hasLength(1));
      expect(ranking.songs[0].playCount, isNull);
    });

    test('业务失败（error_code 非 0）→ ok=false 且 songs 空', () {
      final ranking = KugouListenRanking.fromJson(
        const {'status': 0, 'error_code': 20010, 'data': null},
      );
      expect(ranking.ok, isFalse);
      expect(ranking.songs, isEmpty);
    });

    test('无数组结构 → songs 空（不抛异常）', () {
      final ranking = KugouListenRanking.fromJson(const {'status': 1});
      expect(ranking.ok, isTrue);
      expect(ranking.songs, isEmpty);
    });
  });

  group('KugouHistorySnapshot.fromJson 防御式解析', () {
    test('data.lists（实机确认键）条目 + timestamp 归一化（毫秒→秒）+ bp 游标', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'status': 1,
          'error_code': 0,
          'data': {
            'lists': [
              {'hash': 'h1', 'filename': '歌一', 'timestamp': 1700000000123},
              {'hash': 'h2', 'songname': '歌二', 'timestamp': 1700000000},
            ],
            'bp': 'next-cursor-1',
          },
        },
      );
      expect(snapshot.ok, isTrue);
      expect(snapshot.entries, hasLength(2));
      expect(snapshot.entries[0].song.id, 'h1');
      // 毫秒归一化为秒
      expect(snapshot.entries[0].timestampSec, 1700000000);
      expect(snapshot.entries[1].timestampSec, 1700000000);
      expect(snapshot.nextBp, 'next-cursor-1');
      expect(snapshot.hasMore, isTrue);
    });

    test('data.list 条目（防御式候选）+ timestamp 归一化', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'status': 1,
          'error_code': 0,
          'data': {
            'list': [
              {'hash': 'h1', 'filename': '歌一', 'timestamp': 1700000000123},
              {'hash': 'h2', 'songname': '歌二', 'timestamp': 1700000000},
            ],
            'bp': 'next-cursor-1',
          },
        },
      );
      expect(snapshot.ok, isTrue);
      expect(snapshot.entries, hasLength(2));
      expect(snapshot.entries[0].song.id, 'h1');
      // 毫秒归一化为秒
      expect(snapshot.entries[0].timestampSec, 1700000000);
      expect(snapshot.entries[1].timestampSec, 1700000000);
      expect(snapshot.nextBp, 'next-cursor-1');
      expect(snapshot.hasMore, isTrue);
    });

    test('同時帶多個時間欄位時以 ot 為準，缺少 ot 才用其他欄位', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'data': {
            'lists': [
              {
                'hash': 'h1',
                'filename': '歌一',
                'timestamp': 1600000000,
                'time': 240,
                'ot': 1700000000,
              },
              {'hash': 'h2', 'filename': '歌二', 'timestamp': 1650000000},
            ],
          },
        },
      );
      expect(snapshot.entries.map((e) => e.timestampSec), [
        1700000000,
        1650000000,
      ]);
    });

    test('无游标 → hasMore=false', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'data': {
            'list': [
              {'hash': 'h1', 'filename': '歌一'},
            ],
          },
        },
      );
      expect(snapshot.nextBp, isNull);
      expect(snapshot.hasMore, isFalse);
    });

    test('空页：entries 空 + 有游标 → 空数组是合法结果', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'data': {'list': [], 'bp': 'cursor-end'},
        },
      );
      expect(snapshot.entries, isEmpty);
      expect(snapshot.hasMore, isTrue);
    });

    test('has_more=0 时即使带 bp 也不再翻页', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'status': 1,
          'data': {
            'songs': [],
            'bp': 'cursor-end',
            'has_more': 0,
          },
        },
      );
      expect(snapshot.nextBp, isNull);
      expect(snapshot.hasMore, isFalse);
    });

    test('概念版响应：data.songs + info + has_more=1 正常解析', () {
      final snapshot = KugouHistorySnapshot.fromJson(
        const {
          'status': 1,
          'error_code': 0,
          'data': {
            'bp': '1800000000:1800000000:123',
            'has_more': 1,
            'songs': [
              {
                'mxid': 123,
                'ot': 1800000000,
                'pc': 3,
                'op': 1,
                'info': {
                  'name': '概念歌',
                  'singername': '歌手C',
                  'hash': 'ch1',
                  'timelen': 200000,
                },
              },
            ],
          },
        },
      );
      expect(snapshot.ok, isTrue);
      expect(snapshot.entries, hasLength(1));
      expect(snapshot.entries.first.song.id, 'ch1');
      expect(snapshot.entries.first.timestampSec, 1800000000);
      expect(snapshot.entries.first.playCount, 3);
      expect(snapshot.nextBp, '1800000000:1800000000:123');
      expect(snapshot.hasMore, isTrue);
    });
  });

  // ==================== Provider 拉取与翻页 ====================

  group('ListenStatsProvider', () {
    /// 构造 /user/history 的歌曲条目（实机确认结构：songs[] + 嵌套 info{} + pc/ot）。
    Map<String, dynamic> historyItem(
      String hash, {
      required String name,
      required String artist,
      int pc = 1,
      int ot = 0,
      String? album,
    }) =>
        {
          'mxid': hash.hashCode & 0x7fffffff,
          'ot': ot,
          'pc': pc,
          'op': 1,
          'sr': 0,
          'info': {
            'name': name,
            'singername': artist,
            'hash': hash,
            'timelen': 200000,
            'mixsongid': hash.hashCode & 0x7fffffff,
            if (album != null) 'album_name': album,
          },
        };

    Map<String, dynamic> rankResponse(
      List<(String, int)> songs, {
      int dataDate = 20261221,
    }) =>
        {
          'status': 1,
          'error_code': 0,
          'data': {
            'data_date': dataDate,
            'servertime': 1800000000,
            'lists': [
              for (final (hash, count) in songs)
                {'hash': hash, 'filename': '歌手 - $hash', 'count': count},
            ],
          },
        };

    test('loadRanking：请求时光机榜单 + 缓存复用（第二次不发请求）', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.rankResponses['0'] = rankResponse([('h2', 9), ('h1', 5)]);
      await provider.loadRanking(0);

      expect(adapter.rankQueries.map((q) => q['type']), ['0']);
      expect(adapter.historyQueries, isEmpty, reason: '榜单不再由历史派生');
      expect(adapter.youthHistoryQueries, isEmpty, reason: '榜单不再由历史派生');
      expect(provider.rankingSongs(0).map((r) => r.song.id), ['h2', 'h1']);
      expect(provider.rankingSongs(0).map((r) => r.playCount), [9, 5]);
      expect(provider.rankingDataDate(0), '2026-12-21');
      expect(provider.rankingServerTimeSec(0), 1800000000);
      expect(provider.isRankingLoaded(0), isTrue);
      expect(provider.rankingError(0), isNull);

      await provider.loadRanking(0);
      expect(adapter.rankQueries, hasLength(1), reason: '缓存复用');

      adapter.rankResponses['0'] = rankResponse([('h3', 1)]);
      await provider.loadRanking(0, force: true);
      expect(adapter.rankQueries, hasLength(2), reason: 'force 重新请求');
      expect(provider.rankingSongs(0).map((r) => r.song.id), ['h3'],
          reason: '整榜替换而非追加');
    });

    test('周榜与累计榜各自请求、互不影响', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.rankResponses['0'] = rankResponse([('w1', 3)]);
      adapter.rankResponses['1'] = rankResponse([('o1', 30), ('w1', 3)]);

      await provider.loadRanking(0);
      expect(provider.rankingSongs(0).map((r) => r.song.id), ['w1']);
      expect(provider.isRankingLoaded(1), isFalse, reason: '只加载了周榜');
      expect(provider.rankingSongs(1), isEmpty);

      await provider.loadRanking(1);
      expect(adapter.rankQueries.map((q) => q['type']), ['0', '1']);
      expect(provider.rankingSongs(1).map((r) => r.song.id), ['o1', 'w1']);
      expect(provider.rankingSongs(0).map((r) => r.song.id), ['w1']);
    });

    test('排行业务失败：置 error 不置 loaded（区分空与失败）', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.rankResponses['0'] = {'status': 0, 'error_code': 20010};
      await provider.loadRanking(0);

      expect(provider.isRankingLoaded(0), isFalse);
      expect(provider.isLoadingRanking(0), isFalse);
      expect(provider.rankingError(0), isNotNull);
      expect(provider.rankingSongs(0), isEmpty);

      // 对照：成功的空榜是 loaded 且无 error；失败后可直接重试
      adapter.rankResponses['0'] = rankResponse([]);
      await provider.loadRanking(0);
      expect(provider.isRankingLoaded(0), isTrue);
      expect(provider.rankingError(0), isNull);
      expect(provider.rankingSongs(0), isEmpty);
    });

    test('概念版增量同步：从断点续拉，同曲合并 pc 取最大、ot 取最新', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.youthHistoryResponses = [
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('dup', name: '重复歌', artist: 'A', pc: 7, ot: 1800000000),
              historyItem('keep', name: '旧歌', artist: 'B', pc: 1, ot: 1800000100),
            ],
            'bp': 'sync-1',
            'has_more': 0,
          },
        },
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('dup', name: '重复歌', artist: 'A', pc: 2, ot: 1800000200),
            ],
            'bp': 'sync-2',
            'has_more': 0,
          },
        },
      ];
      await provider.loadHistory();
      await provider.loadHistory(force: true);

      expect(adapter.youthHistoryQueries.map((q) => q['bp']), [null, 'sync-1']);
      expect(provider.historyEntries.map((e) => e.song.id), ['dup', 'keep']);
      expect(provider.historyEntries.first.playCount, 7, reason: 'pc 取最大');
      expect(provider.historyEntries.first.timestampSec, 1800000200,
          reason: 'ot 取最新');
    });

    test('概念版单次同步最多 20 页，剩余页可继续加载', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.youthHistoryResponses = [
        for (var i = 1; i <= 25; i++)
          {
            'status': 1,
            'data': {
              'songs': [
                historyItem('p$i', name: '歌$i', artist: 'A', ot: 1800000000 + i),
              ],
              'bp': 'c$i',
              'has_more': 1,
            },
          },
      ];
      await provider.loadHistory();

      expect(adapter.youthHistoryQueries, hasLength(20));
      expect(provider.historyEntries, hasLength(20));
      expect(provider.historyHasMore, isTrue);

      await provider.loadMoreHistory();
      expect(adapter.youthHistoryQueries, hasLength(21));
      expect(adapter.youthHistoryQueries.last['bp'], 'c20');
      expect(provider.historyEntries, hasLength(21));
    });

    test('loadHistory + loadMoreHistory：bp 游标翻页拼接', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.historyResponses = [
        {
          'status': 1,
          'data': {
            'list': [
              {'hash': 'h1', 'filename': '歌一', 'timestamp': 1700000000},
            ],
            'bp': 'cursor-1',
          },
        },
        {
          'status': 1,
          'data': {
            'list': [
              {'hash': 'h2', 'filename': '歌二', 'timestamp': 1700000100},
              {'hash': 'h3', 'filename': '歌三', 'timestamp': 1700000200},
            ],
            'bp': 'cursor-2',
          },
        },
      ];
      await provider.loadHistory();

      expect(adapter.historyQueries, hasLength(1));
      expect(adapter.historyQueries.first.containsKey('bp'), isFalse,
          reason: '首页不带 bp');
      expect(provider.historyEntries, hasLength(1));
      expect(provider.historyHasMore, isTrue);

      await provider.loadMoreHistory();

      expect(adapter.historyQueries, hasLength(2));
      expect(adapter.historyQueries.last['bp'], 'cursor-1');
      // 客户端按 ot 降序排序（服务端顺序不可依赖）：h3(200) > h2(100) > h1(0)
      expect(provider.historyEntries.map((e) => e.song.id), ['h3', 'h2', 'h1']);
      expect(provider.historyHasMore, isTrue);
    });

    test('历史按播放时间降序排序（服务端顺序不可依赖）', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      // 模拟实机观察到的乱序：新记录散落在旧记录之间
      adapter.historyResponses = [
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('mid', name: '中', artist: 'A', ot: 1700000500),
              historyItem('today', name: '今天', artist: 'A', ot: 1700009999),
              historyItem('old', name: '老', artist: 'B', ot: 1700000000),
              historyItem('no-ts', name: '无时间', artist: 'C'),
            ],
          },
        },
      ];
      await provider.loadHistory();

      expect(
        provider.historyEntries.map((e) => e.song.id).toList(),
        ['today', 'mid', 'old', 'no-ts'],
        reason: 'ot 降序；无时间戳沉底',
      );
    });

    test('翻页空页 → 停止（hasMore=false）', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.historyResponses = [
        {
          'status': 1,
          'data': {
            'list': [
              {'hash': 'h1', 'filename': '歌一'},
            ],
            'bp': 'cursor-1',
          },
        },
        {
          'status': 1,
          'data': {'list': []},
        },
      ];
      await provider.loadHistory();
      await provider.loadMoreHistory();

      expect(provider.historyEntries, hasLength(1));
      expect(provider.historyHasMore, isFalse);
    });

    test('loadMoreHistory 在无游标时为空操作', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.historyResponses = [
        {
          'status': 1,
          'data': {
            'list': [
              {'hash': 'h1', 'filename': '歌一'},
            ],
          },
        },
      ];
      await provider.loadHistory();
      expect(provider.historyHasMore, isFalse);

      await provider.loadMoreHistory();
      expect(adapter.historyQueries, hasLength(1));
    });

    test('syncLoginState：账号翻转清空缓存', () async {
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      await provider.loadRanking(0);
      await provider.loadHistory();
      expect(provider.isRankingLoaded(0), isTrue);
      expect(provider.historyLoaded, isTrue);

      provider.syncLoginState(loggedIn: true, userid: '10086');

      expect(provider.isRankingLoaded(0), isFalse);
      expect(provider.historyLoaded, isFalse);
      expect(provider.historyEntries, isEmpty);
      // 同参数重复同步不清
      provider.syncLoginState(loggedIn: true, userid: '10086');
      expect(provider.historyLoaded, isFalse);
    });

    test('默认读取源：走概念版 /youth/playhistory/get，一次沿 bp 拉齐所有页', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.youthHistoryResponses = [
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('c1', name: '概念歌', artist: 'A', pc: 2, ot: 1800000000),
            ],
            'bp': 'bp-c1',
            'has_more': 1,
          },
        },
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('c2', name: '概念歌2', artist: 'B', pc: 1, ot: 1800000100),
            ],
            'bp': 'bp-c2',
            'has_more': 0,
          },
        },
      ];

      await provider.loadHistory();

      expect(adapter.historyQueries, isEmpty, reason: '不应命中旧接口');
      expect(adapter.youthHistoryQueries, hasLength(2));
      expect(adapter.youthHistoryQueries.first.containsKey('bp'), isFalse);
      expect(adapter.youthHistoryQueries.last['bp'], 'bp-c1');
      expect(provider.historyEntries.map((e) => e.song.id), ['c2', 'c1']);
      expect(provider.historyHasMore, isFalse, reason: 'has_more=0 停止翻页');
      expect(provider.historyReadSourceIsConcept, isTrue);

      await provider.loadMoreHistory();
      expect(adapter.youthHistoryQueries, hasLength(2), reason: '已拉齐，不再请求');
    });

    test('上传通道设置不影响读取源', () async {
      SharedPreferences.setMockInitialValues({
        'settings_play_history_upload_edition': 'standard',
      });
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.youthHistoryResponses = [
        {
          'status': 1,
          'data': {'songs': [], 'has_more': 0},
        },
      ];
      await provider.loadHistory();

      expect(adapter.youthHistoryQueries, hasLength(1));
      expect(adapter.historyQueries, isEmpty);
    });

    test('switchHistorySource：切换后清空缓存并改走旧接口', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = ListenStatsProvider();
      addTearDown(provider.dispose);

      adapter.youthHistoryResponses = [
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('c1', name: '概念歌', artist: 'A', ot: 1800000000),
            ],
            'has_more': 0,
          },
        },
      ];
      await provider.loadHistory();
      expect(provider.historyEntries, hasLength(1));

      final nowStandard = await provider.switchHistorySource();
      expect(nowStandard, 'standard');
      expect(
        await SettingsRepository().getPlayHistoryReadSource(),
        'standard',
      );
      expect(provider.historyReadSourceIsConcept, isFalse);
      expect(provider.historyEntries, isEmpty);
      expect(provider.historyLoaded, isFalse);

      adapter.historyResponses = [
        {
          'status': 1,
          'data': {
            'songs': [
              historyItem('s1', name: '旧歌', artist: 'B', ot: 1800000200),
            ],
          },
        },
      ];
      await provider.loadHistory(force: true);

      expect(adapter.youthHistoryQueries, hasLength(1), reason: '仅首次概念版请求');
      expect(adapter.historyQueries, hasLength(1));
      expect(provider.historyEntries.map((e) => e.song.id), ['s1']);
    });
  });

  // ==================== 统计聚合纯函数 ====================

  group('computeListenStats', () {
    Song songOf(
      String id, {
      String artist = '歌手A',
      String album = '专辑一',
      String? artistId,
    }) =>
        Song(
          id: id,
          title: '歌$id',
          artist: artist,
          album: album,
          duration: const Duration(seconds: 180),
          artistId: artistId,
        );

    test('次数合计 + 歌手/专辑聚合 + 高频歌曲排序', () {
      final agg = computeListenStats(
        weekSongs: [
          KugouRankedSong(song: songOf('w1'), playCount: 10),
          KugouRankedSong(song: songOf('w2'), playCount: 5),
        ],
        allTimeSongs: [
          KugouRankedSong(song: songOf('t1'), playCount: 30),
          KugouRankedSong(
            song: songOf('t2', artist: '歌手A、歌手B'),
            playCount: 20,
          ),
          KugouRankedSong(
            song: songOf('t3', artist: '歌手C', album: '专辑二'),
            playCount: 40,
          ),
        ],
        historyEntries: const [],
      );

      expect(agg.weekTotalPlays, 15);
      expect(agg.weekSongCount, 2);
      expect(agg.totalPlays, 90);
      expect(agg.totalSongCount, 3);
      // 歌手聚合：歌手A = 30 + 20 = 50（多歌手拆分），歌手B = 20
      expect(agg.topArtists.first.name, '歌手A');
      expect(agg.topArtists.first.plays, 50);
      expect(agg.topArtists.first.songCount, 2);
      // 专辑聚合：专辑一 = 30 + 20 = 50 > 专辑二 40
      expect(agg.topAlbum!.name, '专辑一');
      expect(agg.topAlbum!.plays, 50);
      expect(agg.topAlbum!.songCount, 2);
      // 高频歌曲按次数降序
      expect(agg.topSongs.first.song.id, 't3');
      expect(agg.topSongs, hasLength(3));
    });

    test('7 天柱状图与时段偏好（历史时间戳聚合，7 天窗口含空天）', () {
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);
      final agg = computeListenStats(
        weekSongs: const [],
        allTimeSongs: const [],
        historyEntries: [
          // 今天 3 点（凌晨桶）与 15 点（下午桶）
          KugouHistoryEntry(
            song: songOf('h1'),
            timestampSec: todayStart
                .add(const Duration(hours: 3))
                .millisecondsSinceEpoch ~/
                1000,
          ),
          KugouHistoryEntry(
            song: songOf('h2'),
            timestampSec: todayStart
                .add(const Duration(hours: 15))
                .millisecondsSinceEpoch ~/
                1000,
          ),
          // 3 天前
          KugouHistoryEntry(
            song: songOf('h3'),
            timestampSec: todayStart
                .subtract(const Duration(days: 3))
                .millisecondsSinceEpoch ~/
                1000,
          ),
          // 8 天前（窗外，不计入 7 天但计入时段）
          KugouHistoryEntry(
            song: songOf('h4'),
            timestampSec: todayStart
                .subtract(const Duration(days: 8))
                .millisecondsSinceEpoch ~/
                1000,
          ),
        ],
      );

      expect(agg.historyTimeAvailable, isTrue);
      expect(agg.historySampleCount, 4);
      expect(agg.last7Days, hasLength(7));
      expect(agg.last7Days.last.plays, 2, reason: '今天 2 条');
      expect(agg.last7Days[3].plays, 1, reason: '3 天前 1 条');
      expect(agg.last7Days[2].plays, 0, reason: '4 天前无记录');
      // 时段：3 点→凌晨；15 点→下午；3 天前与 8 天前均按 0 点→凌晨
      expect(agg.timeBuckets[0], 3, reason: '凌晨：h1(3点) + h3(0点) + h4(0点)');
      expect(agg.timeBuckets[2], 1, reason: '下午 15 点');
    });

    test('无时间戳 → historyTimeAvailable=false（UI 降级隐藏）', () {
      final agg = computeListenStats(
        weekSongs: const [],
        allTimeSongs: const [],
        historyEntries: [
          KugouHistoryEntry(
            song: Song(
              id: 'x',
              title: 't',
              artist: 'a',
              album: 'b',
              duration: const Duration(seconds: 60),
            ),
          ),
        ],
      );
      expect(agg.historyTimeAvailable, isFalse);
      expect(agg.historySampleCount, 0);
    });
  });
}

/// /youth/listen/rank + /user/history + /youth/playhistory/get 的 Dio adapter mock。
class _ListenApiAdapter implements HttpClientAdapter {
  /// /youth/listen/rank 按 type 返回的响应体；未设置的 type 返回空榜
  final Map<String, Map<String, dynamic>> rankResponses = {};

  /// /user/history 按调用次序弹出的响应队列
  List<Map<String, dynamic>> historyResponses = [];

  /// /youth/playhistory/get 按调用次序弹出的响应队列
  List<Map<String, dynamic>> youthHistoryResponses = [];

  final List<Map<String, String>> rankQueries = [];
  final List<Map<String, String>> historyQueries = [];
  final List<Map<String, String>> youthHistoryQueries = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path == '/youth/listen/rank') {
      final query = options.uri.queryParameters;
      rankQueries.add(query);
      return _json(
        rankResponses[query['type']] ??
            const {
              'status': 1,
              'data': {'lists': []},
            },
      );
    }
    if (path == '/user/history') {
      historyQueries.add(options.uri.queryParameters);
      if (historyResponses.isNotEmpty) {
        return _json(historyResponses.removeAt(0));
      }
      return _json(const {
        'status': 1,
        'data': {'list': []},
      });
    }
    if (path == '/youth/playhistory/get') {
      youthHistoryQueries.add(options.uri.queryParameters);
      if (youthHistoryResponses.isNotEmpty) {
        return _json(youthHistoryResponses.removeAt(0));
      }
      return _json(const {
        'status': 1,
        'data': {'songs': [], 'has_more': 0},
      });
    }
    // 其余路径（refreshUserInfo 的用户信息等）统一空对象
    return _json(const {});
  }

  ResponseBody _json(Map<String, dynamic> obj) => ResponseBody.fromString(
        jsonEncode(obj),
        200,
        headers: const {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  void close({bool force = false}) {}
}
