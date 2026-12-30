/// 收听回顾：参考库 Mornye 的沉浸式故事页、入口与分享。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RoundedPolygon, CornerRounding;
import 'package:provider/provider.dart';

import '../../../core/platform_capabilities.dart';
import '../../../core/services/player_frame_driver.dart';
import '../../../core/utils/app_toast.dart';
import '../../../core/utils/artwork_color_extractor.dart';
import '../../../providers/listen_stats_provider.dart';
import '../../../widgets/glass/glass_sheet.dart';
import '../../../widgets/player_artwork_image.dart';
import '../../share/share_card_export.dart';
import '../../share/share_card_visuals.dart';
import 'kugou_year_report.dart';
import 'kugou_year_report_download.dart';
import 'kugou_year_report_page.dart';
import 'listening_rewind.dart';
import 'listening_rewind_artwork.dart';

part 'listening_rewind_story.dart';
part 'listening_rewind_slides.dart';
part 'listening_rewind_widgets.dart';
part 'listening_rewind_share_card.dart';

/// 一项可以打开的回顾。
sealed class _RewindChoice {
  const _RewindChoice();
}

/// App 自己排版的回顾。
class _CustomRewind extends _RewindChoice {
  const _CustomRewind(this.load);

  final ListeningRewindLoader load;
}

/// [year] 的酷狗年报原版页面。
class _OfficialReport extends _RewindChoice {
  const _OfficialReport(this.year);

  final int year;
}

/// 读取一份回顾；酷狗没有给出数据时返回 null。
typedef ListeningRewindLoader = Future<ListeningRewind?> Function();

/// 打开入口：先选择酷播音碟或官方回顾，再全屏播放。
///
/// [officialPages] 表示能否显示酷狗原版页面，默认按平台判断。
Future<void> showListeningRewind(
  BuildContext context, {
  KugouYearReportStore? yearReports,
  ListeningRewindArtworkResolver? artworkResolver,
  bool? officialPages,
}) async {
  final stats = context.read<ListenStatsProvider>();
  final reports = yearReports ?? KugouYearReportStore();
  final loggedIn = await reports.isLoggedIn();
  if (!context.mounted) return;
  if (!loggedIn) {
    showToast('登录酷狗账号后可查看回顾');
    return;
  }
  final documents = await reports.documents();
  if (!context.mounted) return;
  final choice = await showGlassM3EModalSheet<_RewindChoice>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RewindSheet(
      official: officialPages ?? supportsInAppWebView,
      documents: documents,
      loadRanking: (type, label) => _loadRanking(stats, type, label),
      loadYear: (year) async {
        final data = await reports.load(year);
        return data == null ? null : listeningRewindFromKugouReport(data, year);
      },
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _CustomRewind(:final load):
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => ListeningRewindPage(
            load: load,
            artworkResolver: artworkResolver,
          ),
        ),
      );
    case _OfficialReport(:final year):
      try {
        final report = await reports.document(year);
        if (!context.mounted) return;
        if (report == null) {
          showToast('暂时读取不到酷狗年度报告');
          return;
        }
        final ready = await ensureKugouYearReportDownloaded(context, report);
        if (!ready || !context.mounted) return;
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
  }
}

/// 时光机排行（0=最近七天，1=永久累计）：先取最新，失败时用上次的缓存。
Future<ListeningRewind?> _loadRanking(
  ListenStatsProvider stats,
  int type,
  String label,
) async {
  await stats.loadRanking(type, force: true);
  if (!stats.isRankingLoaded(type)) await stats.loadRanking(type);
  if (!stats.isRankingLoaded(type)) return null;
  return listeningRewindFromRanking(
    stats.rankingSongs(type),
    label: label,
    updatedOn: stats.rankingDataDate(type),
  );
}

/// 回顾选单：右上角在酷播音碟与官方之间切换。
class _RewindSheet extends StatefulWidget {
  const _RewindSheet({
    required this.official,
    required this.documents,
    required this.loadRanking,
    required this.loadYear,
  });

  final bool official;

  /// 各年份的原版页面，用来显示下载进度。
  final Map<int, KugouYearReportDocument> documents;
  final Future<ListeningRewind?> Function(int type, String label) loadRanking;
  final Future<ListeningRewind?> Function(int year) loadYear;

  @override
  State<_RewindSheet> createState() => _RewindSheetState();
}

class _RewindSheetState extends State<_RewindSheet> {
  int _tab = 0;

  /// 打开选单时已存下的百分比；正在下载的再跟着进度更新。
  late final _saved = widget.documents.map(
    (year, report) => MapEntry(year, report.savedPercent),
  );
  late final _live = widget.documents.map(
    (year, report) => MapEntry(
      year,
      KugouYearReportDownloader.instance.progressOf(report),
    ),
  );
  late final _progress = Listenable.merge(_live.values);

  /// 存齐过就是 100；下载器还没算出总数时沿用存下的数字。
  int _percentOf(int year) {
    final saved = _saved[year] ?? 0;
    final live = _live[year]?.value;
    return saved == 100 || live == null || live.total == 0
        ? saved
        : live.percent;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final years = kugouYearReportEditions.keys.toList()
      ..sort((a, b) => b.compareTo(a));

    Widget item(
      String key,
      IconData icon,
      String title,
      String subtitle,
      _RewindChoice choice,
    ) => ListTile(
      key: ValueKey<String>(key),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      onTap: () => Navigator.of(context).pop(choice),
    );
    Widget ranking(String key, IconData icon, String label, int type) => item(
      key,
      icon,
      label,
      '来自听歌时光机',
      _CustomRewind(() => widget.loadRanking(type, label)),
    );
    Widget group(List<Widget> items) => Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, item) in items.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: 56,
                color: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            item,
          ],
        ],
      ),
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 0, 12),
              child: Row(
                children: [
                  Expanded(
                    // 窄屏被切换按钮挤到时缩小，不折成两行。
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        '收听回顾',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (widget.official)
                    M3EToggleButtonGroup(
                      actions: const [
                        M3EToggleButtonGroupAction(label: Text('酷播音碟')),
                        M3EToggleButtonGroupAction(label: Text('官方')),
                      ],
                      selectedIndex: _tab,
                      onSelectedIndexChanged: (index) {
                        if (index != null) setState(() => _tab = index);
                      },
                    ),
                ],
              ),
            ),
            // 两边同高：切换时面板不缩放，按钮留在原位。
            IndexedStack(
              index: _tab,
              children: [
                group([
                  ranking('rewind_week', Icons.today, '最近七天', 0),
                  ranking('rewind_all_time', Icons.all_inclusive, '永久累计', 1),
                  for (final year in years)
                    item(
                      'rewind_year_$year',
                      Icons.auto_awesome,
                      '$year 年',
                      '来自酷狗年度报告',
                      _CustomRewind(() => widget.loadYear(year)),
                    ),
                ]),
                group([
                  for (final year in years)
                    ListenableBuilder(
                      listenable: _progress,
                      builder: (_, _) => item(
                        'kugou_report_$year',
                        Icons.album_outlined,
                        '$year 年',
                        _percentOf(year) == 100
                            ? '原版页面，已下载，可离线重看'
                            : '原版页面，已下载 ${_percentOf(year)}%',
                        _OfficialReport(year),
                      ),
                    ),
                ]),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// App 自己排版的回顾故事页。
class ListeningRewindPage extends StatefulWidget {
  const ListeningRewindPage({
    super.key,
    required this.load,
    this.artworkResolver,
  });

  final ListeningRewindLoader load;

  /// 测试注入的封面补全器；缺省从播放历史与在线歌曲详情补全。
  final ListeningRewindArtworkResolver? artworkResolver;

  @override
  State<ListeningRewindPage> createState() => _ListeningRewindPageState();
}

class _ListeningRewindPageState extends State<ListeningRewindPage> {
  bool _loading = true;
  ListeningRewind? _rewind;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    ListeningRewind? rewind;
    try {
      rewind = await widget.load();
    } catch (e) {
      debugPrint('[ListeningRewind] 读取回顾失败 err=$e');
    }
    if (!mounted) return;
    setState(() {
      _rewind = rewind;
      _loading = false;
    });
    if (rewind != null && !rewind.isEmpty) unawaited(_enrichArtwork(rewind));
  }

  Future<void> _enrichArtwork(ListeningRewind rewind) async {
    try {
      final resolver =
          widget.artworkResolver ?? ListeningRewindArtworkResolver();
      final enriched = await resolver.enrich(rewind);
      if (!mounted) return;
      setState(() => _rewind = enriched);
    } catch (_) {
      // 封面补全失败不影响回顾浏览，继续显示已有数据/占位图。
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rewind = _rewind;
    final Widget body;
    if (_loading) {
      body = const Center(child: M3ELoadingIndicator());
    } else if (rewind == null || rewind.isEmpty) {
      body = _RewindMessage(
        text: rewind == null ? '暂时读取不到酷狗的回顾数据' : '这段时间还没有收听记录',
        foreground: colors.onSurface,
      );
    } else {
      body = _RewindStory(rewind: rewind);
    }
    return Scaffold(backgroundColor: colors.surface, body: body);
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
