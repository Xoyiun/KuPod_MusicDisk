import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/db/listen_stats_db.dart';
import 'package:kupod_musicdisk/modules/settings/backup/app_backup.dart';
import 'package:kupod_musicdisk/modules/settings/backup/settings_backup_group.dart';
import 'package:kupod_musicdisk/modules/settings/backup/settings_backup_page.dart';
import 'package:kupod_musicdisk/modules/settings/settings_navigation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

SettingsSubpage _subpage(String title) => SettingsSubpage(
  title: title,
  icon: Icons.settings,
  builder: (_) => const SizedBox(),
);

void main() {
  testWidgets('按设置页层级列出选项，分类与子项联动', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsBackupPage.export(
          // 顺序故意与枚举不同：画面必须跟随设置页，而不是枚举。
          categories: [
            SettingsCategory(
              title: '播放',
              icon: Icons.play_arrow,
              group: SettingsGroup.playback,
              subpages: [_subpage('播放过渡'), _subpage('播放行为')],
            ),
            SettingsCategory(
              title: '外观',
              icon: Icons.palette,
              group: SettingsGroup.interface,
              subpages: [_subpage('主题与质感')],
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    List<String> titles() => [
      for (final tile in tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      ))
        (tile.title! as Text).data!,
    ];
    bool? value(String title) => tester
        .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, title))
        .value;

    // 歌单与年报排在设置前面。
    expect(titles(), [
      '酷狗歌单',
      '酷狗官方年报',
      '本机播放记录',
      '播放',
      '播放过渡',
      '播放行为',
      '外观',
      '主题与质感',
    ]);
    expect(value('播放'), isTrue);

    await tester.tap(find.text('播放过渡'));
    await tester.pump();
    expect(value('播放过渡'), isFalse);
    expect(value('播放'), isNull);
    expect(value('外观'), isTrue);

    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(value('播放过渡'), isTrue);

    await tester.tap(find.text('全不选'));
    await tester.pump();
    expect(value('播放行为'), isFalse);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('导出页列出本机的播放记录与年报', (tester) async {
    final paths = PathProviderPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('backup_page_test_');
    PathProviderPlatform.instance = _Paths(dir.path);
    await tester.runAsync(() async {
      File('${dir.path}/year_reports/1_2026.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      await ListenStatsDb.instance.insertRecord(
        title: '歌曲',
        playedMs: 1,
        playedAt: 1,
        valid: true,
      );
    });
    await tester.pumpWidget(
      const MaterialApp(home: SettingsBackupPage.export(categories: [])),
    );
    // 真实的文件与数据库读取要在 runAsync 里推进，出现结果就停。
    for (var i = 0; i < 1000 && find.text('1 条').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('回顾'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.text('2026 年'), findsOneWidget);
    expect(find.textContaining('已下载 0% · '), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.runAsync(ListenStatsDb.instance.close);
    PathProviderPlatform.instance = paths;
    dir.deleteSync(recursive: true);
  });

  testWidgets('导入页逐年列出年报，并列本机与备份的下载比例', (tester) async {
    final paths = PathProviderPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('backup_page_test_');
    PathProviderPlatform.instance = _Paths(dir.path);
    final backup = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      void put(String path, String text) => File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      for (final year in [2023, 2024, 2025, 2026]) {
        put('source/1_$year.json', '{}');
      }
      put('source/1_2026/downloaded', '0');
      put('year_reports/1_2026.json', '{}');
      put('year_reports/1_2026/percent', '40');
      // 本机较完整，以及两边都已存齐。
      put('source/1_2024/percent', '50');
      put('year_reports/1_2024.json', '{}');
      put('year_reports/1_2024/percent', '80');
      put('source/1_2023/downloaded', '0');
      put('year_reports/1_2023.json', '{}');
      put('year_reports/1_2023/downloaded', '0');
      final zip = File('${dir.path}/backup.zip');
      await AppBackup.write(
        target: zip,
        prefs: await SharedPreferences.getInstance(),
        groups: {},
        appVersion: '1',
        exportTime: DateTime(2026),
        reportsDir: Directory('${dir.path}/source'),
        reportIds: {'1_2023', '1_2024', '1_2025', '1_2026'},
      );
      return AppBackup.open(zip, staging: Directory('${dir.path}/staging'));
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsBackupPage.import(categories: const [], backup: backup),
      ),
    );
    for (var i = 0; i < 1000 && find.text('2026 年').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('本机已下载 40% · 备份已下载 100%'), findsOneWidget);
    expect(find.text('本机没有 · 备份已下载 0%'), findsOneWidget);
    bool? value(String title) {
      final tile = find.widgetWithText(CheckboxListTile, title);
      if (tile.evaluate().isNotEmpty) {
        return tester.widget<CheckboxListTile>(tile).value;
      }
      return tester
          .widget<Checkbox>(
            find.byWidgetPredicate(
              (w) => w is Checkbox && w.semanticLabel == title,
            ),
          )
          .value;
    }

    // 有一边不完整才能选，默认修补；都完整只能覆盖；本机没有就不需要选。
    Finder mode(int year) => find.byKey(ValueKey('report_mode_1_$year'));
    expect(
      find.descendant(of: mode(2026), matching: find.text('修补')),
      findsOneWidget,
    );
    expect(mode(2024), findsOneWidget);
    expect(mode(2023), findsNothing);
    expect(find.text('覆盖'), findsOneWidget);
    expect(mode(2025), findsNothing);
    // 预先勾选备份较完整的年份。
    expect(value('2026 年'), isTrue);
    expect(value('2025 年'), isTrue);
    expect(value('2024 年'), isFalse);
    expect(value('2023 年'), isFalse);
    expect(value('酷狗官方年报'), isNull);
    await tester.tap(find.text('2025 年'));
    await tester.pump();
    expect(value('2025 年'), isFalse);
    expect(value('2026 年'), isTrue);
    expect(value('酷狗官方年报'), isNull);

    // 改成覆盖会一并勾选，确认时列出会被换掉的年份。
    await tester.tap(mode(2024));
    await tester.pumpAndSettle();
    await tester.tap(find.text('覆盖').first);
    await tester.pumpAndSettle();
    expect(value('2024 年'), isTrue);
    await tester.tap(find.widgetWithText(FilledButton, '导入所选内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不会覆盖或删除现有的'), findsOneWidget);
    expect(
      find.textContaining('2024 年（本机已下载 80% · 备份已下载 50%）'),
      findsOneWidget,
    );
    expect(find.textContaining('2026 年（'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(backup.dispose);
    PathProviderPlatform.instance = paths;
    dir.deleteSync(recursive: true);
  });

  testWidgets('正在下载的年份不能导入，下载结束后恢复；导入时独占存档', (tester) async {
    const channel = MethodChannel('com.kupod.musicdisk/year_report_download');
    final messenger = tester.binding.defaultBinaryMessenger;
    final paths = PathProviderPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('backup_page_test_');
    PathProviderPlatform.instance = _Paths(dir.path);
    final archive = '${dir.path}/year_reports/1_2026';
    var active = [archive];
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'active' => active,
        'lock' => active.isEmpty,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const toast = MethodChannel('PonnamKarthik/fluttertoast');
    messenger.setMockMethodCallHandler(toast, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(toast, null));
    Future<void> setActive(List<String> value) async {
      active = value;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('active', {'archivePaths': value}),
        ),
        (_) {},
      );
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 1000 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    final backup = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      for (final path in ['source/1_2026', 'year_reports/1_2026']) {
        File('${dir.path}/$path.json')
          ..createSync(recursive: true)
          ..writeAsStringSync('{}');
      }
      File('${dir.path}/source/1_2026/web/a.type')
        ..createSync(recursive: true)
        ..writeAsStringSync('t');
      File('${dir.path}/source/1_2026/web/a').writeAsStringSync('a');
      File('${dir.path}/source/1_2026/percent').writeAsStringSync('90');
      final zip = File('${dir.path}/backup.zip');
      await AppBackup.write(
        target: zip,
        prefs: await SharedPreferences.getInstance(),
        groups: {},
        appVersion: '1',
        exportTime: DateTime(2026),
        reportsDir: Directory('${dir.path}/source'),
        reportIds: {'1_2026'},
      );
      return AppBackup.open(zip, staging: Directory('${dir.path}/staging'));
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsBackupPage.import(categories: const [], backup: backup),
      ),
    );
    await until(() => find.text('2026 年').evaluate().isNotEmpty);
    VoidCallback? submit() =>
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed;

    expect(find.text('正在下载'), findsOneWidget);
    await tester.tap(find.text('2026 年'));
    await tester.pump();
    expect(submit(), isNull);

    // 下载结束：可以选，比例也更新。
    File('$archive/percent')
      ..createSync(recursive: true)
      ..writeAsStringSync('70');
    await setActive([]);
    await until(() => find.text('正在下载').evaluate().isEmpty);
    expect(find.text('本机已下载 70% · 备份已下载 90%'), findsOneWidget);
    await tester.tap(find.text('2026 年'));
    await tester.pump();
    expect(submit(), isNotNull);

    // 确认期间又开始下载：原生端拒绝，不写入任何内容。
    Future<void> import() async {
      await tester.tap(find.widgetWithText(FilledButton, '导入所选内容'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入').last);
    }

    active = [archive];
    await import();
    await until(() => find.text('正在下载').evaluate().isNotEmpty);
    expect(File('$archive/web/a').existsSync(), isFalse);
    expect(calls, isNot(contains('unlock')));

    await setActive([]);
    await until(() => find.text('正在下载').evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(submit(), isNull);
    await tester.tap(find.text('2026 年'));
    await tester.pump();
    await import();
    await until(() => calls.contains('unlock'));
    expect(File('$archive/web/a').existsSync(), isTrue);
    expect(calls.where((c) => c == 'lock' || c == 'unlock'), [
      'lock',
      'lock',
      'unlock',
    ]);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(backup.dispose);
    PathProviderPlatform.instance = paths;
    dir.deleteSync(recursive: true);
  });

  testWidgets('还原页默认不勾选，只交出选中的组；全选代表全部', (tester) async {
    final calls = <Set<SettingsBackupGroup>?>[];
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: SettingsBackupPage.reset(
            categories: [
              SettingsCategory(
                title: '播放',
                icon: Icons.play_arrow,
                subpages: [_subpage('播放行为'), _subpage('播放过渡')],
              ),
            ],
            onReset: (groups) async => calls.add(groups),
          ),
        ),
      );
    }

    Future<void> submit() async {
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '还原所选设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('还原设置').last);
      await tester.pumpAndSettle();
    }

    await open();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(find.text('回顾'), findsNothing);
    await tester.tap(find.text('播放过渡'));
    await submit();
    await open();
    await tester.tap(find.text('全选'));
    await submit();
    expect(calls, [
      {SettingsBackupGroup.transition},
      null,
    ]);
  });
}
