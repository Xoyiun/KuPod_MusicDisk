import 'dart:convert';

// 页面用 material_ui 的 Scaffold/AppBar（其本地化检查认自家类型），测试宿主
// 必须同样用 material_ui 的 MaterialApp（不 import flutter/material）。
import 'package:material_ui/material_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/modules/player/secondary_mini_player.dart';
import 'package:kupod_musicdisk/modules/user/listen_ranking_page.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/device_provider.dart';
import 'package:kupod_musicdisk/providers/kugou_provider.dart';
import 'package:kupod_musicdisk/providers/listen_stats_provider.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:kupod_musicdisk/providers/favorites_provider.dart';
import 'package:kupod_musicdisk/providers/local_favorites_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';

import '../../test_helpers/fake_secure_storage.dart';

/// 排行页数据源 = 概念版听歌时光机（/youth/listen/rank），周榜与累计榜
/// 各自请求：断言渲染排名/累计次数、来回切换不重复请求、空态与未登录态。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late KugouApiClient client;
  late _RankApiAdapter adapter;
  late KugouProvider kugou;
  late ListenStatsProvider stats;
  late PlayerProvider player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'settings_play_history_read_source': 'standard',
    });
    installFakeSecureStorage();
    client = KugouApiClient();
    adapter = _RankApiAdapter();
    client.dio.httpClientAdapter = adapter;
    final generation = KugouApiClient.markServerStarting();
    KugouApiClient.markServerReady(generation);
    await client.clearCookies();
    kugou = KugouProvider(registerDeviceOnStart: false);
    stats = ListenStatsProvider();
    player = PlayerProvider();
  });

  tearDown(() {
    kugou.dispose();
    stats.dispose();
    player.dispose();
    uninstallFakeSecureStorage();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ChangeNotifierProvider(create: (_) => DeviceProvider()),
          ChangeNotifierProvider<KugouProvider>.value(value: kugou),
          ChangeNotifierProvider<ListenStatsProvider>.value(value: stats),
          ChangeNotifierProvider<PlayerProvider>.value(value: player),
          // SongListItem.build 硬 select 收藏集合，harness 必须提供；
          // syncOnStart=false 防止构造期自动同步云收藏（FakeAsync 下 Dio Timer 挂起）
          ChangeNotifierProvider<FavoritesProvider>(
            create: (_) => FavoritesProvider(syncOnStart: false),
          ),
          ChangeNotifierProvider<LocalFavoritesProvider>(
            create: (_) => LocalFavoritesProvider(),
          ),
        ],
        child: const MaterialApp(home: ListenRankingPage()),
      ),
    );
    // M3ELoadingIndicator 是常驻动画，不能 pumpAndSettle
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('未登录：显示登录提示（provider 不门控请求，页面门控展示）',
      (tester) async {
    await pumpPage(tester);

    expect(find.text('登录后可查看云端听歌排行'), findsOneWidget);
  });

  group('已登录', () {
    setUp(() async {
      await client.setLoginCookies('token-abc', '10086');
      await kugou.refreshUserInfo();
    });

    testWidgets('渲染排行列表（按累计次数排序）与统计入口', (tester) async {
      await pumpPage(tester);

      expect(find.text('共 2 首 · 更新于 2026-12-21'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('12次'), findsOneWidget, reason: '累计次数来自 listen_count');
      expect(find.text('3次'), findsOneWidget);
      expect(find.byIcon(Icons.insights_outlined), findsOneWidget);
    });

    testWidgets('切换「全部累计」只请求一次累计榜，来回切换复用已载入的榜单', (tester) async {
      await pumpPage(tester);
      expect(adapter.requestedTypes, ['0']);

      Future<void> switchTo(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }

      await switchTo('全部累计');
      expect(adapter.requestedTypes, ['0', '1']);
      expect(find.text('40次'), findsOneWidget);
      expect(find.text('12次'), findsNothing);

      await switchTo('最近一周');
      expect(find.text('12次'), findsOneWidget);
      await switchTo('全部累计');
      expect(find.text('40次'), findsOneWidget);
      expect(adapter.requestedTypes, ['0', '1']);
    });

    testWidgets('云端为空：显示空态文案', (tester) async {
      adapter.rankings['0'] = [];
      await pumpPage(tester);

      expect(find.text('最近一周暂无听歌记录'), findsOneWidget);
      expect(find.text('播放在线歌曲后会自动同步到云端'), findsOneWidget);
    });
  });
}

/// /youth/listen/rank 的 Dio adapter mock，按 type 回对应榜单。
class _RankApiAdapter implements HttpClientAdapter {
  final List<String?> requestedTypes = [];

  static Map<String, dynamic> _item(
    String hash,
    String name,
    String artist,
    int count,
  ) =>
      {
        'name': name,
        'singername': artist,
        'hash': hash,
        'timelen': 200000,
        'listen_count': count,
      };

  final Map<String, List<Map<String, dynamic>>> rankings = {
    '0': [
      _item('hash-a', '遥远的她', '陈奕迅', 12),
      _item('hash-b', '心淡', '容祖儿', 3),
    ],
    '1': [_item('hash-c', '富士山下', '陈奕迅', 40)],
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/youth/listen/rank') {
      final type = options.uri.queryParameters['type'];
      requestedTypes.add(type);
      return _json({
        'status': 1,
        'error_code': 0,
        'data': {'data_date': 20261221, 'lists': rankings[type]},
      });
    }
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
