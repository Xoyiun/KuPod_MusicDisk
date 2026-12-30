import 'dart:async';
import 'dart:io';

import 'package:dpad/dpad.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/build_flags.dart';
import '../../../core/layout/page_layout.dart';
import '../../../core/services/app_icon_service.dart';
import '../../../core/theme/app_dimens.dart';
import '../../../core/utils/app_toast.dart';
import '../../../data/db/listen_stats_db.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../widgets/glass/glass_dialog.dart';
import '../../../widgets/scroll_aware_app_bar.dart';
import '../../../widgets/tv_dropdown_menu.dart';
import '../../user/listening_rewind/kugou_year_report.dart';
import '../../user/listening_rewind/kugou_year_report_download.dart';
import '../settings_group_heading.dart';
import '../settings_navigation.dart';
import 'app_backup.dart';
import 'settings_backup_group.dart';

const MethodChannel _backupChannel = MethodChannel(
  'com.kupod.musicdisk/backup_picker',
);

/// 让用户选一份备份并读取；取消时返回 null。
Future<AppBackup?> pickAppBackup() async {
  final String? path;
  if (Platform.isAndroid) {
    path = await _backupChannel.invokeMethod<String>('pickBackupFile');
  } else {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '酷播音碟备份', extensions: ['zip']),
      ],
    );
    path = file?.path;
  }
  if (path == null) return null;
  final file = File(path);
  try {
    final support = await getApplicationSupportDirectory();
    return await AppBackup.open(
      file,
      staging: Directory('${support.path}/backup_import'),
    );
  } finally {
    // Android 给的是缓存里的副本，读完即可删除；桌面端是用户自己的文件。
    if (Platform.isAndroid && await file.exists()) await file.delete();
  }
}

/// 还原所选的组；null 表示全部设置。
typedef SettingsResetCallback =
    Future<void> Function(Set<SettingsBackupGroup>? groups);

/// 选择要导出、导入或还原的内容；设置按设置页的层级排列，回顾排在最后。
class SettingsBackupPage extends StatefulWidget {
  const SettingsBackupPage.export({super.key, required this.categories})
    : backup = null,
      onReset = null;

  const SettingsBackupPage.import({
    super.key,
    required this.categories,
    required AppBackup this.backup,
  }) : onReset = null;

  /// 选择要恢复默认值的设置。
  const SettingsBackupPage.reset({
    super.key,
    required this.categories,
    required SettingsResetCallback this.onReset,
  }) : backup = null;

  /// 当前平台的设置分类，决定列出哪些组与先后顺序。
  final List<SettingsCategory> categories;

  /// 要导入的备份；导出与还原时为 null。
  final AppBackup? backup;

  /// 执行还原；导出与导入时为 null。
  final SettingsResetCallback? onReset;

  @override
  State<SettingsBackupPage> createState() => _SettingsBackupPageState();
}

class _SettingsBackupPageState extends State<SettingsBackupPage> {
  late final List<(SettingsCategory, List<SettingsBackupGroup>)> _tree = [
    for (final category in widget.categories)
      if (_groupsOf(category) case final groups when groups.isNotEmpty)
        (category, groups),
  ];
  late final Set<SettingsBackupGroup> _available = {
    for (final (_, groups) in _tree) ...groups,
  };
  // 还原会丢掉现在的值，由用户主动勾选；备份则默认全选。
  late final Set<SettingsBackupGroup> _selected = {
    if (!_resetting) ..._available,
  };

  /// 可以选的播放记录数量与年报；还没读完时为 null。
  ({int records, List<YearReportArchiveInfo> reports})? _rewind;

  /// 导入时用来对照的本机年报。
  Map<String, YearReportArchiveInfo> _localReports = const {};

  /// 导入时正在下载的年报，不能同时写入同一份存档。
  final _downloader = KugouYearReportDownloader.instance;
  Set<String> _downloading = const {};
  bool _records = false;
  final Set<String> _reports = {};

  /// 选择整份覆盖的年报；其余只补上缺少的内容。
  final Set<String> _overwrite = {};
  bool _busy = false;

  bool get _importing => widget.backup != null;
  bool get _resetting => widget.onReset != null;

  List<SettingsBackupGroup> _groupsOf(SettingsCategory category) {
    final titles = ['', for (final subpage in category.subpages) subpage.title];
    return [
      for (final title in titles)
        for (final group in SettingsBackupGroup.values)
          if (group.category == category.title &&
              group.subpage == title &&
              (widget.backup?.groups.contains(group) ?? true))
            group,
    ];
  }

  @override
  void initState() {
    super.initState();
    if (!_resetting) unawaited(_loadRewind());
    if (_importing) _downloader.active.addListener(_onDownloadsChanged);
  }

  @override
  void dispose() {
    _downloader.active.removeListener(_onDownloadsChanged);
    unawaited(widget.backup?.dispose());
    super.dispose();
  }

  Future<void> _loadRewind() async {
    try {
      final reportsDir = await KugouYearReportStore.defaultDirectory();
      final backup = widget.backup;
      if (backup != null) await _downloader.refreshActive();
      final local = await AppBackup.localReports(reportsDir);
      final records =
          backup?.records?.length ??
          (backup == null ? await ListenStatsDb.instance.countAll() : 0);
      if (!mounted) return;
      setState(() {
        _localReports = {for (final report in local) report.id: report};
        _rewind = (records: records, reports: backup?.reports ?? local);
        _records = records > 0;
        if (_importing) _downloading = _activeReports(reportsDir);
        _reports.addAll([
          for (final report in _rewind!.reports)
            if (!_importing ||
                !_downloading.contains(report.id) && _worthImporting(report))
              report.id,
        ]);
      });
    } catch (error) {
      debugPrint('[Backup] 读取回顾资料失败: $error');
      showToast('读取回顾资料失败：$error', long: true);
    }
  }

  Set<String> _activeReports(Directory reportsDir) => {
    for (final id in _reportIds)
      if (_downloader.active.value.contains('${reportsDir.path}/$id')) id,
  };

  /// 有年报开始或结束下载：更新能不能选，以及本机的比例。
  Future<void> _onDownloadsChanged() async {
    final reportsDir = await KugouYearReportStore.defaultDirectory();
    final local = await AppBackup.localReports(reportsDir);
    // 还没读完时，读取流程会自己取得最新状态。
    if (!mounted || _rewind == null) return;
    setState(() {
      _localReports = {for (final report in local) report.id: report};
      _downloading = _activeReports(reportsDir);
      _reports.removeAll(_downloading);
    });
  }

  bool get _hasSelection =>
      _selected.isNotEmpty || _records || _reports.isNotEmpty;

  Iterable<String> get _reportIds =>
      _rewind?.reports.map((report) => report.id) ?? const [];

  Set<String> get _selectableReports =>
      _reportIds.where((id) => !_downloading.contains(id)).toSet();

  bool get _allSelected =>
      _selected.length == _available.length &&
      (_records || (_rewind?.records ?? 0) == 0) &&
      _reports.length == _selectableReports.length;

  void _toggleAll() {
    final select = !_allSelected;
    setState(() {
      _selected.clear();
      if (select) _selected.addAll(_available);
      _records = select && (_rewind?.records ?? 0) > 0;
      _reports.clear();
      if (select) _reports.addAll(_selectableReports);
    });
  }

  void _toggle(Iterable<SettingsBackupGroup> groups, bool select) => setState(
    () => select ? _selected.addAll(groups) : _selected.removeAll(groups),
  );

  Future<void> _submit() async {
    if (_busy || !_hasSelection) return;
    final (action, failure) = _resetting
        ? (_reset, '还原设置失败')
        : _importing
        ? (_import, '导入失败')
        : (_export, '导出失败');
    if ((_resetting || _importing) && !await _confirm()) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      debugPrint('[Backup] $failure: $error');
      showToast('$failure：$error', long: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm() async {
    final confirmed = await showGlassConfirmDialog(
      context: context,
      title: _resetting ? '还原设置' : '导入备份',
      content: _resetting
          ? '所选设置会恢复为默认值。\n'
                '保留登录状态、账号、收藏和播放记录，不删除本地文件。\n\n'
                '还原后需重启应用，设置才会全部生效。确定还原吗？'
          : [
              if (_selected.isNotEmpty) '所选设置会恢复成备份时的状态，现在的值会被取代。',
              if (_records) '播放记录会并入本机，已有的不会重复。',
              if (_reports.any((id) => !_overwrites(id)))
                '年报只补上本机缺少的内容，不会覆盖或删除现有的。',
              if (_reports.any(_overwrites)) ...[
                '以下年报会换成备份里的版本，本机现有的会删除：',
                for (final report in _rewind!.reports)
                  if (_reports.contains(report.id) && _overwrites(report.id))
                    '${_reportTitle(report)}（${_reportStatus(report)}）',
              ],
            ].join('\n'),
      confirmText: _resetting ? '还原设置' : '导入',
    );
    return confirmed == true;
  }

  Future<void> _export() async {
    final now = DateTime.now();
    final fileName =
        'KuPod_MusicDisk_backup_${DateFormat('yyyyMMdd_HHmmss').format(now)}.zip';
    final File target;
    if (Platform.isAndroid) {
      final dir = Directory('${(await getTemporaryDirectory()).path}/backup');
      // 清掉上次中断时留下的副本。
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      target = File('${dir.path}/$fileName');
    } else {
      final location = await getSaveLocation(
        suggestedName: fileName,
        acceptedTypeGroups: const [
          XTypeGroup(label: '酷播音碟备份', extensions: ['zip']),
        ],
      );
      if (location == null) return;
      target = File(location.path);
    }
    final info = await PackageInfo.fromPlatform();
    await AppBackup.write(
      target: target,
      prefs: await SharedPreferences.getInstance(),
      groups: _selected,
      appVersion: '${info.version}+${info.buildNumber}',
      exportTime: now,
      recordsDb: _records ? ListenStatsDb.instance : null,
      reportsDir: _reports.isEmpty
          ? null
          : await KugouYearReportStore.defaultDirectory(),
      reportIds: _reports,
    );
    if (Platform.isAndroid) {
      try {
        // 电视的系统存档界面常常缺失或一打开就取消，直接存到「下载」。
        // 返回空串表示已存到用户选的位置，null 表示取消。
        final saved = await _backupChannel.invokeMethod<String>(
          'saveBackupFile',
          {
            'path': target.path,
            'fileName': fileName,
            'toDownloads': isTvDevice,
          },
        );
        if (saved == null) return;
        showToast(saved.isEmpty ? '备份已保存' : '备份已保存：$saved', long: true);
      } finally {
        await target.delete();
      }
    } else {
      showToast('备份已保存：${target.path}', long: true);
    }
  }

  Future<void> _import() async {
    final backup = widget.backup!;
    final done = <String>[];
    if (_reports.isNotEmpty) {
      final reportsDir = await KugouYearReportStore.defaultDirectory();
      final ids = {..._reports};
      final overwrite = ids.where(_overwrites).toSet();
      var count = 0;
      final available = await _downloader.runExclusive(
        [for (final id in ids) '${reportsDir.path}/$id'],
        () async => count = await backup.restoreReports(
          reportsDir,
          ids,
          overwrite: overwrite,
        ),
      );
      if (!available) {
        // 还没写入任何内容，留在本页让用户重新选择。
        await _downloader.refreshActive();
        showToast('有年报正在下载，请等下载完成后再导入', long: true);
        return;
      }
      done.add(count == 0 ? '年报没有缺少的内容' : '更新 $count 份年报');
    }
    if (_records) {
      final count = await ListenStatsDb.instance.importRecords(backup.records!);
      done.add('新增播放记录 $count 条');
    }
    if (_selected.isNotEmpty) {
      await backup.restoreSettings(
        await SharedPreferences.getInstance(),
        _selected,
      );
      // 桌面图标由系统保存，只写回偏好不会改变图标。
      if (_selected.contains(SettingsBackupGroup.about) &&
          Platform.isAndroid &&
          !isTvDevice) {
        await AppIconService.instance.apply(
          await SettingsRepository().getAppIconMode(),
        );
      }
      done.add('设置（请重启应用后使用）');
    }
    showToast('已导入：${done.join('、')}', long: true);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _reset() async {
    // 全选等同还原所有设置，连当前平台没有显示的项目也一起清理。
    await widget.onReset!(_allSelected ? null : {..._selected});
    showToast('所选设置已还原，请重启应用后使用', long: true);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final (title, button) = _resetting
        ? ('还原设置', '还原所选设置')
        : _importing
        ? ('导入设置与回顾', '导入所选内容')
        : ('导出设置与回顾', '导出所选内容');
    final bottom = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          leading: glassBackLeading(context),
          title: Text(title),
          actions: [
            TextButton(
              onPressed: _busy ? null : _toggleAll,
              child: Text(_allSelected ? '全不选' : '全选'),
            ),
          ],
        ),
        body: ContentWidth(
          maxWidth: AppLayout.readableMaxWidth,
          child: Column(
            children: [
              Expanded(
                child: AbsorbPointer(
                  absorbing: _busy,
                  child: ListView(children: _buildItems()),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.md + bottom,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy || !_hasSelection
                        ? null
                        : _submit,
                    child: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(button),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildItems() {
    final items = <Widget>[];
    SettingsGroup? section;
    for (final (category, groups) in _tree) {
      if (category.group != section) {
        items.add(
          SettingsGroupHeading(category.group.label, first: section == null),
        );
        section = category.group;
      }
      final count = groups.where(_selected.contains).length;
      items.add(
        _checkRow(
          title: category.title,
          icon: category.icon,
          value: count == 0
              ? false
              : count == groups.length
              ? true
              : null,
          onChanged: () => _toggle(groups, count != groups.length),
        ),
      );
      if (!category.hasSubpages) continue;
      for (final group in groups) {
        final selected = _selected.contains(group);
        items.add(
          _checkRow(
            title: group.subpage.isEmpty ? '风格与歌词动画' : group.subpage,
            indent: true,
            value: selected,
            onChanged: () => _toggle([group], !selected),
          ),
        );
      }
    }
    if (_tree.isNotEmpty) {
      items.add(
        _note(
          _resetting
              ? '字体、背景图片、本地音乐文件夹等只存在本机的设置，会随所属分类一起还原。'
              : '不包含登录状态、令牌、字体文件、背景图片和本地音乐文件夹。',
        ),
      );
    }

    final rewind = _rewind;
    if (rewind == null || (_importing && rewind.records == 0 && rewind.reports.isEmpty)) {
      return items;
    }
    final reports = rewind.reports;
    final selectable = _selectableReports;
    items.addAll([
      SettingsGroupHeading('回顾', first: items.isEmpty),
      _checkRow(
        title: '本机播放记录',
        subtitle: rewind.records == 0 ? '没有记录' : '${rewind.records} 条',
        icon: Icons.history,
        value: _records,
        onChanged: rewind.records == 0
            ? null
            : () => setState(() => _records = !_records),
      ),
      _checkRow(
        title: '酷狗官方年报',
        subtitle: reports.isEmpty
            ? '没有存档'
            : _importing
            ? '修补只补上本机缺少的内容，覆盖会换掉本机的整份年报'
            : '含网页与看过的页面图片',
        icon: Icons.auto_stories_outlined,
        value: _reports.isEmpty
            ? false
            : _reports.length == selectable.length
            ? true
            : null,
        onChanged: selectable.isEmpty
            ? null
            : () => setState(() {
                final select = _reports.length != selectable.length;
                _reports.clear();
                if (select) _reports.addAll(selectable);
              }),
      ),
      for (final report in reports)
        _checkRow(
          title: _reportTitle(report),
          action: _downloading.contains(report.id)
              ? const Text('正在下载', textAlign: TextAlign.center)
              : _localReports.containsKey(report.id) && _importing
              ? _reportMode(report)
              : null,
          subtitle: _reportStatus(report),
          indent: true,
          value: _reports.contains(report.id),
          onChanged: _downloading.contains(report.id)
              ? null
              : () => setState(() {
                  if (!_reports.remove(report.id)) _reports.add(report.id);
                }),
        ),
      _note(
        _importing
            ? '回顾资料按酷狗账号分开保存，登录原来的账号才看得到。'
            : '回顾资料含有本机所有账号的编号、昵称与听歌记录，请勿随意转发备份文件。',
      ),
    ]);
    return items;
  }

  /// 两边都已存齐时没有可补的，只能覆盖。
  bool _bothComplete(String id) =>
      _localReports[id]?.percent == 100 &&
      _rewind!.reports.any((report) => report.id == id && report.percent == 100);

  bool _overwrites(String id) =>
      _localReports.containsKey(id) &&
      (_overwrite.contains(id) || _bothComplete(id));

  String _reportTitle(YearReportArchiveInfo report) {
    final accounts = {for (final item in _rewind!.reports) item.account};
    return accounts.length > 1
        ? '${report.year} 年 · 账号 ${report.account}'
        : '${report.year} 年';
  }

  /// 勾选框旁边的导入方式。
  Widget _reportMode(YearReportArchiveInfo report) {
    final style = Theme.of(context).textTheme.bodyMedium;
    if (_bothComplete(report.id)) {
      return Text('覆盖', textAlign: TextAlign.center, style: style);
    }
    final overwrite = _overwrite.contains(report.id);
    return TvDropdownMenu<bool>(
      key: ValueKey<String>('report_mode_${report.id}'),
      showChipAnimation: false,
      items: [
        M3EDropdownItem(label: '修补', value: false, selected: !overwrite),
        M3EDropdownItem(label: '覆盖', value: true, selected: overwrite),
      ],
      fieldStyle: M3EDropdownFieldStyle(
        hintText: '导入方式',
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        selectedTextStyle: style,
      ),
      onSelectionChanged: (selected) {
        // 再点一次当前项会回传空列表，重建后恢复原值。
        if (selected.isEmpty) return setState(() {});
        // 选单重建时也会以当前值回调，而且可能是上一次建立的回调，
        // 所以要和最新的状态比较，同值直接返回。
        final value = selected.first.value;
        if (value == _overwrite.contains(report.id)) return;
        setState(() {
          value ? _overwrite.add(report.id) : _overwrite.remove(report.id);
          _reports.add(report.id);
        });
      },
    );
  }

  /// 本机已存齐或比备份完整时不预先勾选；比例未知就无从比较，照样勾选，
  /// 反正导入只会补上缺少的内容。
  bool _worthImporting(YearReportArchiveInfo report) {
    final local = _localReports[report.id]?.percent;
    final backup = report.percent;
    return local == null ||
        (local < 100 && (backup == null || backup >= local));
  }

  /// 导入时并列本机与备份的下载比例，导出时显示本机的比例与大小。
  String _reportStatus(YearReportArchiveInfo report) {
    if (!_importing) {
      final megabytes = (report.bytes / (1024 * 1024)).toStringAsFixed(1);
      return '${report.percentText} · $megabytes MB';
    }
    final local = _localReports[report.id];
    return '本机${local == null ? '没有' : local.percentText} · 备份${report.percentText}';
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.xs,
      AppSpacing.lg,
      AppSpacing.md,
    ),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _checkRow({
    required String title,
    required bool? value,
    required VoidCallback? onChanged,
    String? subtitle,
    IconData? icon,
    bool indent = false,
    Widget? action,
  }) {
    final left = indent ? AppSpacing.lg + 40 : AppSpacing.lg;
    if (action != null) {
      // 导入方式要能单独取得遥控器焦点，不能放进整行的焦点里。
      final tile = ListTile(
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        contentPadding: EdgeInsets.only(left: left, right: AppSpacing.sm),
        dense: indent,
        enabled: onChanged != null,
        onTap: onChanged,
      );
      return Row(
        children: [
          Expanded(
            child: isTvDevice
                ? DpadFocusable(onSelect: onChanged, child: tile)
                : tile,
          ),
          SizedBox(width: 104, child: action),
          ExcludeFocus(
            excluding: isTvDevice,
            child: Checkbox(
              value: value,
              tristate: true,
              semanticLabel: title,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged == null ? null : (_) => onChanged(),
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
        ],
      );
    }
    final row = CheckboxListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      secondary: icon == null ? null : Icon(icon),
      contentPadding: EdgeInsets.only(left: left, right: AppSpacing.lg),
      dense: indent,
      tristate: true,
      value: value,
      onChanged: onChanged == null ? null : (_) => onChanged(),
    );
    if (!isTvDevice) return row;
    return DpadFocusable(onSelect: () => onChanged?.call(), child: row);
  }
}
