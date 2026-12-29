import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report_page.dart';
import 'package:material_ui/material_ui.dart';

final List<int> _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  late Directory dir;
  late KugouYearReportDocument report;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('year_report_page');
    report = KugouYearReportDocument(
      year: 2026,
      url: 'https://activity.kugou.com/x.html',
      account: '7',
      dataPath: '${dir.path}/7_2026.json',
    );
    Directory('${report.archivePath}/pages').createSync(recursive: true);
    for (final name in [
      '99-result.png',
      '03-listen_time-A.jpg',
      '01-cover.jpg',
      '02-first_song.jpg.tmp',
    ]) {
      File('${report.archivePath}/pages/$name').writeAsBytesSync(_pixel);
    }
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('页面图片按页序列出，忽略写到一半的文件', () async {
    final images = await report.pageImages();
    expect(images.map((e) => e.uri.pathSegments.last), [
      '01-cover.jpg',
      '03-listen_time-A.jpg',
      '99-result.png',
    ]);
  });

  test('页面名称：认得的给中文，不认得的不显示代号', () {
    expect(kugouYearReportImageTitle('/a/01-cover.jpg'), '封面');
    expect(kugouYearReportImageTitle('/a/03-listen_time-A.jpg'), '播放总数据');
    expect(kugouYearReportImageTitle('/a/03-listen_time-B.jpg'), '播放总数据 · B 面');
    expect(kugouYearReportImageTitle('/a/05-new_page.jpg'), isNull);
  });

  group('分享面板', () {
    late List<List<File>> shared;
    late List<String> saved;

    Future<void> pump(
      WidgetTester tester, {
      Future<void> Function(File, String)? save,
    }) async {
      shared = [];
      saved = [];
      final images = (await tester.runAsync(report.pageImages))!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KugouYearReportShareSheet(
              year: 2026,
              images: images,
              initialPath: images[1].path,
              share: (files) async => shared.add(files),
              save: save ?? (_, name) async => saved.add(name),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('预先选中当前页并可直接分享', (tester) async {
      await pump(tester);
      expect(find.text('播放总数据'), findsOneWidget);
      expect(find.text('已选 1 页，共看过 3 页'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('year_report_share')));
      await tester.pump();
      expect(shared.single.single.path, endsWith('03-listen_time-A.jpg'));
    });

    testWidgets('全选后按页序保存；取消全选只留当前页', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('year_report_select_all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('year_report_save')));
      await tester.pumpAndSettle();
      expect(saved, [
        'KuPod_2026_01-cover.jpg',
        'KuPod_2026_03-listen_time-A.jpg',
        'KuPod_2026_99-result.png',
      ]);
      await tester.tap(find.byKey(const ValueKey('year_report_select_all')));
      await tester.pump();
      expect(find.text('已选 1 页，共看过 3 页'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('同一页重截后再打开面板，预览显示新图', (tester) async {
      Future<void> write(int size, DateTime modified) async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.red, BlendMode.src);
        final image = await recorder.endRecording().toImage(size, size);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('${report.archivePath}/pages/03-listen_time-A.jpg')
          ..writeAsBytesSync(data!.buffer.asUint8List())
          ..setLastModifiedSync(modified);
      }

      Future<int?> previewWidth() async {
        final preview = find.descendant(
          of: find.byKey(const ValueKey('year_report_image_1')),
          matching: find.byType(RawImage),
        );
        ui.Image? image;
        for (var i = 0; i < 50 && image == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          image = tester.widget<RawImage>(preview).image;
        }
        return image?.width;
      }

      await tester.runAsync(() => write(10, DateTime(2026, 12, 29, 1)));
      await pump(tester);
      expect(await previewWidth(), 10);
      await tester.pumpWidget(const SizedBox());

      await tester.runAsync(() => write(20, DateTime(2026, 12, 29, 2)));
      await pump(tester);
      expect(await previewWidth(), 20);
    });

    testWidgets('一页都没选时不能分享', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('year_report_image_1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('year_report_share')));
      await tester.pump();
      expect(shared, isEmpty);
    });

    testWidgets('保存中显示进度并挡住重复点击，失败后可重试', (tester) async {
      final gate = Completer<void>();
      var calls = 0;
      await pump(
        tester,
        save: (_, _) {
          calls++;
          return gate.future;
        },
      );
      await tester.tap(find.byKey(const ValueKey('year_report_save')));
      await tester.pump();
      expect(find.text('保存中 1/1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('year_report_save')));
      expect(calls, 1);
      gate.completeError(StateError('x'));
      await tester.pump();
      await tester.pump();
      expect(find.text('保存到相册'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  test('置中区域对齐物理像素，画面不会被重新取样', () {
    for (final ratio in [1.0, 1.75, 2.0, 2.625, 3.0]) {
      for (final screen in const [
        Size(2000, 1250),
        Size(1250, 2000),
        Size(3200, 2000),
        Size(2201, 1801),
      ]) {
        final page = kugouYearReportPageSize(screen / ratio, ratio) * ratio;
        final left = (screen.width - page.width) / 2;
        expect(page.width, closeTo(page.width.roundToDouble(), 1e-6));
        expect(left, closeTo(left.roundToDouble(), 1e-6));
        expect(page.width / page.height, closeTo(9 / 16, 0.002));
      }
    }
  });

  testWidgets('比 9:16 宽的画面里网页置中成直式，旋转时不重新载入', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = tester.binding.defaultBinaryMessenger;
    var created = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') return ++created;
      if (call.method == 'resize') return call.arguments;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<Rect> show(int year, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          home: KugouYearReportPage(
            key: ValueKey(year),
            report: KugouYearReportDocument(
              year: year,
              url: report.url,
              account: report.account,
              dataPath: report.dataPath,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getRect(find.byType(AndroidView));
    }

    for (final year in [2025, 2026]) {
      created = 0;
      // 平板横放、直放：中间 9:16 的直式区域。
      for (final size in const [Size(1000, 624), Size(624, 1000)]) {
        final rect = await show(year, size);
        expect(rect.height, size.height);
        expect(rect.width, closeTo(size.height * 9 / 16, 2));
        expect(rect.center.dx, closeTo(size.width / 2, 0.01));
      }
      // 9:16 与更窄的手机照常铺满。
      for (final size in const [Size(450, 800), Size(400, 870)]) {
        expect(await show(year, size), Offset.zero & size);
      }
      expect(created, 1);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('退到后台通知网页；返回先补存当前页；存图没回应时再按一次只退一层', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = tester.binding.defaultBinaryMessenger;
    final capture = Completer<Object?>();
    final calls = <String>[];
    int? viewId;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        viewId = (call.arguments as Map)['id'] as int;
        messenger.setMockMethodCallHandler(
          MethodChannel('com.kupod.musicdisk/year_report/$viewId'),
          (call) async {
            calls.add(call.method);
            return call.method == 'capture' ? capture.future : null;
          },
        );
        return 1;
      }
      if (call.method == 'resize') {
        return {'width': 800.0, 'height': 600.0};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const Text('首页')),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(builder: (_) => const Text('回顾页')),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => KugouYearReportPage(report: report),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(viewId, isNotNull);

    // 离开前台要通知网页停声，回来再恢复。
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(calls, ['pause']);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(calls, ['pause', 'resume']);
    calls.clear();
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(calls, ['capture']);
    expect(find.byType(KugouYearReportPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    capture.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(KugouYearReportPage), findsNothing);
    expect(find.text('回顾页'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
