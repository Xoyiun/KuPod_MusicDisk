import 'dart:convert';
import 'dart:io';

// 页面用 material_ui 的 Scaffold/AppBar（其本地化检查认自家类型），测试宿主
// 必须同样用 material_ui 的 MaterialApp（不 import flutter/material）。
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/share/share_card_visuals.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report_page.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_page.dart';
import 'package:kupod_musicdisk/providers/listen_stats_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';

import '../../test_helpers/fake_secure_storage.dart';
import '../../test_helpers/rewind_fixtures.dart';

KugouRankedSong _ranked(String title, String artist, String album, int? plays) =>
    KugouRankedSong(
      song: Song(
        id: title,
        title: title,
        artist: artist,
        album: album,
        duration: const Duration(minutes: 3),
      ),
      playCount: plays,
    );

/// 固定的时光机排行；[failing] 模拟联网失败、只剩上次的缓存。
class _Stats extends ListenStatsProvider {
  _Stats({this.failing = false, this.cached = true});

  final bool failing;
  final bool cached;
  final calls = <(int, bool)>[];
  final _loaded = <int>{};

  @override
  Future<void> loadRanking(int type, {bool force = false}) async {
    calls.add((type, force));
    if (force ? !failing : cached) _loaded.add(type);
  }

  @override
  bool isRankingLoaded(int type) => _loaded.contains(type);

  @override
  String? rankingDataDate(int type) => '2026-12-28';

  @override
  List<KugouRankedSong> rankingSongs(int type) => [
    _ranked(type == 0 ? '七天歌' : '永久歌', '甲、乙', '专辑', 5),
    _ranked('第二首', '乙', '专辑二', 3),
    _ranked('第三首', '丙', '', null),
  ];
}

/// 回顾选单与故事页 widget 测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    installFakeSecureStorage();
  });
  tearDown(uninstallFakeSecureStorage);

  Widget page(ListeningRewindLoader load) => ListeningRewindPage(
    load: load,
    artworkResolver: offlineArtworkResolver(),
  );

  /// 等页面加载完成（真实 sqflite ffi 异步链路，用 runAsync 让事件循环回流）。
  Future<void> pumpUntil(
    WidgetTester tester,
    Finder finder, {
    int maxLoops = 60,
    bool expectAbsent = false,
  }) async {
    var loops = 0;
    while (loops < maxLoops) {
      final hit = finder.evaluate().isNotEmpty;
      if (hit != expectAbsent) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      loops++;
    }
    fail('等待超时：${expectAbsent ? "应消失" : "未出现"} $finder');
  }

  Future<void> pumpPage(
    WidgetTester tester, [
    ListeningRewindLoader? load,
  ]) async {
    await tester.pumpWidget(
      MaterialApp(home: page(load ?? () async => yearRewind())),
    );
    await tester.pump();
  }

  Future<void> pumpIntro(WidgetTester tester) => pumpUntil(
    tester,
    find.byKey(const ValueKey<String>('rewind_slide_intro')),
  );

  /// 键盘翻页后推完 320ms 翻页动画。
  Future<void> pressArrow(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  int storyCount(WidgetTester tester) {
    final pageView = tester.widget<PageView>(find.byType(PageView));
    return pageView.childrenDelegate.estimatedChildCount ?? -1;
  }

  double? currentPage(WidgetTester tester) {
    final pageView = tester.widget<PageView>(find.byType(PageView));
    return pageView.controller?.page;
  }

  Future<void> scrollWheel(
    WidgetTester tester,
    double dy, {
    Duration settle = const Duration(milliseconds: 450),
  }) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(PageView)));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pump();
    await tester.pump(settle);
  }

  /// 打开选单；[reportDir] 里已有存档，任何联网都算失败。
  Future<void> openSheet(
    WidgetTester tester, {
    required Directory reportDir,
    ListenStatsProvider? stats,
    String? account = '7',
    bool official = true,
  }) async {
    final provider = stats ?? _Stats();
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ListenStatsProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showListeningRewind(
                  context,
                  yearReports: KugouYearReportStore(
                    directory: () async => reportDir,
                    account: () async => account,
                    fetcher: (_) => throw StateError('已有存档，不应联网'),
                  ),
                  artworkResolver: offlineArtworkResolver(),
                  officialPages: official,
                ),
                child: const Text('打开回顾'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开回顾'));
    await tester.pump();
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey<String>(name));

  late Directory reportDir;
  Future<void> createReportDir(WidgetTester tester) => tester.runAsync(() async {
    reportDir = await Directory.systemTemp.createTemp('rewind_reports');
    await File('${reportDir.path}/7_2026.json').writeAsString(
      jsonEncode({'year_data': yearReportData()}),
    );
    addTearDown(() => reportDir.delete(recursive: true));
  });

  testWidgets('年度报告：标示来源，内容齐全时共 12 页', (tester) async {
    await pumpPage(tester);
    await pumpIntro(tester);
    expect(storyCount(tester), 12);
    expect(find.text('你的 2026 音乐年鉴'), findsOneWidget);
    expect(find.text('数据来自酷狗概念版年度报告'), findsOneWidget);
    expect(find.text('分享'), findsNothing);

    await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('你收听了'), findsOneWidget);
    expect(find.text('分钟'), findsOneWidget);
    expect(find.text('321 首曲目 · 200 天活跃'), findsOneWidget);
    await unmount(tester);
  });

  test('时光机转换：保留名次，艺人与专辑按次数加总', () {
    final rewind = listeningRewindFromRanking(
      _Stats().rankingSongs(0),
      label: '最近七天',
    );
    expect(rewind.plays, 8);
    expect(rewind.tracks.map((t) => (t.track.title, t.plays)), [
      ('七天歌', 5),
      ('第二首', 3),
      ('第三首', 0),
    ]);
    expect(rewind.topArtists.map((e) => (e.key, e.value)), [
      ('乙', 8),
      ('甲', 5),
      ('丙', 0),
    ]);
    expect(rewind.topAlbums.map((a) => a.album), ['专辑', '专辑二']);
    expect(
      listeningRewindFromRanking(const [], label: '最近七天').isEmpty,
      isTrue,
    );
  });

  testWidgets('选单：酷播音碟有七天、永久与年份，右上角切到官方', (tester) async {
    // 窄屏也要放得下标题与切换按钮。
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await createReportDir(tester);
    await openSheet(tester, reportDir: reportDir);
    expect(tester.takeException(), isNull);
    for (final name in [
      'rewind_week',
      'rewind_all_time',
      'rewind_year_2026',
      'rewind_year_2025',
    ]) {
      expect(key(name).hitTestable(), findsOneWidget);
    }
    expect(key('kugou_report_2026').hitTestable(), findsNothing);

    expect(find.text('酷播音碟').hitTestable(), findsWidgets);
    // 标题要留在一行里，不能被按钮挤成两行。
    final title = tester.renderObject<RenderParagraph>(find.text('收听回顾'));
    expect(
      title.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 4),
      ).map((box) => box.top).toSet(),
      hasLength(1),
    );
    final toggle = find.text('官方').hitTestable();
    final before = tester.getCenter(toggle.first);
    expect(before.dx, greaterThan(160));
    await tester.tap(toggle.first);
    await tester.pumpAndSettle();
    expect(key('kugou_report_2026').hitTestable(), findsOneWidget);
    expect(key('kugou_report_2025').hitTestable(), findsOneWidget);
    expect(key('rewind_week').hitTestable(), findsNothing);
    // 切换后按钮不能跳走。
    expect(
      tester.getCenter(find.text('官方').hitTestable().first).dy,
      closeTo(before.dy, 1),
    );
    await unmount(tester);
  });

  testWidgets('不支持原版页面的平台不显示切换', (tester) async {
    await createReportDir(tester);
    await openSheet(tester, reportDir: reportDir, official: false);
    expect(find.text('官方'), findsNothing);
    expect(key('rewind_year_2026'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('未登录时提示登录，不打开选单', (tester) async {
    await createReportDir(tester);
    await openSheet(tester, reportDir: reportDir, account: null);
    expect(key('rewind_week'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await unmount(tester);
  });

  for (final (name, type, label, song) in [
    ('rewind_week', 0, '最近七天', '七天歌'),
    ('rewind_all_time', 1, '永久累计', '永久歌'),
  ]) {
    testWidgets('$label 读取时光机最新排行', (tester) async {
      final stats = _Stats();
      await createReportDir(tester);
      await openSheet(tester, reportDir: reportDir, stats: stats);
      await tester.tap(key(name));
      await tester.pump();
      await pumpIntro(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(stats.calls, [(type, true)]);
      expect(find.text('你的$label'), findsOneWidget);
      expect(find.text('更新于 2026-12-28'), findsOneWidget);
      // 封面、次数、第一歌手、歌手榜、第一首、歌曲榜、专辑、末页
      expect(storyCount(tester), 8);
      for (var i = 0; i < 4; i++) {
        await pressArrow(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(find.text(song), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }

  testWidgets('时光机联网失败时用上次缓存，没有缓存则提示', (tester) async {
    await createReportDir(tester);
    final stats = _Stats(failing: true);
    await openSheet(tester, reportDir: reportDir, stats: stats);
    await tester.tap(key('rewind_week'));
    await tester.pump();
    await pumpIntro(tester);
    expect(stats.calls, [(0, true), (0, false)]);
    await unmount(tester);

    await openSheet(
      tester,
      reportDir: reportDir,
      stats: _Stats(failing: true, cached: false),
    );
    await tester.tap(key('rewind_week'));
    await tester.pump();
    await pumpUntil(tester, find.text('暂时读取不到酷狗的回顾数据'));
    await unmount(tester);
  });

  testWidgets('年份打开酷播音碟年报', (tester) async {
    await createReportDir(tester);
    await openSheet(tester, reportDir: reportDir);
    await tester.tap(key('rewind_year_2026'));
    await tester.pump();
    await pumpUntil(tester, find.text('你的 2026 音乐年鉴'));
    await unmount(tester);
  });

  testWidgets('官方年份打开酷狗原版年报', (tester) async {
    await createReportDir(tester);
    File('${reportDir.path}/7_2026/downloaded')
      ..createSync(recursive: true)
      ..writeAsStringSync('0');
    File('${reportDir.path}/7_2025/percent')
      ..createSync(recursive: true)
      ..writeAsStringSync('35');
    final channel = SystemChannels.platform_views;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'create' ? 1 : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await openSheet(tester, reportDir: reportDir);
    await tester.tap(find.text('官方').hitTestable().first);
    await tester.pumpAndSettle();
    // 存齐的不再询问，其余显示百分比，下载中跟着更新。
    expect(find.text('原版页面，已下载，可离线重看'), findsOneWidget);
    expect(find.text('原版页面，已下载 35%'), findsOneWidget);
    for (final (done, percent) in [(0, 0), (30, 30), (60, 60)]) {
      await messenger.handlePlatformMessage(
        'com.kupod.musicdisk/year_report_download',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('progress', {
            'archivePath': '${reportDir.path}/7_2025',
            'done': done,
            'total': 100,
          }),
        ),
        (_) {},
      );
      await tester.pump();
      expect(find.text('原版页面，已下载 $percent%'), findsOneWidget);
    }
    await tester.tap(key('kugou_report_2026'));
    await tester.pump();
    final page = find.byType(KugouYearReportPage);
    await pumpUntil(tester, page);
    final report = tester.widget<KugouYearReportPage>(page).report;
    expect(report.year, 2026);
    expect(report.account, '7');
    expect(report.dataPath, endsWith('7_2026.json'));
    expect(report.archivePath, endsWith('7_2026'));
    await unmount(tester);
  });

  testWidgets('读取失败与没有歌曲各有提示', (tester) async {
    await pumpPage(tester, () async => throw StateError('offline'));
    await pumpUntil(tester, find.text('暂时读取不到酷狗的回顾数据'));
    await unmount(tester);
    await pumpPage(
      tester,
      () async => listeningRewindFromRanking(const [], label: '最近七天'),
    );
    await pumpUntil(tester, find.text('这段时间还没有收听记录'));
    expect(find.byType(PageView), findsNothing);
    await unmount(tester);
  });

  testWidgets('键盘左右键翻页，左边界不回绕', (tester) async {
    await pumpPage(tester);
    await pumpIntro(tester);

    await pressArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(currentPage(tester), closeTo(0, 0.001));
    expect(find.text('你的 2026 音乐年鉴'), findsOneWidget);

    await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    expect(currentPage(tester), closeTo(1, 0.001));
    expect(find.text('你收听了'), findsOneWidget);

    await pressArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(currentPage(tester), closeTo(0, 0.001));

    await unmount(tester);
  });

  testWidgets('末页显示分享按钮，弹出汇总卡与当前页分享弹层', (tester) async {
    await pumpPage(tester);
    await pumpIntro(tester);

    for (var i = 0; i < 11; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    }
    // 等末页分享按钮的错峰入场动画走完（delay 360ms + 420ms）。
    await tester.pump(const Duration(milliseconds: 900));
    expect(currentPage(tester), closeTo(11, 0.001));
    expect(find.text('这就是你的 2026'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('rewind_share')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('rewind_share')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('分享汇总卡片'), findsOneWidget);
    expect(find.text('分享此页'), findsOneWidget);
    expect(find.byType(ShareCardAppIcon), findsOneWidget);
    expect(find.byType(ShareCardShapes), findsOneWidget);

    // 关闭弹层，避免留下路由动画定时器
    Navigator.of(tester.element(find.text('分享汇总卡片'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await unmount(tester);
  });

  group('鼠标滚轮翻页（Windows 桌面）', () {
    testWidgets('滚轮向下翻到下一页，向上翻回封面', (tester) async {
        await pumpPage(tester);
      await pumpIntro(tester);

      await scrollWheel(tester, 100);
      expect(currentPage(tester), closeTo(1, 0.001));
      expect(find.text('你收听了'), findsOneWidget);

      await scrollWheel(tester, -100);
      expect(currentPage(tester), closeTo(0, 0.001));

      await unmount(tester);
    });

    testWidgets('封面页再向上滚：边界夹住不越界', (tester) async {
        await pumpPage(tester);
      await pumpIntro(tester);

      await scrollWheel(tester, -100);
      expect(currentPage(tester), closeTo(0, 0.001));

      await unmount(tester);
    });
  });

  testWidgets('自动推进到下一页；减弱动效时关闭自动推进', (tester) async {
    await pumpPage(tester);
    await pumpIntro(tester);

    // 自动推进：6 秒周期 + 320ms 翻页动画
    await tester.pump(const Duration(milliseconds: 6100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(currentPage(tester), closeTo(1, 0.001));
    expect(find.text('你收听了'), findsOneWidget);

    await unmount(tester);

    // 减弱动效：不自动推进
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: page(() async => yearRewind()),
      ),
    );
    await tester.pump();
    await pumpIntro(tester);
    await tester.pump(const Duration(seconds: 8));
    expect(currentPage(tester), closeTo(0, 0.001));
    expect(find.text('你的 2026 音乐年鉴'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('横屏 869x400（含状态栏/导航栏内边距）逐页无裁断，末页可分享', (tester) async {
    tester.view.physicalSize = const Size(869, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.only(top: 32, bottom: 16),
            viewPadding: const EdgeInsets.only(top: 32, bottom: 16),
          ),
          child: child!,
        ),
        home: page(() async => yearRewind()),
      ),
    );
    await tester.pump();
    await pumpIntro(tester);
    expect(tester.takeException(), isNull);

    // 单页内容都应在首屏内完整显示，不需要纵向滚动才能看到被底边切掉的文字。
    void expectNoClippedSlide() {
      final overflowing = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .where((state) {
            final position = state.position;
            return position.axis == Axis.vertical &&
                position.maxScrollExtent > 0.5 &&
                position.maxScrollExtent < 1000;
          })
          .map((state) => state.position.maxScrollExtent)
          .toList();
      expect(overflowing, isEmpty, reason: '幻灯片内容超出视口：$overflowing');
    }

    expectNoClippedSlide();
    for (var i = 0; i < 11; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
      expect(tester.takeException(), isNull);
      expectNoClippedSlide();
    }
    await tester.pump(const Duration(milliseconds: 900));
    expect(currentPage(tester), closeTo(11, 0.001));
    expect(
      find.byKey(const ValueKey<String>('rewind_share')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });
}
