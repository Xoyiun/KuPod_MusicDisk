import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/db/listen_stats_db.dart';
import 'package:kupod_musicdisk/modules/settings/backup/app_backup.dart';
import 'package:kupod_musicdisk/modules/settings/backup/settings_backup_group.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/kugou_year_report.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory reports;
  late Directory staging;
  late File zip;
  late ListenStatsDb source;
  late ListenStatsDb target;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('app_backup_test_');
    reports = Directory('${temp.path}/source_reports');
    staging = Directory('${temp.path}/staging');
    zip = File('${temp.path}/backup.zip');
    source = ListenStatsDb(dbPath: '${temp.path}/source.db');
    target = ListenStatsDb(dbPath: '${temp.path}/target.db');
  });

  tearDown(() async {
    await source.close();
    await target.close();
    temp.deleteSync(recursive: true);
  });

  File put(Directory dir, String path, String content) =>
      File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  Future<void> export(
    Set<SettingsBackupGroup> groups, {
    bool rewind = false,
  }) async => AppBackup.write(
    target: zip,
    prefs: await SharedPreferences.getInstance(),
    groups: groups,
    appVersion: '1.0.0+1',
    exportTime: DateTime(2026, 12, 30),
    recordsDb: rewind ? source : null,
    reportsDir: rewind ? reports : null,
    reportIds: {'123_2026', '123_2025'},
  );

  void writeZip(Map<String, String> files) {
    final archive = Archive();
    files.forEach((name, text) => archive.add(ArchiveFile.string(name, text)));
    zip.writeAsBytesSync(ZipEncoder().encode(archive));
  }

  String manifest({int version = 1}) => jsonEncode({
    'type': 'kupod_backup',
    'version': version,
    'groups': <String>[],
  });

  test('只还原选中的组，未选的保持不变，备份里没有的键恢复默认', () async {
    SharedPreferences.setMockInitialValues({
      'theme_mode': 'dark',
      'lyric_font_size': 40.0,
      'settings_crossfade_enabled': true,
      'settings_crossfade_seconds': 6,
      'settings_hidden_tabs': <String>['cloud'],
      'settings_mcp_token': 'secret',
      'kugou_token': 'secret',
    });
    await export(SettingsBackupGroup.values.toSet());
    final text = utf8.decode(
      ZipDecoder().decodeBytes(zip.readAsBytesSync()).findFile('settings.json')!
          .readBytes()!,
    );
    expect(text, isNot(contains('secret')));

    SharedPreferences.setMockInitialValues({
      'theme_mode': 'light',
      'use_oled_black': true,
      'settings_crossfade_seconds': 3,
      'background_image_path': 'mine.jpg',
      'kugou_token': 'mine',
    });
    final prefs = await SharedPreferences.getInstance();
    final backup = await AppBackup.open(zip, staging: staging);
    expect(backup.records, isNull);
    await backup.restoreSettings(prefs, {
      SettingsBackupGroup.theme,
      SettingsBackupGroup.lyricEffect,
      SettingsBackupGroup.home,
    });
    await backup.dispose();

    expect(prefs.getString('theme_mode'), 'dark');
    expect(prefs.containsKey('use_oled_black'), isFalse);
    // 整数值的 double 仍须是 double，否则读取时会类型错误。
    expect(prefs.getDouble('lyric_font_size'), 40.0);
    expect(prefs.getStringList('settings_hidden_tabs'), ['cloud']);
    expect(prefs.getInt('settings_crossfade_seconds'), 3);
    expect(prefs.containsKey('settings_crossfade_enabled'), isFalse);
    expect(prefs.getString('background_image_path'), 'mine.jpg');
    expect(prefs.getString('kugou_token'), 'mine');
    expect(staging.existsSync(), isFalse);
  });

  test('导出时没选的组不在备份里，导入时也不会清掉', () async {
    SharedPreferences.setMockInitialValues({
      'theme_mode': 'dark',
      'settings_crossfade_seconds': 6,
    });
    await export({SettingsBackupGroup.theme});
    final prefs = await SharedPreferences.getInstance();
    final backup = await AppBackup.open(zip, staging: staging);
    expect(backup.groups, {SettingsBackupGroup.theme});
    expect(backup.settings.keys, ['theme_mode']);
    await backup.restoreSettings(prefs, SettingsBackupGroup.values.toSet());
    expect(prefs.getInt('settings_crossfade_seconds'), 6);
    await backup.dispose();
  });

  test('播放记录并入本机，重复导入不会重复计数', () async {
    SharedPreferences.setMockInitialValues({});
    for (var i = 0; i < 3; i++) {
      await source.insertRecord(
        title: '歌曲$i',
        artist: '歌手',
        playedMs: 200000,
        playedAt: 1000 + i,
        valid: true,
      );
    }
    await target.insertRecord(
      title: '歌曲0',
      playedMs: 200000,
      playedAt: 1000,
      valid: true,
    );
    await export({}, rewind: true);
    final backup = await AppBackup.open(zip, staging: staging);
    expect(await target.importRecords(backup.records!), 2);
    expect(await target.importRecords(backup.records!), 0);
    expect(await target.countAll(), 3);
    expect((await target.exportRecords()).last, containsPair('artist', '歌手'));
    await backup.dispose();
  });

  test('年报只补上本机缺少的内容，不覆盖也不删除', () async {
    SharedPreferences.setMockInitialValues({});
    put(reports, '123_2026.json', '{"from":"backup"}');
    for (final name in ['shared', 'missing', 'half']) {
      put(reports, '123_2026/web/$name', 'backup');
      put(reports, '123_2026/web/$name.type', 'text/html\nhttps://$name');
    }
    put(reports, '123_2026/pages/01.jpg', 'backup');
    put(reports, '123_2026/pages/02.jpg', 'backup');
    put(reports, '123_2026/pages/03.jpg.tmp', 'half');
    put(reports, '123_2026/downloaded', '0');
    put(reports, '123_2026/percent', '99');
    put(reports, '123_2025.json', '{"from":"backup"}');
    put(reports, '123_2025/percent', '30');
    // 没有报告内容的素材打不开，不应带进备份。
    put(reports, '123_2024/web/abc', 'orphan');
    await export({}, rewind: true);

    final local = Directory('${temp.path}/local_reports');
    put(local, '123_2026.json', '{"from":"local"}');
    put(local, '123_2026/web/shared', 'local');
    put(local, '123_2026/web/shared.type', 'text/html\nhttps://shared');
    put(local, '123_2026/web/own', 'local');
    // 没有类型文件的素材不完整，应由备份补上。
    put(local, '123_2026/web/half', 'broken');
    put(local, '123_2026/pages/01.png', 'local');
    put(local, '123_2026/percent', '40');
    String read(String path) => File('${local.path}/$path').readAsStringSync();

    var backup = await AppBackup.open(zip, staging: staging);
    expect(
      [for (final r in backup.reports) (r.id, r.year, r.account, r.percent)],
      [('123_2026', 2026, '123', 100), ('123_2025', 2025, '123', 30)],
    );
    expect((await AppBackup.localReports(local)).single.percent, 40);
    // 没选的年份不动。
    expect(await backup.restoreReports(local, {'123_2026'}), 1);
    expect(File('${local.path}/123_2025.json').existsSync(), isFalse);
    expect(read('123_2026.json'), contains('local'));
    expect(read('123_2026/web/shared'), 'local');
    expect(read('123_2026/web/own'), 'local');
    expect(read('123_2026/web/missing'), 'backup');
    expect(read('123_2026/web/missing.type'), contains('https://missing'));
    expect(read('123_2026/web/half'), 'backup');
    expect(read('123_2026/pages/01.png'), 'local');
    expect(
      Directory('${local.path}/123_2026/pages').listSync(),
      hasLength(2),
    );
    // 两边的报告内容不同，备份的比例不适用于本机。
    expect((await AppBackup.localReports(local)).single.percent, 40);
    await backup.dispose();

    // 再导入一次没有可补的；较少的一边不会拉低本机的比例。
    put(local, '123_2025/percent', '80');
    backup = await AppBackup.open(zip, staging: staging);
    expect(
      await backup.restoreReports(local, {'123_2026', '123_2025'}),
      1,
    );
    expect(read('123_2025.json'), contains('backup'));
    expect(read('123_2025/percent'), '80');
    await backup.dispose();
  });

  test('版本相同才采用备份的比例；网页不同视为不同版本', () async {
    SharedPreferences.setMockInitialValues({});
    final page = sha256.convert(
      utf8.encode(kugouYearReportEditions[2026]!.page),
    );
    put(reports, '123_2026.json', '{"a":1}');
    put(reports, '123_2026/web/$page', '<html>');
    put(reports, '123_2026/web/$page.type', 'text/html\nurl');
    put(reports, '123_2026/downloaded', '0');
    await export({}, rewind: true);
    Future<int?> merge(String? html) async {
      final local = temp.createTempSync('local_');
      put(local, '123_2026.json', '{"a":1}');
      put(local, '123_2026/percent', '40');
      if (html != null) {
        put(local, '123_2026/web/$page', html);
        put(local, '123_2026/web/$page.type', 'text/html\nurl');
      }
      final backup = await AppBackup.open(zip, staging: staging);
      await backup.restoreReports(local, {'123_2026'});
      await backup.dispose();
      return (await AppBackup.localReports(local)).single.percent;
    }

    expect(await merge('<html>'), 100);
    expect(await merge(null), 100);
    expect(await merge('<html>old'), 40);
  });

  test('覆盖整份换成备份的版本，只影响选中的年份', () async {
    SharedPreferences.setMockInitialValues({});
    put(reports, '123_2026.json', '{"from":"backup"}');
    put(reports, '123_2026/web/new', 'backup');
    put(reports, '123_2026/percent', '30');
    put(reports, '123_2025.json', '{"from":"backup"}');
    await export({}, rewind: true);
    final local = Directory('${temp.path}/local_reports');
    for (final id in ['123_2026', '123_2025']) {
      put(local, '$id.json', '{"from":"local"}');
      put(local, '$id/web/old', 'local');
      put(local, '$id/downloaded', '0');
    }
    // 上次覆盖中断：旧素材还停在移开的位置。
    Directory('${local.path}/123_2025').renameSync(
      '${local.path}/123_2025.replaced',
    );
    final backup = await AppBackup.open(zip, staging: staging);
    await backup.restoreReports(
      local,
      {'123_2026', '123_2025'},
      overwrite: {'123_2026'},
    );
    await backup.dispose();
    expect(
      File('${local.path}/123_2026.json').readAsStringSync(),
      contains('backup'),
    );
    expect(File('${local.path}/123_2026/web/old').existsSync(), isFalse);
    expect(File('${local.path}/123_2026/web/new').existsSync(), isTrue);
    expect(
      File('${local.path}/123_2025.json').readAsStringSync(),
      contains('local'),
    );
    expect(File('${local.path}/123_2025/web/old').existsSync(), isTrue);
    expect(
      [for (final r in await AppBackup.localReports(local)) r.percent],
      [30, 100],
    );
    expect(
      local.listSync().where((f) => f.path.endsWith('.replaced')),
      isEmpty,
    );
  });

  test('下载比例：存齐才是 100，没有记录的旧存档为未知', () async {
    Future<int?> percent(Map<String, String> files) async {
      final dir = temp.createTempSync('reports_');
      put(dir, '1_2026.json', '{}');
      files.forEach((path, text) => put(dir, '1_2026/$path', text));
      return (await AppBackup.localReports(dir)).single.percent;
    }

    expect(await percent({'downloaded': '0', 'percent': '97'}), 100);
    expect(await percent({'downloaded': '3', 'percent': '100'}), 99);
    expect(await percent({'percent': '42'}), 42);
    expect(await percent({'web/a': 'a'}), isNull);
    expect(await percent({}), 0);
  });

  test('拒绝其他文件、较新的格式，且不解压到存档以外的位置', () async {
    Future<void> rejects(String message) => expectLater(
      AppBackup.open(zip, staging: staging),
      throwsA(
        isA<BackupFormatException>().having(
          (e) => e.message,
          'message',
          contains(message),
        ),
      ),
    );
    zip.writeAsStringSync('not a zip');
    await rejects('损坏');
    writeZip({'a.txt': 'a'});
    await rejects('不是酷播音碟');
    writeZip({'manifest.json': manifest(version: 2)});
    await rejects('更新');
    writeZip({
      'manifest.json': manifest(),
      'settings.json': '{}',
      'play_records.json': '[{"title":1}]',
    });
    await rejects('损坏');
    expect(staging.existsSync(), isFalse);

    writeZip({
      'manifest.json': manifest(),
      'settings.json': '{}',
      'year_reports/../../evil.json': '{}',
      'year_reports/1_2026/web/../../../evil': 'x',
      'year_reports/1_2026/web/..': 'x',
    });
    final backup = await AppBackup.open(zip, staging: staging);
    expect(backup.reports, isEmpty);
    expect(staging.listSync(), isEmpty);
    expect(
      temp.listSync(recursive: true).where((f) => f.path.contains('evil')),
      isEmpty,
    );
    await backup.dispose();
  });
}
