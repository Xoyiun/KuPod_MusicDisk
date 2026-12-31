import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/db/listen_stats_db.dart';
import '../../user/listening_rewind/kugou_year_report.dart';
import '../../share/share_card_export.dart';
import 'playlist_backup.dart';
import 'playlist_csv.dart';
import 'settings_backup_group.dart';

/// 备份文件无法读取时的原因，可直接显示给用户。
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一份官方年报存档；[id] 是 `<账号>_<年份>`。
@immutable
class YearReportArchiveInfo {
  const YearReportArchiveInfo(this.id, {required this.percent, this.bytes = 0});

  final String id;

  /// 网页素材的下载百分比；旧版存档没有记录、无从得知时为 null。
  final int? percent;
  final int bytes;

  String get percentText => percent == null ? '比例未知' : '已下载 $percent%';

  int get year => int.parse(id.substring(id.length - 4));
  String get account =>
      Uri.decodeComponent(id.substring(0, id.length - '_0000'.length));

  /// 读取 [dir] 里的一份存档。
  ///
  /// 比例由年报下载器写在两个标记文件里：`downloaded` 是跑完一轮后没下载成功的
  /// 数量，0 代表存齐；`percent` 是已完成数量占素材总数的百分比。
  static Future<YearReportArchiveInfo> read(
    Directory dir,
    String id, {
    int bytes = 0,
  }) async {
    final failed = await _marker(dir, id, _downloadedName);
    final percent = await _marker(dir, id, _percentName);
    final hasAssets = await Directory('${dir.path}/$id/web').exists();
    return YearReportArchiveInfo(
      id,
      percent: failed == 0
          ? 100
          : percent?.clamp(0, 99) ?? (hasAssets ? null : 0),
      bytes: bytes,
    );
  }

  static Future<int?> _marker(Directory dir, String id, String name) async {
    final file = File('${dir.path}/$id/$name');
    return await file.exists() ? int.tryParse(await file.readAsString()) : null;
  }
}

const String _downloadedName = 'downloaded';
const String _percentName = 'percent';

const String _formatTag = 'kupod_backup';
const int _formatVersion = 1;
const String _manifestName = 'manifest.json';
const String _settingsName = 'settings.json';
const String _recordsName = 'play_records.json';
const String _playlistsPrefix = 'playlists/';
const String _reportsPrefix = 'year_reports/';

/// 远大于正常备份，只用来挡掉会塞满存储空间的文件。
const int _maxUnpackedBytes = 2 * 1024 * 1024 * 1024;

/// 年报存档内的文件：`<账号>_<年份>.json`，与同名文件夹的 web、pages、下载标记。
final RegExp _reportPath = RegExp(
  r'^([A-Za-z0-9%._-]+_(\d{4}))(?:\.json|/(?:downloaded|percent)|/(?:web|pages)/[A-Za-z0-9_-][A-Za-z0-9._-]*)$',
);

/// 设置、歌单与回顾的备份：一个 zip，内含清单、设置、歌单（每张一个 CSV）、播放记录与官方年报存档。
class AppBackup {
  AppBackup._({
    required this.groups,
    required this.settings,
    required this.records,
    required this.playlists,
    required this.reports,
    required this._staging,
  });

  /// 备份里包含的设置组。组内没有键，代表备份时该组都是默认值。
  final Set<SettingsBackupGroup> groups;
  final Map<String, Object> settings;

  /// 播放记录；备份时没有选择则为 null。
  final List<Map<String, Object?>>? records;

  /// 歌单，按备份时的顺序；备份时没有选择则为空。
  final List<PlaylistArchive> playlists;

  /// 官方年报存档，新的年份在前。
  final List<YearReportArchiveInfo> reports;

  /// 已解压的内容；用完要 [dispose]。
  final Directory _staging;

  /// [dir] 里的年报存档，新的年份在前。
  static Future<List<YearReportArchiveInfo>> localReports(Directory dir) async {
    final bytes = <String, int>{};
    for (final (path, file) in await _reportFiles(dir)) {
      final id = _idOf(path);
      bytes[id] = (bytes[id] ?? 0) + await file.length();
    }
    return _sorted([
      for (final MapEntry(key: id, value: size) in bytes.entries)
        await YearReportArchiveInfo.read(dir, id, bytes: size),
    ]);
  }

  /// 删除 [dir] 里的一份年报存档。
  ///
  /// 下载标记最先删，报告内容最后删：中途中断时仍会列出，且不会误报已存齐。
  static Future<void> deleteReport(Directory dir, String id) async {
    for (final entry in [
      File('${dir.path}/$id/$_downloadedName'),
      File('${dir.path}/$id/$_percentName'),
      Directory('${dir.path}/$id'),
      _replacedDir(dir, id),
      File('${dir.path}/$id.json'),
    ]) {
      if (await entry.exists()) await entry.delete(recursive: true);
    }
  }

  static List<YearReportArchiveInfo> _sorted(
    List<YearReportArchiveInfo> reports,
  ) => reports
    ..sort((a, b) {
      final byYear = b.year.compareTo(a.year);
      return byYear != 0 ? byYear : a.id.compareTo(b.id);
    });

  /// 把所选内容写进 [target]。
  static Future<void> write({
    required File target,
    required SharedPreferences prefs,
    required Set<SettingsBackupGroup> groups,
    required String appVersion,
    required DateTime exportTime,
    ListenStatsDb? recordsDb,
    List<PlaylistArchive> playlists = const [],
    Directory? reportsDir,
    Set<String> reportIds = const {},
  }) async {
    final keys = prefs
        .getKeys()
        .where((key) => groups.contains(SettingsBackupGroup.of(key)))
        .toList()
      ..sort();
    final settings = {for (final key in keys) key: prefs.get(key)};
    final records = await recordsDb?.exportRecords();
    final reports = [
      if (reportsDir != null)
        for (final (path, file) in await _reportFiles(reportsDir))
          if (reportIds.contains(_idOf(path))) (path, file.path),
    ];
    final manifest = <String, Object?>{
      'type': _formatTag,
      'version': _formatVersion,
      'appVersion': appVersion,
      'platform': Platform.operatingSystem,
      'exportedAt': exportTime.toUtc().toIso8601String(),
      'groups': [
        for (final group in SettingsBackupGroup.values)
          if (groups.contains(group)) group.name,
      ],
    };
    // 编号开头，同名歌单才不会互相覆盖。
    final csvs = [
      for (final (i, playlist) in playlists.indexed)
        (
          _playlistsPrefix +
              ShareCardExporter.safeFileName(
                '${'${i + 1}'.padLeft(3, '0')} ${playlist.name}',
                extension: 'csv',
              ),
          encodePlaylistCsv(playlist.name, playlist.songs),
        ),
    ];
    manifest['playlists'] = [
      for (final (i, playlist) in playlists.indexed)
        {'file': csvs[i].$1, ...playlist.toJson()},
    ];
    // 先写临时文件再改名，中途失败时不会留下看似完整的备份。
    final part = File('${target.path}.part');
    try {
      await _pack(
        part.path,
        manifest,
        settings,
        records,
        csvs,
        reports,
      );
      await part.rename(target.path);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  static Future<void> _pack(
    String path,
    Map<String, Object?> manifest,
    Map<String, Object?> settings,
    List<Map<String, Object?>>? records,
    List<(String, String)> playlists,
    List<(String, String)> reports,
  ) => Isolate.run(() {
    final zip = ZipFileEncoder()..create(path);
    try {
      void addJson(String name, Object? value) => zip.addArchiveFile(
        ArchiveFile.string(
          name,
          const JsonEncoder.withIndent('  ').convert(value),
        ),
      );
      addJson(_manifestName, manifest);
      addJson(_settingsName, settings);
      if (records != null) {
        zip.addArchiveFile(
          ArchiveFile.string(_recordsName, jsonEncode(records)),
        );
      }
      for (final (name, csv) in playlists) {
        zip.addArchiveFile(ArchiveFile.string(name, csv));
      }
      for (final (name, source) in reports) {
        zip.addFileSync(File(source), '$_reportsPrefix$name');
      }
    } finally {
      zip.closeSync();
    }
  });

  /// 年报存档内的完整文件；写到一半的临时文件，以及缺少报告内容的素材不算。
  static Future<List<(String, File)>> _reportFiles(Directory dir) async {
    if (!await dir.exists()) return const [];
    final files = <(String, File)>[];
    await for (final entry in dir.list(recursive: true, followLinks: false)) {
      if (entry is! File || entry.path.endsWith('.tmp')) continue;
      final path = entry.path
          .substring(dir.path.length + 1)
          .replaceAll(r'\', '/');
      if (_reportPath.hasMatch(path)) files.add((path, entry));
    }
    final complete = {
      for (final (path, _) in files)
        if (path.endsWith('.json') && !path.contains('/')) path,
    };
    return files
      ..removeWhere((file) => !complete.contains(_dataPathOf(file.$1)))
      ..sort((a, b) => a.$1.compareTo(b.$1));
  }

  static String _idOf(String path) => _reportPath.firstMatch(path)!.group(1)!;

  static String _dataPathOf(String path) => '${_idOf(path)}.json';

  /// 解压并检查 [file]，此时不改动任何现有资料。
  ///
  /// [staging] 要与年报存档在同一个磁盘分区，还原时才能直接改名搬过去。
  static Future<AppBackup> open(
    File file, {
    required Directory staging,
  }) async {
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    try {
      final content = await _unpack(file.path, staging.path);
      return AppBackup._(
        groups: {
          for (final name in content.groups)
            ?SettingsBackupGroup.values.asNameMap()[name],
        },
        settings: content.settings,
        records: content.records,
        playlists: content.playlists,
        reports: _sorted([
          for (final id in content.reports)
            await YearReportArchiveInfo.read(staging, id),
        ]),
        staging: staging,
      );
    } catch (error) {
      await staging.delete(recursive: true);
      if (error is BackupFormatException) rethrow;
      debugPrint('[Backup] 读取备份失败: $error');
      throw const BackupFormatException('文件损坏或不是酷播音碟的备份');
    }
  }

  static Future<_Content> _unpack(String path, String staging) =>
      Isolate.run(() {
        final input = InputFileStream(path);
        try {
          final archive = ZipDecoder().decodeStream(input, verify: true);
          Object? json(String name) {
            final bytes = archive.findFile(name)?.readBytes();
            return bytes == null ? null : jsonDecode(utf8.decode(bytes));
          }

          final manifest = json(_manifestName);
          if (manifest is! Map || manifest['type'] != _formatTag) {
            throw const BackupFormatException('这不是酷播音碟的备份文件');
          }
          if (manifest['version'] as int > _formatVersion) {
            throw const BackupFormatException('备份来自更新的版本，请先更新应用');
          }
          final unpacked = archive.fold<int>(0, (sum, f) => sum + f.size);
          if (unpacked > _maxUnpackedBytes) {
            throw const BackupFormatException('备份文件过大');
          }

          final reports = <String>{};
          final names = <String>{};
          for (final entry in archive) {
            if (!entry.isFile ||
                entry.isSymbolicLink ||
                !entry.name.startsWith(_reportsPrefix)) {
              continue;
            }
            // 只解压认得的路径，挡掉想写到其他位置的文件。
            final name = entry.name.substring(_reportsPrefix.length);
            final match = _reportPath.firstMatch(name);
            if (match == null) continue;
            final output = File('$staging/$name')
              ..parent.createSync(recursive: true);
            output.writeAsBytesSync(entry.readBytes()!);
            entry.clear();
            names.add(match.group(1)!);
            if (name == '${match.group(1)}.json') {
              if (jsonDecode(output.readAsStringSync()) is! Map) {
                throw const FormatException('year report');
              }
              reports.add(match.group(1)!);
            }
          }
          // 只有素材、没有报告内容的存档打不开。
          if (names.length != reports.length) {
            throw const FormatException('year report without data');
          }

          final records = json(_recordsName) as List?;
          return (
            groups: (manifest['groups'] as List).cast<String>().toList(),
            settings: _readSettings(json(_settingsName) as Map),
            records: records?.map(_readRecord).toList(),
            playlists: [
              for (final raw in manifest['playlists'] as List? ?? const [])
                PlaylistArchive.fromJson(
                  raw as Map,
                  decodePlaylistCsv(
                    archive.findFile(raw['file'] as String)!.readBytes()!,
                  ),
                ),
            ],
            reports: reports,
          );
        } finally {
          input.closeSync();
        }
      });

  static Map<String, Object> _readSettings(Map<dynamic, dynamic> raw) => {
    for (final MapEntry(:key, :value) in raw.entries)
      key as String: switch (value) {
        bool() || int() || double() || String() => value as Object,
        List() => value.cast<String>().toList(),
        _ => throw FormatException('setting $key'),
      },
  };

  static Map<String, Object?> _readRecord(Object? raw) {
    final row = raw as Map;
    return {
      'user_id': row['user_id'] as String,
      'song_id': row['song_id'] as String?,
      'mixsongid': row['mixsongid'] as String?,
      'title': row['title'] as String,
      'artist': row['artist'] as String?,
      'album': row['album'] as String?,
      'artwork_uri': row['artwork_uri'] as String?,
      'duration_ms': row['duration_ms'] as int?,
      'played_ms': row['played_ms'] as int,
      'played_at': row['played_at'] as int,
      'end_reason': row['end_reason'] as String?,
      'valid': row['valid'] as int,
    };
  }

  /// 把 [ids] 的年报放进 [reportsDir]，返回有变动的份数。
  ///
  /// 默认只补上本机缺少的内容，不覆盖也不删除；中途中断后再导入一次即可补完。
  /// 列在 [overwrite] 里的则整份换成备份的版本。
  Future<int> restoreReports(
    Directory reportsDir,
    Set<String> ids, {
    Set<String> overwrite = const {},
  }) async {
    await reportsDir.create(recursive: true);
    var changed = 0;
    for (final report in reports) {
      final id = report.id;
      if (!ids.contains(id)) continue;
      await _recoverReplaced(reportsDir, id);
      if (overwrite.contains(id)) {
        await _replaceReport(reportsDir, id);
        changed++;
      } else if (await _mergeReport(reportsDir, id)) {
        changed++;
      }
    }
    return changed;
  }

  static Directory _replacedDir(Directory reportsDir, String id) =>
      Directory('${reportsDir.path}/$id.replaced');

  /// 上次覆盖到一半就结束时，先把移开的旧素材放回去。
  static Future<void> _recoverReplaced(Directory reportsDir, String id) async {
    final old = _replacedDir(reportsDir, id);
    if (!await old.exists()) return;
    if (await Directory('${reportsDir.path}/$id').exists()) {
      await old.delete(recursive: true);
    } else {
      await old.rename('${reportsDir.path}/$id');
    }
  }

  /// 旧素材先移开，新的就位后才删除；失败时放回原处。
  Future<void> _replaceReport(Directory reportsDir, String id) async {
    final target = Directory('${reportsDir.path}/$id');
    final old = _replacedDir(reportsDir, id);
    final staged = Directory('${_staging.path}/$id');
    if (await target.exists()) await target.rename(old.path);
    try {
      if (await staged.exists()) await staged.rename(target.path);
      await File('${_staging.path}/$id.json').rename('${target.path}.json');
    } catch (_) {
      if (await old.exists()) {
        if (await target.exists()) await target.delete(recursive: true);
        await old.rename(target.path);
      }
      rethrow;
    }
    if (await old.exists()) await old.delete(recursive: true);
  }

  /// 两边的报告内容与网页是否相同；本机没有的会由备份补上，视为相同。
  ///
  /// 需要哪些素材由这两者决定，不同时备份的下载比例不适用于本机。
  Future<bool> _sameVersion(Directory reportsDir, String id) async {
    final year = int.parse(id.substring(id.length - 4));
    final page = kugouYearReportEditions[year]?.page;
    for (final path in [
      '$id.json',
      // 原生存档以网址的 SHA-256 作为文件名。
      if (page != null) '$id/web/${sha256.convert(utf8.encode(page))}',
    ]) {
      final local = File('${reportsDir.path}/$path');
      if (!await local.exists()) continue;
      final backup = File('${_staging.path}/$path');
      if (!await backup.exists() ||
          !listEquals(await local.readAsBytes(), await backup.readAsBytes())) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _mergeReport(Directory reportsDir, String id) async {
    final from = '${_staging.path}/$id';
    final to = '${reportsDir.path}/$id';
    // 补上内容后就无从比较，先判断。
    final sameVersion = await _sameVersion(reportsDir, id);
    var added = false;
    Future<void> move(String name) async {
      await File('$from$name').rename('$to$name');
      added = true;
    }

    Future<Set<String>> names(String path) async {
      final dir = Directory(path);
      if (!await dir.exists()) return const {};
      return {
        await for (final entry in dir.list())
          if (entry is File) entry.uri.pathSegments.last,
      };
    }

    // 类型文件存在才代表素材完整，所以成对处理，并且最后才放类型文件。
    const type = '.type';
    final savedAssets = await names('$to/web');
    final assets = await names('$from/web');
    if (assets.isNotEmpty) await Directory('$to/web').create(recursive: true);
    for (final meta in assets.where((name) => name.endsWith(type))) {
      final asset = meta.substring(0, meta.length - type.length);
      if (!assets.contains(asset) ||
          savedAssets.containsAll([asset, meta])) {
        continue;
      }
      await move('/web/$asset');
      await move('/web/$meta');
    }

    // 同一页可能存成不同图片格式，按页码比对。
    String page(String name) => name.split('.').first;
    final savedPages = (await names('$to/pages')).map(page).toSet();
    final pages = await names('$from/pages');
    if (pages.isNotEmpty) await Directory('$to/pages').create(recursive: true);
    for (final name in pages) {
      if (!savedPages.contains(page(name))) await move('/pages/$name');
    }

    // 版本相同时，合并后至少和较完整的一边一样多：没下载成功的数量取小，
    // 百分比取大。版本不同就保留本机的，下次联网打开年报时会重新计算。
    for (final (name, better) in [
      (_downloadedName, (int a, int b) => a < b),
      (_percentName, (int a, int b) => a > b),
    ]) {
      final backup = await YearReportArchiveInfo._marker(_staging, id, name);
      final local = await YearReportArchiveInfo._marker(reportsDir, id, name);
      if (sameVersion &&
          backup != null &&
          (local == null || better(backup, local))) {
        await move('/$name');
      }
    }

    // 报告内容文件代表存档存在，最后才放。
    if (!await File('$to.json').exists()) await move('.json');
    return added;
  }

  /// 让 [selected] 各组回到备份时的状态：备份里没有的键恢复默认值。
  Future<void> restoreSettings(
    SharedPreferences prefs,
    Set<SettingsBackupGroup> selected,
  ) async {
    final targets = selected.intersection(groups);
    for (final key in prefs.getKeys()) {
      if (targets.contains(SettingsBackupGroup.of(key)) &&
          !settings.containsKey(key)) {
        await prefs.remove(key);
      }
    }
    for (final MapEntry(:key, :value) in settings.entries) {
      if (!targets.contains(SettingsBackupGroup.of(key))) continue;
      final saved = switch (value) {
        bool() => await prefs.setBool(key, value),
        int() => await prefs.setInt(key, value),
        double() => await prefs.setDouble(key, value),
        String() => await prefs.setString(key, value),
        _ => await prefs.setStringList(key, value as List<String>),
      };
      if (!saved) throw StateError('写入设置失败：$key');
    }
  }

  Future<void> dispose() async {
    if (await _staging.exists()) await _staging.delete(recursive: true);
  }
}

typedef _Content = ({
  List<String> groups,
  Map<String, Object> settings,
  List<Map<String, Object?>>? records,
  List<PlaylistArchive> playlists,
  Set<String> reports,
});
