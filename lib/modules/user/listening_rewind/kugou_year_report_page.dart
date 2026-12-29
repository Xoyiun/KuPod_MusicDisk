/// 酷狗年报原版网页的全屏页面与分享面板。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart' show M3EBottomSheetStyle;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/image_gallery_saver.dart';
import '../../../core/utils/app_toast.dart';
import '../../../widgets/glass/glass_sheet.dart';
import 'kugou_year_report.dart';

const String _viewType = 'com.kupod.musicdisk/year_report';

/// 不会处理横屏的网页按这个尺寸设计，宽高比超过 [_widestRatio] 就没有对应排版：
/// 正文按高度缩放，背景与顶部按钮却按宽度放大，两者对不上。
const double _designRatio = 720 / 1560;
const double _widestRatio = 1040 / 1560;

/// 网页在 [available] 里应占的大小；太宽时收成置中的直式区域。
@visibleForTesting
Size kugouYearReportPageSize(Size available, {required bool adaptsToWide}) =>
    adaptsToWide || available.width <= available.height * _widestRatio
    ? available
    : Size(available.height * _designRatio, available.height);

/// 打开原版年报；网页由原生视图显示，返回与分享由这里处理。
class KugouYearReportPage extends StatefulWidget {
  const KugouYearReportPage({super.key, required this.report});

  final KugouYearReportDocument report;

  @override
  State<KugouYearReportPage> createState() => _KugouYearReportPageState();
}

class _KugouYearReportPageState extends State<KugouYearReportPage> {
  MethodChannel? _channel;
  late final AppLifecycleListener _lifecycle;
  bool _closing = false;
  bool _left = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    // 网页的背景音乐不跟随 App 播放器，退到后台时要自己停下。
    _lifecycle = AppLifecycleListener(
      onPause: () => unawaited(_channel?.invokeMethod<void>('pause')),
      onResume: () => unawaited(_channel?.invokeMethod<void>('resume')),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _onViewCreated(int id) {
    _channel = MethodChannel('$_viewType/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        switch (call.method) {
          case 'close':
            await _close();
          case 'share':
            await _share(call.arguments as String?);
          case 'collect':
            showToast('功能暂未实装，请使用官方应用');
          case 'failed':
            showToast(call.arguments as String);
            _leave();
        }
      });
  }

  /// 离开前补存当前页，否则最后一页没有下一次触摸来触发保存。
  Future<void> _close() async {
    // 网页卡住时存图不会有回应，再按一次直接离开。
    if (_closing) return _leave();
    _closing = true;
    try {
      await _channel?.invokeMethod<String>('capture');
    } catch (e) {
      debugPrint('[YearReport] 离开前存图失败 err=$e');
    }
    _leave();
  }

  /// 退场动画期间页面仍在，重复调用不能再退一层。
  void _leave() {
    if (!mounted || _left) return;
    _left = true;
    Navigator.of(context).pop();
  }

  Future<void> _share(String? path) async {
    if (_sharing) return;
    if (path == null) {
      showToast('请等这一页显示完再分享');
      return;
    }
    _sharing = true;
    try {
      final images = await widget.report.pageImages();
      if (!mounted || images.isEmpty) return;
      await showGlassM3EModalSheet<void>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        // 预览要滑到面板边缘；内距由内容自己留，玻璃与非玻璃一致。
        style: const M3EBottomSheetStyle(padding: EdgeInsets.zero),
        builder: (_) => KugouYearReportShareSheet(
          year: widget.report.year,
          images: images,
          initialPath: path,
        ),
      );
    } finally {
      _sharing = false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_close());
    },
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: ColoredBox(
        color: Colors.black,
        // 旋转时只改大小、不换结构，网页才不会重新载入。
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            child: SizedBox.fromSize(
              size: kugouYearReportPageSize(
                constraints.biggest,
                adaptsToWide:
                    kugouYearReportEditions[widget.report.year]?.adaptsToWide ??
                    true,
              ),
              child: AndroidView(
                viewType: _viewType,
                layoutDirection: TextDirection.ltr,
                creationParams: <String, Object>{
                  'url': widget.report.url,
                  'userId': widget.report.account,
                  'dataPath': widget.report.dataPath,
                  'archivePath': widget.report.archivePath,
                  'statusBarHeight': MediaQuery.viewPaddingOf(context).top,
                },
                creationParamsCodec: const StandardMessageCodec(),
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
                onPlatformViewCreated: _onViewCreated,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 页面图片的中文名称；不认识的页面返回 null。
String? kugouYearReportImageTitle(String path) {
  final name = Uri.file(path).pathSegments.last.split('.').first;
  final match = RegExp(r'^\d+-(.+?)(?:-([A-Z]\w*))?$').firstMatch(name);
  if (match == null) return null;
  final title = _pageTitles[match[1]];
  final side = match[2];
  return title == null || side == null || side == 'A'
      ? title
      : '$title · $side 面';
}

const Map<String, String> _pageTitles = {
  'cover': '封面',
  'first_song': '年度第一首歌',
  'listen_time': '播放总数据',
  'tyear_style': '年度曲风',
  'seasons': '四季之歌',
  'monthly_singer': '每月最爱歌手',
  'page_play_time_daily': '听歌时段',
  'special_day1_apng': '特别的一天',
  'special_day2_apng': '特别的一天',
  'year_singer': '年度最爱歌手',
  'year_singer_rank': '年度歌手榜',
  'year_album': '年度最爱专辑',
  'year_album_rank': '年度专辑榜',
  'year_song': '年度歌曲',
  'year_song_list': '年度歌单',
  'identity': '音乐身份',
  'result': '年度总结图',
};

/// 分享面板：左右滑动预览看过的页面，可勾选多页一起分享或保存。
class KugouYearReportShareSheet extends StatefulWidget {
  const KugouYearReportShareSheet({
    super.key,
    required this.year,
    required this.images,
    required this.initialPath,
    this.share,
    this.save,
  });

  final int year;

  /// 看过的页面图片，按页序排列。
  final List<File> images;

  /// 打开时停在这一页并预先勾选。
  final String initialPath;

  /// 测试注入点；缺省使用系统分享。
  final Future<void> Function(List<File> images)? share;

  /// 测试注入点；缺省保存到系统相册。
  final Future<void> Function(File image, String fileName)? save;

  @override
  State<KugouYearReportShareSheet> createState() =>
      _KugouYearReportShareSheetState();
}

class _KugouYearReportShareSheetState extends State<KugouYearReportShareSheet> {
  static const double _pageFraction = 0.56;

  late final PageController _pages;
  late final List<_PageImage> _previews;
  late final Set<int> _selected;
  late int _current;
  bool _busy = false;

  /// 正在保存第几张；不在保存时为 null。
  int? _savingIndex;

  bool get _allSelected => _selected.length == widget.images.length;

  @override
  void initState() {
    super.initState();
    final initial = widget.images.indexWhere(
      (image) => image.path == widget.initialPath,
    );
    _current = initial < 0 ? widget.images.length - 1 : initial;
    _selected = {_current};
    _pages = PageController(
      initialPage: _current,
      viewportFraction: _pageFraction,
    );
    _previews = [for (final image in widget.images) _PageImage(image)];
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  List<int> get _order => _selected.toList()..sort();

  void _toggle(int index) {
    if (_busy) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_selected.remove(index)) _selected.add(index);
    });
  }

  void _toggleAll() => setState(() {
    if (_allSelected) {
      _selected
        ..clear()
        ..add(_current);
    } else {
      _selected.addAll([for (var i = 0; i < widget.images.length; i++) i]);
    }
  });

  Future<void> _run(Future<void> Function() action, String failure) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on ImageSaveException catch (e) {
      showToast('$failure：${e.message}');
    } catch (e) {
      debugPrint('[YearReport] $failure err=$e');
      showToast(failure);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _savingIndex = null;
        });
      }
    }
  }

  Future<void> _share() => _run(() async {
    final images = [for (final index in _order) widget.images[index]];
    await (widget.share ?? _shareFiles)(images);
  }, '分享失败');

  Future<void> _save() => _run(() async {
    final order = _order;
    for (final (step, index) in order.indexed) {
      if (mounted) setState(() => _savingIndex = step + 1);
      final image = widget.images[index];
      await (widget.save ?? _saveFile)(image, _fileName(image));
    }
    showToast('已保存 ${order.length} 张到相册');
  }, '保存失败');

  String _fileName(File image) =>
      'KuPod_${widget.year}_${image.uri.pathSegments.last}';

  static Future<void> _shareFiles(List<File> images) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          for (final image in images)
            XFile(
              image.path,
              mimeType: image.path.endsWith('.png')
                  ? 'image/png'
                  : 'image/jpeg',
            ),
        ],
      ),
    );
  }

  static Future<void> _saveFile(File image, String fileName) async {
    await ImageGallerySaver.saveImageBytesToGallery(
      await image.readAsBytes(),
      fileName: fileName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final total = widget.images.length;
    final count = _selected.length;
    final title =
        kugouYearReportImageTitle(widget.images[_current].path) ??
        '第 ${_current + 1} 页';
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '分享 ${widget.year} 年度报告',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '已选 $count 页，共看过 $total 页',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (total > 1)
                    TextButton(
                      key: const ValueKey<String>('year_report_select_all'),
                      onPressed: _busy ? null : _toggleAll,
                      child: Text(_allSelected ? '取消全选' : '全选'),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: size.height * 0.48,
              child: PageView.builder(
                controller: _pages,
                itemCount: total,
                onPageChanged: (index) => setState(() => _current = index),
                itemBuilder: (context, index) => _SharePreview(
                  key: ValueKey<String>('year_report_image_$index'),
                  image: _previews[index],
                  label:
                      kugouYearReportImageTitle(widget.images[index].path) ??
                      '第 ${index + 1} 页',
                  current: index == _current,
                  selected: _selected.contains(index),
                  onTap: () => _toggle(index),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${_current + 1} / $total',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey<String>('year_report_save'),
                      onPressed: _busy || count == 0 ? null : _save,
                      icon: const Icon(Icons.download_outlined),
                      label: Text(
                        _savingIndex == null
                            ? '保存到相册'
                            : '保存中 $_savingIndex/$count',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey<String>('year_report_share'),
                      onPressed: _busy || count == 0 ? null : _share,
                      icon: const Icon(Icons.share),
                      label: Text(count > 1 ? '分享 $count 页' : '分享'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 同一页重截后会覆盖原文件；把修改时间算进缓存键，预览才不会停在旧图。
@immutable
class _PageImage extends FileImage {
  _PageImage(super.file) : modified = file.lastModifiedSync();

  final DateTime modified;

  @override
  bool operator ==(Object other) =>
      super == other && other is _PageImage && other.modified == modified;

  @override
  int get hashCode => Object.hash(super.hashCode, modified);
}

class _SharePreview extends StatelessWidget {
  const _SharePreview({
    super.key,
    required this.image,
    required this.label,
    required this.current,
    required this.selected,
    required this.onTap,
  });

  final ImageProvider image;
  final String label;
  final bool current;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: AnimatedScale(
        scale: current ? 1 : 0.9,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: Center(
          child: GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: duration,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(23),
                border: Border.all(
                  color: selected ? colors.primary : Colors.transparent,
                  width: 3,
                ),
              ),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(17),
                    child: Image(
                      // 预览只有半屏宽，按显示大小解码，避免十几张原图占满内存。
                      image: ResizeImage(
                        image,
                        width:
                            (MediaQuery.sizeOf(context).width *
                                    MediaQuery.devicePixelRatioOf(context) *
                                    0.6)
                                .round(),
                      ),
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => AspectRatio(
                        aspectRatio: 9 / 19,
                        child: ColoredBox(
                          color: colors.surfaceContainerHighest,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: AnimatedContainer(
                      duration: duration,
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected
                            ? colors.primary
                            : Colors.black.withValues(alpha: 0.35),
                        border: Border.all(
                          color: selected ? colors.primary : Colors.white70,
                          width: 1.5,
                        ),
                      ),
                      child: selected
                          ? Icon(Icons.check, size: 17, color: colors.onPrimary)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
