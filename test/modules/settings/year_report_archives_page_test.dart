import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/settings/year_report_archives_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  testWidgets('从设置入口逐年删除年报；正在下载的不能删', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('com.kupod.musicdisk/year_report_download');
    const toast = MethodChannel('PonnamKarthik/fluttertoast');
    final paths = PathProviderPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('year_report_page_');
    PathProviderPlatform.instance = _Paths(dir.path);
    final root = '${dir.path}/year_reports';
    messenger.setMockMethodCallHandler(toast, (_) async => true);
    final stopped = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'stop') {
        stopped.add((call.arguments as Map)['archivePath']);
      }
      return switch (call.method) {
        'active' => ['$root/1_2025'],
        'lock' => true,
        _ => null,
      };
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(toast, null);
      messenger.setMockMethodCallHandler(channel, null);
      PathProviderPlatform.instance = paths;
      dir.deleteSync(recursive: true);
    });
    for (final path in [
      '1_2026.json',
      '1_2026/web/a',
      '1_2026/downloaded',
      '1_2025.json',
      '1_2025/percent',
    ]) {
      File('$root/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync('0');
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 1000 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue);
    }

    bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: YearReportArchivesTile())),
    );
    await until(() => shows('2 份 · '));
    await tester.tap(find.text('酷狗官方年报'));
    await until(() => shows('正在下载 · '));
    await tester.pumpAndSettle();

    IconButton button(String title) => tester.widget<IconButton>(
      find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.byType(IconButton),
      ),
    );
    // 下载中不能删，只能停止；写完手上的素材后才恢复成删除。
    expect(button('2025 年').tooltip, '停止下载');
    await tester.tap(find.byTooltip('停止下载'));
    await tester.pumpAndSettle();
    expect(stopped, ['$root/1_2025']);
    expect(find.textContaining('正在停止 · '), findsOneWidget);
    expect(button('2025 年').onPressed, isNull);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('active', {'archivePaths': <String>[]}),
      ),
      (_) {},
    );
    await until(() => !shows('正在停止'));
    expect(button('2025 年').tooltip, '删除');
    expect(find.textContaining('已下载 100% · '), findsOneWidget);

    // 取消不删除。
    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('活动下线后将无法重新下载'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(File('$root/1_2026.json').existsSync(), isTrue);

    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await until(() => !shows('2026 年'));
    expect(File('$root/1_2026.json').existsSync(), isFalse);
    expect(Directory('$root/1_2026').existsSync(), isFalse);
    expect(File('$root/1_2025.json').existsSync(), isTrue);

    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('2025 年'))).pop();
    await until(() => shows('1 份 · '));
  });
}
