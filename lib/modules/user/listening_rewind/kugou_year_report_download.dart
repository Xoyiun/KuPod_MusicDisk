/// 酷狗年报素材的下载：询问、进度与前后台选择。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../widgets/glass/glass_sheet.dart';
import 'kugou_year_report.dart';

/// 一份年报的下载进度；[total] 会随着读到更多脚本而增加。
@immutable
class KugouYearReportProgress {
  const KugouYearReportProgress({
    this.done = 0,
    this.total = 0,
    this.finished = false,
    this.failed = 0,
  });

  final int done;
  final int total;
  final bool finished;

  /// 没下载成功的数量；连网页都取不到时为 null。
  final int? failed;

  int get percent {
    if (finished && failed == 0) return 100;
    return total == 0 ? 0 : (done * 100 ~/ total).clamp(0, 99);
  }
}

/// 原生下载器的入口。下载不属于任何页面，关掉年报也会继续。
class KugouYearReportDownloader {
  KugouYearReportDownloader._() {
    _channel.setMethodCallHandler((call) async {
      final values = call.arguments as Map;
      final path = values['archivePath'] as String;
      final progress = _progressOf(path);
      switch (call.method) {
        case 'progress':
          progress.value = KugouYearReportProgress(
            done: values['done'] as int,
            total: values['total'] as int,
          );
        case 'finished':
          _running.remove(path);
          progress.value = KugouYearReportProgress(
            done: progress.value.done,
            total: progress.value.total,
            finished: true,
            failed: values['failed'] as int?,
          );
      }
    });
  }

  static final KugouYearReportDownloader instance =
      KugouYearReportDownloader._();
  static const _channel = MethodChannel(
    'com.kupod.musicdisk/year_report_download',
  );

  final _progress = <String, ValueNotifier<KugouYearReportProgress>>{};
  final _running = <String>{};

  /// 已经选过下载、还没下载完。
  bool isRunning(KugouYearReportDocument report) =>
      _running.contains(report.archivePath);

  ValueNotifier<KugouYearReportProgress> _progressOf(String archivePath) =>
      _progress[archivePath] ??= ValueNotifier(const KugouYearReportProgress());

  ValueListenable<KugouYearReportProgress> progressOf(
    KugouYearReportDocument report,
  ) => _progressOf(report.archivePath);

  /// 开始或继续下载；已在下载时沿用原来的。
  Future<void> start(KugouYearReportDocument report) async {
    final progress = _progressOf(report.archivePath);
    if (progress.value.finished) {
      progress.value = const KugouYearReportProgress();
    }
    _running.add(report.archivePath);
    await _channel.invokeMethod<void>('start', {
      'url': report.url,
      'dataPath': report.dataPath,
      'archivePath': report.archivePath,
    });
  }

  Future<void> stop(KugouYearReportDocument report) async {
    _running.remove(report.archivePath);
    await _channel.invokeMethod<void>('stop', {
      'archivePath': report.archivePath,
    });
    _progressOf(report.archivePath).value = const KugouYearReportProgress();
  }
}

/// 第一次打开时先要求下载；返回 true 表示现在可以打开年报。
Future<bool> ensureKugouYearReportDownloaded(
  BuildContext context,
  KugouYearReportDocument report,
) async {
  if (report.isDownloaded ||
      KugouYearReportDownloader.instance.isRunning(report)) {
    return true;
  }
  final open = await showGlassM3EModalSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => KugouYearReportDownloadSheet(report: report),
  );
  return open ?? false;
}

/// 下载面板：选「前台」留在这里看进度，选「后台」直接打开、边看边下载。
class KugouYearReportDownloadSheet extends StatefulWidget {
  const KugouYearReportDownloadSheet({super.key, required this.report});

  final KugouYearReportDocument report;

  @override
  State<KugouYearReportDownloadSheet> createState() =>
      _KugouYearReportDownloadSheetState();
}

class _KugouYearReportDownloadSheetState
    extends State<KugouYearReportDownloadSheet> {
  final _downloader = KugouYearReportDownloader.instance;
  late final _progress = _downloader.progressOf(widget.report);

  /// 正在前台下载；离开面板而没有打开年报就停止。
  bool _foreground = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _progress.addListener(_onProgress);
  }

  @override
  void dispose() {
    _progress.removeListener(_onProgress);
    if (_foreground && !_opening) unawaited(_downloader.stop(widget.report));
    super.dispose();
  }

  void _onProgress() {
    if (!_foreground) return;
    final progress = _progress.value;
    if (progress.finished && progress.failed == 0) return _open();
    setState(() {});
  }

  void _open() {
    if (_opening) return;
    _opening = true;
    Navigator.of(context).pop(true);
  }

  void _downloadHere() {
    setState(() => _foreground = true);
    unawaited(_downloader.start(widget.report));
  }

  void _downloadBehind() {
    unawaited(_downloader.start(widget.report));
    _open();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '下载 ${widget.report.year} 年度报告',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ..._foreground
                ? _buildProgress(theme)
                : [
                    Text(
                      '下载完成后，活动下线或没有网络也能重看和保存图片。'
                      '素材较多，建议使用 Wi-Fi。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _option(
                      key: 'year_report_foreground',
                      icon: Icons.downloading,
                      title: '前台下载',
                      subtitle: '在这里看进度，下载完再打开',
                      onTap: _downloadHere,
                    ),
                    const SizedBox(height: 8),
                    _option(
                      key: 'year_report_background',
                      icon: Icons.play_circle_outline,
                      title: '后台下载',
                      subtitle: '直接打开，边看边下载',
                      onTap: _downloadBehind,
                    ),
                  ],
          ],
        ),
      ),
    );
  }

  Widget _option({
    required String key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      key: ValueKey<String>(key),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      onTap: onTap,
    ),
  );

  List<Widget> _buildProgress(ThemeData theme) {
    final KugouYearReportProgress(:done, :total, :finished, :failed) =
        _progress.value;
    final String status;
    if (!finished) {
      status = total == 0 ? '正在准备…' : '已下载 $done / $total';
    } else if (failed == null) {
      status = '下载失败，请检查网络后重试';
    } else {
      status = '有 $failed 项没有下载成功，部分画面可能缺图';
    }
    return [
      Text(
        status,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 16),
      if (!finished) ...[
        LinearProgressIndicator(value: total == 0 ? null : done / total),
        const SizedBox(height: 20),
      ],
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            key: const ValueKey<String>('year_report_cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          const SizedBox(width: 8),
          if (finished) ...[
            FilledButton.tonal(
              key: const ValueKey<String>('year_report_retry'),
              onPressed: _downloadHere,
              child: const Text('重试'),
            ),
            if (failed != null) ...[
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey<String>('year_report_open'),
                onPressed: _open,
                child: const Text('直接打开'),
              ),
            ],
          ] else
            FilledButton.tonal(
              key: const ValueKey<String>('year_report_to_background'),
              onPressed: _open,
              child: const Text('转到后台并打开'),
            ),
        ],
      ),
    ];
  }
}
