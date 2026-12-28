/// 收听回顾：参考库 Mornye 的沉浸式故事页、入口与分享。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RoundedPolygon, CornerRounding;

import '../../../core/platform_capabilities.dart';
import '../../../core/services/listen_stats_record_service.dart';
import '../../../core/services/player_frame_driver.dart';
import '../../../core/utils/app_toast.dart';
import '../../../core/utils/artwork_color_extractor.dart';
import '../../../widgets/glass/glass_sheet.dart';
import '../../../widgets/player_artwork_image.dart';
import '../../share/share_card_export.dart';
import '../../share/share_card_visuals.dart';
import 'kugou_year_report.dart';
import 'kugou_year_report_page.dart';
import 'listening_rewind.dart';
import 'listening_rewind_artwork.dart';
import 'listening_rewind_source.dart';

part 'listening_rewind_story.dart';
part 'listening_rewind_slides.dart';
part 'listening_rewind_widgets.dart';
part 'listening_rewind_share_card.dart';

class _RewindSelection {
  const _RewindSelection(this.period, this.year) : officialReport = false;

  /// 打开 [year] 的酷狗年报原版页面。
  const _RewindSelection.official(this.year)
    : period = ListeningRewindPeriod.year,
      officialReport = true;

  final ListeningRewindPeriod period;
  final int? year;
  final bool officialReport;
}

/// 区间名称：滚动窗口固定文案；自然年按当前年显示「至今」，往年显示年份。
String listeningRewindPeriodLabel(
  ListeningRewindPeriod period, {
  int? year,
  DateTime? now,
}) {
  final currentYear = (now ?? DateTime.now()).year;
  switch (period) {
    case ListeningRewindPeriod.weeks:
      return '最近 4 周';
    case ListeningRewindPeriod.quarter:
      return '最近 3 个月';
    case ListeningRewindPeriod.halfYear:
      return '最近 6 个月';
    case ListeningRewindPeriod.year:
      final y = year ?? currentYear;
      return y == currentYear ? '$y 年至今' : '$y 年';
  }
}

/// 打开入口：先选择回顾时间段/年份，再播放全屏回顾故事。
Future<void> showListeningRewind(
  BuildContext context, {
  ListeningRewindSource? source,
  DateTime? now,
  ListeningRewindArtworkResolver? artworkResolver,
  KugouYearReportStore? yearReports,
}) async {
  final nowValue = now ?? DateTime.now();
  // 原版年报依赖原生页面；注入数据来源的测试不带真实账号。
  final reports =
      yearReports ??
      (source == null && supportsInAppWebView ? KugouYearReportStore() : null);
  final reportYears = [
    for (final year in await reports?.years() ?? const <int>[])
      if (kugouYearReportEditions.containsKey(year)) year,
  ]..sort((a, b) => b.compareTo(a));
  final resolvedSource = source ?? ListeningRewindSource();
  List<int> years;
  try {
    years = await resolvedSource.availableYears();
  } catch (_) {
    years = const [];
  }
  if (!context.mounted) return;
  final currentYear = nowValue.year;
  final defaultYear = years.contains(currentYear)
      ? currentYear
      : (years.isNotEmpty ? years.first : currentYear);
  _RewindSelection? choice;
  if (years.isEmpty && reportYears.isEmpty) {
    choice = const _RewindSelection(ListeningRewindPeriod.year, null);
  } else {
    choice = await showGlassM3EModalSheet<_RewindSelection>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _RewindPeriodSheet(
        years: years,
        currentYear: currentYear,
        defaultYear: defaultYear,
        reportYears: reportYears,
      ),
    );
  }
  if (choice == null || !context.mounted) return;
  if (choice.officialReport) {
    try {
      final report = await reports!.document(choice.year!);
      if (!context.mounted) return;
      if (report == null) {
        showToast('暂时读取不到酷狗年度报告');
        return;
      }
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => KugouYearReportPage(report: report),
        ),
      );
    } catch (e) {
      debugPrint('[ListeningRewind] 打开酷狗年报失败 err=$e');
      showToast('打开酷狗年度报告失败');
    }
    return;
  }
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => ListeningRewindPage(
        source: resolvedSource,
        now: now,
        artworkResolver: artworkResolver,
        initialPeriod: choice!.period,
        initialYear: choice.year,
      ),
    ),
  );
}

/// 首次进入的时段选择弹层（参考库的「选择时间段」）。
class _RewindPeriodSheet extends StatelessWidget {
  const _RewindPeriodSheet({
    required this.years,
    required this.currentYear,
    required this.defaultYear,
    this.reportYears = const [],
  });

  final List<int> years;
  final int currentYear;
  final int defaultYear;

  /// 可打开酷狗原版年报的年份。
  final List<int> reportYears;

  static const Map<ListeningRewindPeriod, IconData> _icons = {
    ListeningRewindPeriod.weeks: Icons.today,
    ListeningRewindPeriod.quarter: Icons.date_range,
    ListeningRewindPeriod.halfYear: Icons.event_outlined,
    ListeningRewindPeriod.year: Icons.auto_awesome,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final otherYears = [
      for (final year in years)
        if (year != defaultYear) year,
    ];
    Widget group(List<Widget> children) => Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
    List<Widget> rows(List<Widget> items) => [
      for (final (index, item) in items.indexed) ...[
        if (index > 0)
          Divider(
            height: 1,
            indent: 56,
            color: colors.outlineVariant.withValues(alpha: 0.4),
          ),
        item,
      ],
    ];
    final now = DateTime(currentYear);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Text(
                '选择时间段',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            group(
              rows([
                for (final period in ListeningRewindPeriod.values)
                  ListTile(
                    key: ValueKey<String>('rewind_period_${period.name}'),
                    leading: Icon(_icons[period]),
                    title: Text(
                      listeningRewindPeriodLabel(
                        period,
                        year: period == ListeningRewindPeriod.year
                            ? defaultYear
                            : null,
                        now: now,
                      ),
                    ),
                    onTap: () => Navigator.of(context).pop(
                      _RewindSelection(
                        period,
                        period == ListeningRewindPeriod.year
                            ? defaultYear
                            : null,
                      ),
                    ),
                  ),
              ]),
            ),
            if (reportYears.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
                child: Text(
                  '官方年度报告',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              group(
                rows([
                  for (final year in reportYears)
                    ListTile(
                      key: ValueKey<String>('kugou_report_$year'),
                      leading: const Icon(Icons.album_outlined),
                      title: Text('$year 酷狗官方年度报告'),
                      subtitle: const Text('原版页面，看过一遍后可离线重看'),
                      onTap: () => Navigator.of(
                        context,
                      ).pop(_RewindSelection.official(year)),
                    ),
                ]),
              ),
            ],
            if (otherYears.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
                child: Text(
                  '往年回顾',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              group(
                rows([
                  for (final year in otherYears)
                    ListTile(
                      key: ValueKey<String>('rewind_year_$year'),
                      leading: const Icon(Icons.calendar_month_outlined),
                      title: Text(
                        listeningRewindPeriodLabel(
                          ListeningRewindPeriod.year,
                          year: year,
                          now: now,
                        ),
                      ),
                      onTap: () => Navigator.of(context).pop(
                        _RewindSelection(ListeningRewindPeriod.year, year),
                      ),
                    ),
                ]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 年度回顾/收听回顾故事页。
class ListeningRewindPage extends StatefulWidget {
  const ListeningRewindPage({
    super.key,
    this.source,
    this.now,
    this.artworkResolver,
    this.initialPeriod = ListeningRewindPeriod.year,
    this.initialYear,
  });

  /// 数据来源；缺省使用 [ListeningRewindSource.new] 的默认来源。
  final ListeningRewindSource? source;

  /// 测试注入的“当前时间”；缺省 [DateTime.now]。
  final DateTime? now;

  /// 测试注入的封面补全器；缺省从播放历史与在线歌曲详情补全。
  final ListeningRewindArtworkResolver? artworkResolver;

  /// 从入口弹层带入的时间段；默认自然年。
  final ListeningRewindPeriod initialPeriod;

  /// 指定自然年；null 时按当年有数据选当年，否则回落到最近有数据年份。
  final int? initialYear;

  @override
  State<ListeningRewindPage> createState() => _ListeningRewindPageState();
}

class _ListeningRewindPageState extends State<ListeningRewindPage> {
  late final ListeningRewindSource _source;
  late final ListeningRewindArtworkResolver _artworkResolver;
  late ListeningRewindPeriod _period;

  bool _loading = true;
  bool _error = false;
  ListeningRewind? _rewind;
  List<ListeningCloudTrack> _cloudTracks = const [];

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _source = widget.source ?? ListeningRewindSource();
    _artworkResolver =
        widget.artworkResolver ?? ListeningRewindArtworkResolver();
    _period = widget.initialPeriod;
    unawaited(
      ListenStatsRecordService.instance.syncRecordingEnabledFromPrefs(),
    );
    unawaited(_loadInitial());
  }

  Future<void> _loadInitial() async {
    try {
      final years = await _source.availableYears();
      if (!mounted) return;
      if (years.isEmpty) {
        setState(() {
          _loading = false;
          _rewind = null;
        });
        return;
      }
      int? year;
      if (_period == ListeningRewindPeriod.year) {
        final current = _now.year;
        if (widget.initialYear != null && years.contains(widget.initialYear)) {
          year = widget.initialYear;
        } else if (years.contains(current)) {
          year = current;
        } else {
          year = years.first;
        }
      }
      final rewind = await _source.read(
        period: _period,
        year: year,
        now: _now,
      );
      final cloudTracks = await _readCloudTracks(rewind);
      if (!mounted) return;
      setState(() {
        _rewind = rewind;
        _cloudTracks = cloudTracks;
        _loading = false;
      });
      unawaited(_enrichArtwork(rewind));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = true;
        _rewind = null;
      });
    }
  }

  Future<List<ListeningCloudTrack>> _readCloudTracks(
    ListeningRewind rewind,
  ) async {
    // 酷狗年报本身就是跨设备的全年统计，不需要再补充。
    if (rewind.isEmpty || rewind.report != null) return const [];
    try {
      return await _source.cloudOnlyTracks(rewind.range);
    } catch (e) {
      // 云端缓存只是补充，读取失败时照常显示本机回顾。
      debugPrint('[ListeningRewind] 云端补充读取失败 err=$e');
      return const [];
    }
  }

  Future<void> _enrichArtwork(ListeningRewind rewind) async {
    try {
      final enriched = await _artworkResolver.enrich(rewind);
      if (!mounted || !identical(_rewind, rewind)) return;
      setState(() => _rewind = enriched);
    } catch (_) {
      // 封面补全失败不影响回顾浏览，继续显示已有数据/占位图。
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = colors.onSurface;
    return ValueListenableBuilder<bool>(
      valueListenable: ListenStatsRecordService.recordingEnabled,
      builder: (context, recordingEnabled, _) {
        Widget body;
        if (_loading) {
          body = const Center(child: M3ELoadingIndicator());
        } else if (_error) {
          body = _RewindMessage(
            text: '无法加载你的回顾',
            foreground: foreground,
          );
        } else {
          final rewind = _rewind;
          if (rewind == null || rewind.isEmpty) {
            body = _RewindMessage(
              text: recordingEnabled
                  ? '此时间段收听不足。使用内置播放器播放一些音乐。'
                  : '此期间的收听记录还不够，且「听歌统计记录」已关闭，不会再新增记录。可在「设置 → 播放 → 听歌数据」打开。',
              foreground: foreground,
            );
          } else {
            body = _RewindStory(
              rewind: rewind,
              cloudTracks: _cloudTracks,
              period: _period,
              now: _now,
            );
          }
        }
        return Scaffold(backgroundColor: colors.surface, body: body);
      },
    );
  }
}

/// 空态/错误提示，与参考库一致：居中一行文字 + 右上角关闭。
class _RewindMessage extends StatelessWidget {
  const _RewindMessage({required this.text, required this.foreground});

  final String text;
  final Color foreground;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Stack(
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: foreground),
            ),
          ),
        ),
        PositionedDirectional(
          top: 8,
          end: 8,
          child: _CloseButton(color: foreground),
        ),
      ],
    ),
  );
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final compact = _isCompactLandscape(context);
    return IconButton(
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      icon: Icon(Icons.close, color: color, size: compact ? 22 : null),
      padding: compact ? EdgeInsets.zero : null,
      constraints: compact
          ? const BoxConstraints.tightFor(width: 40, height: 40)
          : null,
      visualDensity: compact ? VisualDensity.compact : null,
      style: compact
          ? IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
      onPressed: () => Navigator.of(context).maybePop(),
    );
  }
}

Rect? _rectOf(BuildContext? context) {
  final box = context?.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _showShareResult(ShareCardExportResult result) {
  switch (result.status) {
    case ShareCardExportStatus.shared:
      showToast('已打开系统分享');
      break;
    case ShareCardExportStatus.savedToFile:
      showToast('图片已保存');
      break;
    case ShareCardExportStatus.savedToGallery:
      showToast('已保存到相册');
      break;
    case ShareCardExportStatus.cancelled:
      break;
  }
}
