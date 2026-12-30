// 钉住歌手页关注状态：从搜索 / 播放页进来时没有初始状态，详情接口也可能不带
// 关注字段，必须按关注列表显示，已关注的歌手不能显示成未关注。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/modules/artist/artist_detail_page.dart';
import 'package:kupod_musicdisk/providers/blacklist_provider.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/device_provider.dart';
import 'package:kupod_musicdisk/providers/favorites_provider.dart';
import 'package:kupod_musicdisk/providers/kugou_provider.dart';
import 'package:kupod_musicdisk/providers/local_favorites_provider.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:kupod_musicdisk/providers/playlist_collection_notifier.dart';
import 'package:kupod_musicdisk/providers/tab_config_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';

import '../../test_helpers/fake_secure_storage.dart';

class _Adapter implements HttpClientAdapter {
  List<int> followed = [];
  Completer<void>? followListGate;
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    paths.add(path);
    Object data = <String, dynamic>{};
    if (path == '/user/follow') {
      await followListGate?.future;
      data = {
        'total': followed.length,
        'lists': [
          for (final id in followed) {'singerid': id, 'userid': id + 1},
        ],
      };
    }
    return ResponseBody.fromString(
      jsonEncode({'status': 1, 'error_code': 0, 'data': data}),
      200,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Adapter adapter;
  late HttpClientAdapter previous;
  late PlaylistCollectionNotifier notifier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    installFakeSecureStorage();
    KugouApiClient.markServerReady();
    final client = KugouApiClient();
    previous = client.dio.httpClientAdapter;
    adapter = _Adapter();
    client.dio.httpClientAdapter = adapter;
    notifier = PlaylistCollectionNotifier();
  });

  tearDown(() {
    KugouApiClient().dio.httpClientAdapter = previous;
    uninstallFakeSecureStorage();
  });

  Future<void> frames(WidgetTester tester, [int count = 40]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> open(WidgetTester tester, {bool initial = false}) async {
    await KugouApiClient().setLoginCookies('test-token', '10086');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: notifier),
          ChangeNotifierProvider(create: (_) => BlacklistProvider()),
          ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ChangeNotifierProvider(create: (_) => DeviceProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => TabConfigProvider()),
          ChangeNotifierProvider<PlayerProvider>(
            create: (_) => PlayerProvider(),
          ),
          ChangeNotifierProvider<KugouProvider>(
            create: (_) => KugouProvider(registerDeviceOnStart: false),
          ),
          ChangeNotifierProvider(create: (_) => FavoritesProvider(syncOnStart: false)),
          ChangeNotifierProvider(create: (_) => LocalFavoritesProvider()),
        ],
        child: MaterialApp(
          home: ArtistDetailPage(
            artistId: '3520',
            artistName: '测试歌手',
            initialIsFollowed: initial,
          ),
        ),
      ),
    );
    await frames(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('已关注的歌手从无初始状态的入口进来也显示已关注', (tester) async {
    adapter.followed = [1, 3520];
    await open(tester);
    expect(find.byTooltip('取消关注'), findsOneWidget);
    await close(tester);
  });

  testWidgets('入口带来的已关注状态过期时，按关注列表改成未关注', (tester) async {
    adapter.followed = [1];
    await open(tester, initial: true);
    expect(find.byTooltip('关注歌手'), findsOneWidget);
    await close(tester);
  });

  testWidgets('状态查完前点关注：已关注则不重复发请求', (tester) async {
    adapter
      ..followed = [3520]
      ..followListGate = Completer<void>();
    await open(tester);
    await tester.tap(find.byTooltip('关注歌手'));
    await frames(tester, 5);
    adapter.followListGate!.complete();
    await frames(tester);
    expect(find.byTooltip('取消关注'), findsOneWidget);
    expect(adapter.paths, isNot(contains('/artist/follow')));
    expect(adapter.paths, isNot(contains('/artist/unfollow')));
    await close(tester);
  });

  testWidgets('关注成功后更新按钮并通知收藏页', (tester) async {
    adapter.followed = [1];
    await open(tester);
    await tester.tap(find.byTooltip('关注歌手'));
    await frames(tester);
    expect(adapter.paths, contains('/artist/follow'));
    expect(find.byTooltip('取消关注'), findsOneWidget);
    expect(notifier.version, 1);
    await close(tester);
  });
}
