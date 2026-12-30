import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report_download.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.kupod.musicdisk/year_report_download');

void main() {
  late Directory dir;
  late KugouYearReportDocument report;
  late List<String> calls;
  bool? opened;

  setUp(() {
    // 每个用例用自己的目录：下载器按存档路径记录进度。
    dir = Directory.systemTemp.createTempSync('year_report_download');
    report = KugouYearReportDocument(
      year: 2026,
      url: 'https://activity.kugou.com/x.html',
      account: '7',
      dataPath: '${dir.path}/7_2026.json',
    );
    calls = [];
    opened = null;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> tapReport(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => opened =
                  await ensureKugouYearReportDownloaded(context, report),
              child: const Text('年报'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('年报'));
    await tester.pumpAndSettle();
  }

  Future<void> native(
    WidgetTester tester,
    String method,
    Map<String, Object?> values,
  ) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        MethodCall(method, {...values, 'archivePath': report.archivePath}),
      ),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey<String>(key)));
    await tester.pump();
  }

  testWidgets('后台：直接打开；下载中再点不会重复询问', (tester) async {
    await tapReport(tester);
    expect(opened, isNull);
    await tap(tester, 'year_report_background');
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(calls, ['start']);

    opened = null;
    await tester.tap(find.text('年报'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(calls, ['start']);
  });

  testWidgets('前台：显示进度，全部完成后自动打开', (tester) async {
    await tapReport(tester);
    await tap(tester, 'year_report_foreground');
    expect(find.text('正在准备…'), findsOneWidget);
    await native(tester, 'progress', {'done': 3, 'total': 12});
    expect(find.text('已下载 3 / 12'), findsOneWidget);
    expect(opened, isNull);
    await native(tester, 'finished', {'failed': 0});
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(calls, ['start']);
  });

  testWidgets('前台转后台：打开年报而不停止下载', (tester) async {
    await tapReport(tester);
    await tap(tester, 'year_report_foreground');
    await native(tester, 'progress', {'done': 3, 'total': 12});
    await tap(tester, 'year_report_to_background');
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(calls, ['start']);
  });

  testWidgets('前台取消或滑掉面板：停止下载，也不打开', (tester) async {
    await tapReport(tester);
    await tap(tester, 'year_report_foreground');
    await native(tester, 'progress', {'done': 3, 'total': 12});
    await tap(tester, 'year_report_cancel');
    await tester.pumpAndSettle();
    expect(opened, isFalse);
    expect(calls, ['start', 'stop']);

    // 停止后再点会重新询问。
    await tester.tap(find.text('年报'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('year_report_foreground')),
      findsOneWidget,
    );
  });

  testWidgets('在通知上暂停：面板可以继续；停止则回到选择', (tester) async {
    await tapReport(tester);
    await tap(tester, 'year_report_foreground');
    await native(tester, 'progress', {'done': 3, 'total': 12});
    await native(tester, 'paused', {});
    expect(find.text('已暂停，已下载 3 / 12'), findsOneWidget);
    await tap(tester, 'year_report_resume');
    expect(find.text('正在准备…'), findsOneWidget);
    expect(calls, ['start', 'start']);

    await native(tester, 'progress', {'done': 5, 'total': 12});
    await native(tester, 'stopped', {});
    expect(
      find.byKey(const ValueKey<String>('year_report_background')),
      findsOneWidget,
    );
    expect(KugouYearReportDownloader.instance.isRunning(report), isFalse);
    expect(opened, isNull);
  });

  testWidgets('界面重建后收到进度，视为仍在下载而不重复询问', (tester) async {
    await tester.pumpWidget(const SizedBox());
    KugouYearReportDownloader.instance;
    await native(tester, 'progress', {'done': 3, 'total': 12});
    await tapReport(tester);
    expect(opened, isTrue);
    expect(calls, isEmpty);
  });

  testWidgets('网页取不到只能重试；少数失败可以重试或直接打开', (tester) async {
    await tapReport(tester);
    await tap(tester, 'year_report_foreground');
    await native(tester, 'finished', {'failed': null});
    expect(find.text('下载失败，请检查网络后重试'), findsOneWidget);
    expect(find.text('直接打开'), findsNothing);

    await tap(tester, 'year_report_retry');
    expect(find.text('正在准备…'), findsOneWidget);
    await native(tester, 'finished', {'failed': 2});
    expect(find.text('有 2 项没有下载成功，部分画面可能缺图'), findsOneWidget);
    await tap(tester, 'year_report_open');
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(calls, ['start', 'start']);
  });

  testWidgets('已下载：不询问，直接打开', (tester) async {
    File('${report.archivePath}/downloaded').createSync(recursive: true);
    await tapReport(tester);
    expect(opened, isTrue);
    expect(calls, isEmpty);
  });
}
