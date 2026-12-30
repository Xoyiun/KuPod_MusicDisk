import 'dart:async';
import 'dart:io';

import 'package:dpad/dpad.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/build_flags.dart';
import '../../core/layout/page_layout.dart';
import '../../core/services/cache/offline_cache_policy.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/utils/app_toast.dart';
import '../../widgets/glass/glass_dialog.dart';
import '../../widgets/scroll_aware_app_bar.dart';
import '../user/listening_rewind/kugou_year_report.dart';
import '../user/listening_rewind/kugou_year_report_download.dart';
import 'backup/app_backup.dart';

/// 设置页的入口，显示存档份数与占用空间；每次打开该分区都会重新读取。
class YearReportArchivesTile extends StatefulWidget {
  const YearReportArchivesTile({super.key});

  @override
  State<YearReportArchivesTile> createState() => _YearReportArchivesTileState();
}

class _YearReportArchivesTileState extends State<YearReportArchivesTile> {
  final _active = KugouYearReportDownloader.instance.active;
  String _summary = '读取中…';

  @override
  void initState() {
    super.initState();
    _active.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    _active.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    String summary;
    try {
      final reports = await AppBackup.localReports(
        await KugouYearReportStore.defaultDirectory(),
      );
      final bytes = reports.fold<int>(0, (sum, report) => sum + report.bytes);
      summary = reports.isEmpty
          ? '没有存档'
          : '${reports.length} 份 · ${formatDecimalBytes(bytes)}';
    } catch (error) {
      debugPrint('[YearReport] 读取存档失败: $error');
      summary = '读取失败';
    }
    if (mounted) setState(() => _summary = summary);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(
      Icons.auto_stories_outlined,
      color: Theme.of(context).colorScheme.primary,
    ),
    title: const Text('酷狗官方年报'),
    subtitle: Text(_summary),
    trailing: const Icon(Icons.chevron_right),
    onTap: () async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const YearReportArchivesPage()),
      );
      await _load();
    },
  );
}

/// 本机的酷狗官方年报存档，可逐年删除。
class YearReportArchivesPage extends StatefulWidget {
  const YearReportArchivesPage({super.key});

  @override
  State<YearReportArchivesPage> createState() => _YearReportArchivesPageState();
}

class _YearReportArchivesPageState extends State<YearReportArchivesPage> {
  final _downloader = KugouYearReportDownloader.instance;

  Directory? _dir;

  /// 还没读完时为 null。
  List<YearReportArchiveInfo>? _reports;
  bool _busy = false;

  /// 已按下停止、还在写完手上素材的年报。
  final Set<String> _stopping = {};

  @override
  void initState() {
    super.initState();
    _downloader.active.addListener(_load);
    unawaited(_downloader.refreshActive());
    unawaited(_load());
  }

  @override
  void dispose() {
    _downloader.active.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final dir = await KugouYearReportStore.defaultDirectory();
      final reports = await AppBackup.localReports(dir);
      if (!mounted) return;
      setState(() {
        _dir = dir;
        _reports = reports;
        _stopping.removeWhere((path) => !_downloader.active.value.contains(path));
      });
    } catch (error) {
      debugPrint('[YearReport] 读取存档失败: $error');
      showToast('读取年报失败：$error', long: true);
    }
  }

  String _pathOf(YearReportArchiveInfo report) => '${_dir!.path}/${report.id}';

  bool _isDownloading(YearReportArchiveInfo report) =>
      _downloader.active.value.contains(_pathOf(report));

  void _stop(YearReportArchiveInfo report) {
    setState(() => _stopping.add(_pathOf(report)));
    unawaited(_downloader.stop(_pathOf(report)));
  }

  String _title(YearReportArchiveInfo report) {
    final accounts = {for (final item in _reports!) item.account};
    return accounts.length > 1
        ? '${report.year} 年 · 账号 ${report.account}'
        : '${report.year} 年';
  }

  Future<void> _delete(YearReportArchiveInfo report) async {
    if (_busy) return;
    final title = _title(report);
    final confirmed = await showGlassConfirmDialog(
      context: context,
      title: '删除年报',
      content:
          '$title（${report.percentText}，${formatDecimalBytes(report.bytes)}）\n\n'
          '会删除本机的年报数据、网页素材和页面图片，不影响播放记录和已导出的备份。\n'
          '活动下线后将无法重新下载，确定删除吗？',
      confirmText: '删除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final deleted = await _downloader.runExclusive([
        _pathOf(report),
      ], () => AppBackup.deleteReport(_dir!, report.id));
      showToast(deleted ? '$title 年报已删除' : '年报正在下载，请等下载完成后再删除');
    } catch (error) {
      debugPrint('[YearReport] 删除存档失败: $error');
      showToast('删除失败：$error', long: true);
    } finally {
      await _load();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reports = _reports;
    return Scaffold(
      appBar: AppBar(
        leading: glassBackLeading(context),
        title: const Text('酷狗官方年报'),
      ),
      body: reports == null
          ? const Center(child: CircularProgressIndicator())
          : reports.isEmpty
          ? const Center(child: Text('没有年报存档'))
          : ContentWidth(
              maxWidth: AppLayout.readableMaxWidth,
              child: ListView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
                children: [for (final report in reports) _row(report)],
              ),
            ),
    );
  }

  Widget _row(YearReportArchiveInfo report) {
    final downloading = _isDownloading(report);
    final stopping = _stopping.contains(_pathOf(report));
    final VoidCallback? action = downloading
        ? (stopping ? null : () => _stop(report))
        : (_busy ? null : () => _delete(report));
    final tile = ListTile(
      leading: const Icon(Icons.auto_stories_outlined),
      title: Text(_title(report)),
      subtitle: Text(
        [
          downloading
              ? (stopping ? '正在停止' : '正在下载')
              : report.percentText,
          formatDecimalBytes(report.bytes),
        ].join(' · '),
      ),
      trailing: IconButton(
        tooltip: downloading ? '停止下载' : '删除',
        onPressed: action,
        icon: Icon(
          downloading ? Icons.stop_circle_outlined : Icons.delete_outline,
        ),
      ),
    );
    // 遥控器以整行为焦点，按确定键执行行尾的操作。
    return isTvDevice
        ? DpadFocusable(onSelect: action, child: tile)
        : tile;
  }
}
