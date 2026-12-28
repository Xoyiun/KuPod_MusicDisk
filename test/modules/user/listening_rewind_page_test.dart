import 'dart:io';

// 页面用 material_ui 的 Scaffold/AppBar（其本地化检查认自家类型），测试宿主
// 必须同样用 material_ui 的 MaterialApp（不 import flutter/material）。
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/data/db/listen_stats_db.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report_page.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_artwork.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_page.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_source.dart';
import 'package:kupod_musicdisk/modules/share/share_card_visuals.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';

import '../../test_helpers/fake_secure_storage.dart';

/// 固定返回一份酷狗年报；若页面仍去查云端补充则直接失败。
class _ReportSource extends LocalListeningRewindSource {
  _ReportSource(super.db);

  @override
  Future<ListeningRewind> read({
    required ListeningRewindPeriod period,
    int? year,
    DateTime? now,
  }) async => listeningRewindFromKugouReport({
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
      },
    },
    'year_song': {
      'a_info': {
        'play_cnt': 50,
        'song_info': {'songname': '年报歌', 'author_name': '年报歌手'},
      },
    },
  }, ListeningRewindRange.of(period, DateTime.now(), year: year))!;

  @override
  Future<List<ListeningCloudTrack>> cloudOnlyTracks(
    ListeningRewindRange range,
  ) => throw StateError('年报不需要云端补充');
}

/// 年度回顾页widget 测试。
///
/// 注入临时目录的 [ListenStatsDb]（未登录态 user_id 为空串），预置当年流水后
/// 断言参考库 Mornye 的沉浸式故事页：年度标题、条件裁剪页数、键盘/滚轮翻页、
/// 年份回落、空态、自动推进与减弱动效、入口时段弹层。
void main() {
  // 测试中禁用在线补全，避免访问本地不存在的内置服务产生挂起定时器。
  ListeningRewindArtworkResolver offlineResolver() =>
      ListeningRewindArtworkResolver(
        historyLoader: () async => const [],
        detailsFetcher: (_) async => const {},
        songCoverSearcher: (_, _) async => null,
        artistAvatarFetcher: (_) async => null,
        onlineEnabled: () => false,
      );

  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tmpDir;
  late String dbPath;
  late ListenStatsDb db;

  final now = DateTime.now();
  final year = now.year;

  /// 当年某月某日中午（本地时区毫秒），保证落在该年的月度聚合格里。
  int atMs(int month, int day) =>
      DateTime(year, month, day, 12).millisecondsSinceEpoch;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    installFakeSecureStorage();
    final client = KugouApiClient();
    await client.clearCookies();
    tmpDir = await Directory.systemTemp.createTemp('wrapped_page_test');
    dbPath = '${tmpDir.path}${Platform.pathSeparator}listen_stats.db';
    db = ListenStatsDb(dbPath: dbPath);
  });

  tearDown(() async {
    await db.close();
    uninstallFakeSecureStorage();
    try {
      await tmpDir.delete(recursive: true);
    } catch (_) {
      // 清理失败不影响测试结论
    }
  });

  /// 预置当年流水（全部有效）：
  /// - 周杰伦 5 次（晴天 3 + 稻香 2）、五月天 2 次；
  /// - 晴天 1/2 → 1/20 → 3/5、稻香 2/3 → 2/20；4/1、4/2 两天；
  /// - 总计 7 次，7 个活跃日，4 个月份；
  /// - 年度艺人周杰伦（5 天），年度歌曲晴天，年度专辑叶惠美；
  /// - 再埋一条无效记录，验证不计入统计。
  Future<void> seedCurrentYear() async {
    await db.insertRecord(
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      playedMs: 600000,
      playedAt: atMs(1, 2),
      valid: true,
    );
    await db.insertRecord(
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      playedMs: 600000,
      playedAt: atMs(1, 20),
      valid: true,
    );
    await db.insertRecord(
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      playedMs: 600000,
      playedAt: atMs(3, 5),
      valid: true,
    );
    await db.insertRecord(
      title: '稻香',
      artist: '周杰伦',
      album: '魔杰座',
      playedMs: 600000,
      playedAt: atMs(2, 3),
      valid: true,
    );
    await db.insertRecord(
      title: '稻香',
      artist: '周杰伦',
      album: '魔杰座',
      playedMs: 600000,
      playedAt: atMs(2, 20),
      valid: true,
    );
    await db.insertRecord(
      title: '突然好想你',
      artist: '五月天',
      album: '后青春期的诗',
      playedMs: 600000,
      playedAt: atMs(4, 1),
      valid: true,
    );
    await db.insertRecord(
      title: '倔强',
      artist: '五月天',
      album: '后青春期的诗',
      playedMs: 600000,
      playedAt: atMs(4, 2),
      valid: true,
    );
    await db.insertRecord(
      title: '无效歌',
      playedMs: 1000,
      playedAt: atMs(5, 1),
      valid: false,
    );
  }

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

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ListeningRewindPage(source: LocalListeningRewindSource(db), artworkResolver: offlineResolver()),
      ),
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

  testWidgets('预置当年流水：年度封面、条件裁剪 13 页', (tester) async {
    await tester.runAsync(seedCurrentYear);
    await pumpPage(tester);
    await pumpIntro(tester);
    await tester.pump();

    expect(storyCount(tester), 13);
    expect(find.text('年度回顾'), findsOneWidget);
    expect(find.text('你的 $year 音乐年鉴'), findsOneWidget);
    expect(find.text('你今年播放的一切，从第一首歌到收听最多的月份。'), findsOneWidget);
    expect(find.text('分享'), findsNothing);
    expect(currentPage(tester), closeTo(0, 0.001));

    await unmount(tester);
  });

  Future<void> pumpWithCloud(
    WidgetTester tester,
    Future<List<KugouHistoryEntry>> Function() cloudHistory,
  ) async {
    await tester.runAsync(seedCurrentYear);
    await tester.pumpWidget(
      MaterialApp(
        home: ListeningRewindPage(
          source: SyncedListeningRewindSource(db, cloudHistory: cloudHistory),
          artworkResolver: offlineResolver(),
        ),
      ),
    );
    await tester.pump();
    await pumpIntro(tester);
  }

  testWidgets('云端补充页排在末页之前并标示不计入次数', (tester) async {
    await pumpWithCloud(
      tester,
      () async => [
        KugouHistoryEntry(
          song: const Song(
            id: 'cloud',
            title: '云端歌',
            artist: '云端歌手',
            album: '',
            duration: Duration(minutes: 3),
          ),
          timestampSec: atMs(1, 1) ~/ 1000,
          playCount: 8,
        ),
      ],
    );
    expect(storyCount(tester), 14);
    for (var i = 0; i < 12; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(find.text('云端歌'), findsOneWidget);
    expect(find.text('云端歌手 · 云端累计 8 次'), findsOneWidget);
    expect(find.text('本机没有记录的 1 首，不计入播放次数'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('有酷狗年报时用年报内容并标示来源，不再补云端歌曲', (tester) async {
    await tester.runAsync(seedCurrentYear);
    await tester.pumpWidget(
      MaterialApp(
        home: ListeningRewindPage(
          source: _ReportSource(db),
          artworkResolver: offlineResolver(),
        ),
      ),
    );
    await tester.pump();
    await pumpIntro(tester);
    expect(find.text('数据来自酷狗概念版年度报告'), findsOneWidget);
    // 封面、总数、年度数据、第一歌手、年度歌曲、末页
    expect(storyCount(tester), 6);

    await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('你收听了'), findsOneWidget);
    expect(find.text('分钟'), findsOneWidget);
    expect(find.text('321 首曲目 · 200 天活跃'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(find.text('6,000 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('云端缓存读取失败时照常显示本机回顾', (tester) async {
    await pumpWithCloud(tester, () async => throw StateError('bad cache'));
    expect(storyCount(tester), 13);
    await unmount(tester);
  });

  testWidgets('键盘左右键翻页，左边界不回绕', (tester) async {
    await tester.runAsync(seedCurrentYear);
    await pumpPage(tester);
    await pumpIntro(tester);

    await pressArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(currentPage(tester), closeTo(0, 0.001));
    expect(find.text('你的 $year 音乐年鉴'), findsOneWidget);

    await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    expect(currentPage(tester), closeTo(1, 0.001));
    expect(find.text('你播放了'), findsOneWidget);

    await pressArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(currentPage(tester), closeTo(0, 0.001));

    await unmount(tester);
  });

  testWidgets('末页显示分享按钮，弹出汇总卡与当前页分享弹层', (tester) async {
    await tester.runAsync(seedCurrentYear);
    await pumpPage(tester);
    await pumpIntro(tester);

    for (var i = 0; i < 12; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
    }
    // 等末页分享按钮的错峰入场动画走完（delay 360ms + 420ms）。
    await tester.pump(const Duration(milliseconds: 900));
    expect(currentPage(tester), closeTo(12, 0.001));
    expect(find.text('这就是你的 $year'), findsOneWidget);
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

  testWidgets('无任何播放记录：整页空态', (tester) async {
    await pumpPage(tester);
    await pumpUntil(
      tester,
      find.text('此时间段收听不足。使用内置播放器播放一些音乐。'),
    );
    expect(find.byType(PageView), findsNothing);
    await unmount(tester);
  });

  testWidgets('仅往年有数据：年份回落到最近有数据的年份', (tester) async {
    final lastYear = year - 1;
    await tester.runAsync(() async {
      await db.insertRecord(
        title: '老歌',
        artist: '老艺人',
        album: '老专辑',
        playedMs: 600000,
        playedAt: DateTime(lastYear, 6, 1, 12).millisecondsSinceEpoch,
        valid: true,
      );
    });
    await pumpPage(tester);
    await pumpIntro(tester);

    expect(find.text('你的 $lastYear 音乐年鉴'), findsOneWidget);
    expect(find.text('你的 $year 音乐年鉴'), findsNothing);
    expect(storyCount(tester), 9);
    expect(find.byType(PageView), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('入口弹层可打开已保存的酷狗原版年报', (tester) async {
    late Directory reportDir;
    await tester.runAsync(() async {
      await seedCurrentYear();
      reportDir = await Directory.systemTemp.createTemp('official_report');
      await File('${reportDir.path}/7_2026.json').writeAsString(
        '{"year_data":{"a":1},"nickname":"n"}',
      );
    });
    final channel = SystemChannels.platform_views;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'create' ? 1 : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showListeningRewind(
                context,
                source: LocalListeningRewindSource(db),
                yearReports: KugouYearReportStore(
                  directory: () async => reportDir,
                  account: () async => '7',
                  fetcher: (_) => throw StateError('已有存档，不应联网'),
                ),
              ),
              child: const Text('打开回顾'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开回顾'));
    await tester.pump();
    final entry = find.byKey(const ValueKey<String>('kugou_report_2026'));
    await pumpUntil(tester, entry);
    await tester.pumpAndSettle();
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await tester.pump();
    final page = find.byType(KugouYearReportPage);
    await pumpUntil(tester, page);
    final report = tester.widget<KugouYearReportPage>(page).report;
    expect(report.year, 2026);
    expect(report.account, '7');
    expect(report.dataPath, endsWith('7_2026.json'));
    expect(report.archivePath, endsWith('7_2026'));
    await unmount(tester);
    await tester.runAsync(() => reportDir.delete(recursive: true));
  });

  testWidgets('入口弹层选择时间段与往年回顾，打开对应故事', (tester) async {
    final lastYear = year - 1;
    await tester.runAsync(() async {
      await seedCurrentYear();
      await db.insertRecord(
        title: '去年之歌',
        artist: '去年歌手',
        album: '去年专辑',
        playedMs: 600000,
        playedAt: DateTime(lastYear, 6, 1, 12).millisecondsSinceEpoch,
        valid: true,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey<String>('open_rewind_entry'),
                onPressed: () => showListeningRewind(
                  context,
                  source: LocalListeningRewindSource(db),
                  artworkResolver: offlineResolver(),
                ),
                child: const Text('打开回顾'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open_rewind_entry')));
    await tester.pump();
    await pumpUntil(tester, find.text('选择时间段'));
    await tester.pumpAndSettle();
    expect(find.text('选择时间段'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('rewind_period_weeks')),
      findsOneWidget,
    );
    expect(find.text('$year 年至今'), findsOneWidget);
    expect(find.text('往年回顾'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('rewind_year_$lastYear')),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(ValueKey<String>('rewind_year_$lastYear')),
    );
    await tester.pump();
    await tester.tap(find.byKey(ValueKey<String>('rewind_year_$lastYear')));
    await tester.pump();
    await pumpUntil(tester, find.text('你的 $lastYear 音乐年鉴'));
    expect(find.text('你的 $lastYear 音乐年鉴'), findsOneWidget);

    await unmount(tester);
  });

  group('鼠标滚轮翻页（Windows 桌面）', () {
    testWidgets('滚轮向下翻到下一页，向上翻回封面', (tester) async {
      await tester.runAsync(seedCurrentYear);
      await pumpPage(tester);
      await pumpIntro(tester);

      await scrollWheel(tester, 100);
      expect(currentPage(tester), closeTo(1, 0.001));
      expect(find.text('你播放了'), findsOneWidget);

      await scrollWheel(tester, -100);
      expect(currentPage(tester), closeTo(0, 0.001));

      await unmount(tester);
    });

    testWidgets('封面页再向上滚：边界夹住不越界', (tester) async {
      await tester.runAsync(seedCurrentYear);
      await pumpPage(tester);
      await pumpIntro(tester);

      await scrollWheel(tester, -100);
      expect(currentPage(tester), closeTo(0, 0.001));

      await unmount(tester);
    });
  });

  testWidgets('自动推进到下一页；减弱动效时关闭自动推进', (tester) async {
    await tester.runAsync(seedCurrentYear);
    await pumpPage(tester);
    await pumpIntro(tester);

    // 自动推进：6 秒周期 + 320ms 翻页动画
    await tester.pump(const Duration(milliseconds: 6100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(currentPage(tester), closeTo(1, 0.001));
    expect(find.text('你播放了'), findsOneWidget);

    await unmount(tester);

    // 减弱动效：不自动推进
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: ListeningRewindPage(source: LocalListeningRewindSource(db), artworkResolver: offlineResolver()),
      ),
    );
    await tester.pump();
    await pumpIntro(tester);
    await tester.pump(const Duration(seconds: 8));
    expect(currentPage(tester), closeTo(0, 0.001));
    expect(find.text('你的 $year 音乐年鉴'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('横屏 869x400（含状态栏/导航栏内边距）逐页无裁断，末页可分享', (tester) async {
    tester.view.physicalSize = const Size(869, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(seedCurrentYear);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.only(top: 32, bottom: 16),
            viewPadding: const EdgeInsets.only(top: 32, bottom: 16),
          ),
          child: child!,
        ),
        home: ListeningRewindPage(source: LocalListeningRewindSource(db), artworkResolver: offlineResolver()),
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
    for (var i = 0; i < 12; i++) {
      await pressArrow(tester, LogicalKeyboardKey.arrowRight);
      expect(tester.takeException(), isNull);
      expectNoClippedSlide();
    }
    await tester.pump(const Duration(milliseconds: 900));
    expect(currentPage(tester), closeTo(12, 0.001));
    expect(
      find.byKey(const ValueKey<String>('rewind_share')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });
}
