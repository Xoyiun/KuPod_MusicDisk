import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;
import 'package:m3e_core/m3e_core.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/services/windows_app_lifecycle.dart';
import '../../core/theme/app_dimens.dart';
import '../../widgets/scroll_aware_app_bar.dart';
import 'android_update_service.dart';
import 'github_release_client.dart';
import 'release_info.dart';
import 'release_version.dart';
import 'update_web_links.dart';
import 'windows_update_service.dart';

/// 檢查狀態：明確區分「有最新版」與「是最新版」兩種結果（另有檢查中與連線失敗）。
enum _CheckState { checking, hasUpdate, upToDate, failed }

/// 參考 Mihon 更新頁面排版：
/// - 上方：狀態區（有最新版 / 是最新版 / 檢查失敗 + 當前變體標籤）
/// - 中間：可捲動的更新內容（只截取「更新內容」區塊到末尾）
/// - 底部固定列：下載／安裝按鈕（下載中切換為進度填充取消鈕） + 前往 GitHub Releases 與專案首頁
class UpdatePage extends StatefulWidget {
  const UpdatePage({
    super.key,
    this.initialCurrentVersion = '',
    this.client,
    this.windowsService,
    this.androidService,
    this.onExitForUpdate,
  });

  final String initialCurrentVersion;
  final GithubReleaseClient? client;
  final WindowsUpdateService? windowsService;
  final AndroidUpdateService? androidService;
  final Future<void> Function()? onExitForUpdate;

  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  final ScrollController _scrollController = ScrollController();
  late final GithubReleaseClient _client =
      widget.client ?? GithubReleaseClient();
  late final WindowsUpdateService _windowsService =
      widget.windowsService ?? WindowsUpdateService.instance;
  late final AndroidUpdateService _androidService =
      widget.androidService ?? AndroidUpdateService.instance;

  String _currentVersion = '';
  String _packageName = '';
  List<String> _supportedAbis = const [];

  _CheckState _checkState = _CheckState.checking;
  String? _loadError;
  ReleaseInfo? _latest;
  ReleaseAsset? _matchedAndroidAsset;

  // 下載與安裝狀態（Windows / Android 共用進度填充按鈕）
  CancelToken? _cancelToken;
  bool _downloading = false;
  bool _installing = false;
  bool _needsInstallPermission = false;
  int _received = 0;
  int _total = 0;
  File? _downloadedFile;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _currentVersion = widget.initialCurrentVersion;
    // ignore: discarded_futures
    _checkUpdate();
  }

  @override
  void dispose() {
    if (_downloading) {
      _cancelToken?.cancel('page closed');
    }
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _checkUpdate() async {
    if (_downloading || _installing) return;

    setState(() {
      _checkState = _CheckState.checking;
      _loadError = null;
      _actionError = null;
    });

    try {
      try {
        final info = await PackageInfo.fromPlatform();
        if (_currentVersion.isEmpty) _currentVersion = info.version;
        _packageName = info.packageName;
      } catch (e) {
        debugPrint('[UpdatePage] 讀取本地版本/套件名失敗：$e');
      }

      if (!kIsWeb && Platform.isAndroid && _supportedAbis.isEmpty) {
        _supportedAbis = await _androidService.getSupportedAbis();
      }

      final latest =
          await _client.fetchLatestDetails() ?? await _client.fetchLatest();

      if (!mounted) return;

      if (latest == null) {
        setState(() {
          _latest = null;
          _matchedAndroidAsset = null;
          _checkState = _CheckState.failed;
          _loadError = '暫時無法連線到 GitHub 發布伺服器，請稍後重試。';
        });
        return;
      }

      final hasNew =
          _currentVersion.isNotEmpty &&
          isNewerRelease(latest.version, _currentVersion);

      ReleaseAsset? matchedApk;
      if (!kIsWeb && Platform.isAndroid) {
        matchedApk = _androidService.matchAssetForCurrentBuild(
          latest,
          packageName: _packageName,
          supportedAbis: _supportedAbis,
        );
      }

      setState(() {
        _latest = latest;
        _matchedAndroidAsset = matchedApk;
        _checkState = hasNew ? _CheckState.hasUpdate : _CheckState.upToDate;
        _downloadedFile = null;
        _needsInstallPermission = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checkState = _CheckState.failed;
        _loadError = '檢查更新失敗：$error';
      });
    }
  }

  String get _currentVariantLabel {
    if (!kIsWeb && Platform.isWindows) return 'Windows 便攜版';
    if (!kIsWeb && Platform.isAndroid) {
      return _androidService.variantLabelForPackage(
        _packageName,
        supportedAbis: _supportedAbis,
      );
    }
    return '目前版本';
  }

  /// 從 Release 說明中只截取「更新内容 / 更新內容」區塊到末尾，並清理多餘 Markdown 符號。
  String _extractChangelog(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return '';

    final match = RegExp(
      r'^(?:#{1,6}\s*)?更新[内內]容.*$',
      multiLine: true,
    ).firstMatch(normalized);

    final slice = match != null
        ? normalized.substring(match.start)
        : normalized;
    final lines = <String>[];

    for (final rawLine in slice.split('\n')) {
      var line = rawLine.trimRight();
      final trimmed = line.trim();

      // 忽略空行與分隔線 ---
      if (trimmed.isEmpty || RegExp(r'^-{3,}$').hasMatch(trimmed)) {
        continue;
      }

      if (trimmed.startsWith('#')) {
        line = trimmed.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
        // 整行標題加粗（先移除原有的 ** 避免重複）
        line = '**${line.replaceAll('**', '')}**';
      } else {
        // 清單項：移除 commit hash 周圍的反引號
        line = line.replaceAll('`', '**');
      }
      lines.add(line);
    }

    return lines.join('\n').trim();
  }

  /// 將成對的 **文字** 轉為粗體，其餘內容照原樣顯示。
  TextSpan _boldSpans(String text) {
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in RegExp(r'\*\*(.+?)\*\*').allMatches(text)) {
      spans.add(TextSpan(text: text.substring(start, match.start)));
      spans.add(
        TextSpan(
          text: match.group(1),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
      start = match.end;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return TextSpan(children: spans);
  }

  Future<void> _startDownload() async {
    final release = _latest;
    if (release == null || _downloading) return;

    if (!kIsWeb && Platform.isWindows) {
      await _startWindowsDownload(release);
    } else if (!kIsWeb && Platform.isAndroid) {
      final asset = _matchedAndroidAsset;
      if (asset == null) return;
      await _startAndroidDownload(asset);
    }
  }

  Future<void> _startWindowsDownload(ReleaseInfo release) async {
    if (release.windowsZipUrl == null) return;
    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _downloading = true;
      _received = 0;
      _total = release.windowsZipSize ?? 0;
      _downloadedFile = null;
      _actionError = null;
    });

    try {
      final archive = await _windowsService.download(
        release,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : (release.windowsZipSize ?? 0);
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloadedFile = archive;
        _downloading = false;
        _cancelToken = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _actionError = token.isCancelled ? '下載已取消' : '下載失敗：$error';
        _cancelToken = null;
      });
    }
  }

  Future<void> _startAndroidDownload(ReleaseAsset asset) async {
    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _downloading = true;
      _received = 0;
      _total = asset.size ?? 0;
      _downloadedFile = null;
      _needsInstallPermission = false;
      _actionError = null;
    });

    try {
      final apk = await _androidService.download(
        asset,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : (asset.size ?? 0);
          });
        },
      );
      if (!mounted) return;
      // 下載完成後直接切換為「前往安裝介面」按鈕，等待使用者手動點擊
      setState(() {
        _downloadedFile = apk;
        _downloading = false;
        _cancelToken = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _actionError = token.isCancelled ? '下載已取消' : '下載失敗：$error';
        _cancelToken = null;
      });
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel('user cancelled');
  }

  Future<void> _triggerInstall() async {
    final file = _downloadedFile;
    final release = _latest;
    if (file == null || release == null || _installing) return;

    if (!kIsWeb && Platform.isWindows) {
      setState(() {
        _installing = true;
        _actionError = null;
      });
      try {
        await _windowsService.installAndExit(
          file,
          expectedVersion: release.version,
        );
        final exit = widget.onExitForUpdate ?? finishWindowsAppExit;
        await exit();
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _installing = false;
          _actionError = '$error';
        });
      }
      return;
    }

    if (!kIsWeb && Platform.isAndroid) {
      setState(() {
        _installing = true;
        _actionError = null;
      });
      try {
        final result = await _androidService.launchInstaller(file);
        if (!mounted) return;
        if (result == ApkInstallLaunchResult.needsPermission) {
          setState(() {
            _installing = false;
            _needsInstallPermission = true;
            _actionError = '尚未允許安裝未知應用程式，請先開啟權限後再點擊「前往安裝介面」。';
          });
        } else {
          setState(() {
            _installing = false;
            _needsInstallPermission = false;
          });
        }
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _installing = false;
          _actionError = '無法開啟安裝介面：$error';
        });
      }
    }
  }

  Future<void> _openPermissionSettings() async {
    try {
      await _androidService.openUnknownSourcesSettings();
    } catch (error) {
      if (!mounted) return;
      setState(() => _actionError = '無法開啟權限設定：$error');
    }
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final latest = _latest;
    final isChecking = _checkState == _CheckState.checking;
    final changelog = latest != null ? _extractChangelog(latest.body) : '';

    return Scaffold(
      extendBodyBehindAppBar: appBarFloats(context),
      appBar: ScrollAwareAppBar(
        title: '檢查更新',
        scrollController: _scrollController,
        actions: [
          IconButton(
            tooltip: '重新檢查',
            onPressed: (isChecking || _downloading || _installing)
                ? null
                : _checkUpdate,
            icon: isChecking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _checkUpdate,
              child: ListView(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md + glassTopContentInset(context),
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                children: [
                  _buildStatusHeader(theme, scheme),
                  if (latest != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    SelectableText.rich(
                      _boldSpans(changelog.isEmpty ? '此版本未提供更新說明。' : changelog),
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                    ),
                  ],
                ],
              ),
            ),
          ),
          _buildBottomBar(theme, scheme, latest),
        ],
      ),
    );
  }

  Widget _buildStatusHeader(ThemeData theme, ColorScheme scheme) {
    final IconData icon;
    final Color iconColor;
    final String headline;
    final String subtitle;

    switch (_checkState) {
      case _CheckState.checking:
        icon = Icons.sync;
        iconColor = scheme.primary;
        headline = '正在檢查更新…';
        subtitle =
            '目前版本：${_currentVersion.isEmpty ? '讀取中' : 'v$_currentVersion'}';
      case _CheckState.hasUpdate:
        icon = Icons.system_update_outlined;
        iconColor = scheme.primary;
        headline = '有最新版';
        subtitle = '${_latest!.tagName}';
      case _CheckState.upToDate:
        icon = Icons.verified_outlined;
        iconColor = scheme.tertiary;
        headline = '是最新版';
        subtitle = _currentVersion.isEmpty
            ? '目前已是最新版本'
            : '目前版本 $_currentVersion';
      case _CheckState.failed:
        icon = Icons.cloud_off_outlined;
        iconColor = scheme.error;
        headline = '檢查失敗';
        subtitle = _loadError ?? '暫時無法連線到發布伺服器';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: iconColor, size: 42),
        const SizedBox(height: AppSpacing.sm),
        Text(
          headline,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            Chip(
              label: Text(_currentVariantLabel),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            if (_latest?.publishedAt != null)
              Chip(
                label: Text('發布於 ${_formatDate(_latest!.publishedAt)}'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
          ],
        ),
      ],
    );
  }

  /// 底部固定列：下載／填充進度取消／安裝按鈕三態合一，下方放置 GitHub 連結。
  Widget _buildBottomBar(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo? release,
  ) {
    final isWindows = !kIsWeb && Platform.isWindows;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final hasUpdate = _checkState == _CheckState.hasUpdate && release != null;

    final int? assetSize = hasUpdate
        ? (isWindows ? release.windowsZipSize : _matchedAndroidAsset?.size)
        : null;
    final bool canDownload =
        hasUpdate &&
        (isWindows
            ? release.windowsZipUrl != null
            : (isAndroid && _matchedAndroidAsset != null));

    final double? progress = _total > 0
        ? (_received / _total).clamp(0.0, 1.0)
        : null;
    final releasePageUrl = release?.htmlUrl ?? '$updateProjectUrl/releases';

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_actionError != null) ...[
                Text(
                  _actionError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (hasUpdate && !canDownload) ...[
                Text(
                  '此版本未找到對應目前安裝包的更新檔，請前往 GitHub Releases 確認。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (_needsInstallPermission &&
                  isAndroid &&
                  _downloadedFile != null &&
                  !_downloading) ...[
                M3ETextButton(
                  onPressed: _openPermissionSettings,
                  child: const Text('開啟安裝權限'),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              if (_downloading)
                _ProgressActionButton(
                  label: progress == null
                      ? '取消'
                      : '取消（${(progress * 100).round()}%）',
                  progress: progress ?? 0.0,
                  onPressed: _cancelDownload,
                )
              else if (_downloadedFile != null && hasUpdate)
                M3EFilledButton(
                  onPressed: _installing ? null : _triggerInstall,
                  child: Text(
                    isWindows
                        ? (_installing ? '正在啟動更新…' : '立即安裝並重啟')
                        : (_installing ? '正在開啟…' : '前往安裝介面'),
                  ),
                )
              else if (canDownload)
                M3EFilledButton(
                  onPressed: _startDownload,
                  child: Text(
                    assetSize != null && assetSize > 0
                        ? '下載更新（${_formatBytes(assetSize)}）'
                        : '下載更新',
                  ),
                ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                alignment: WrapAlignment.center,
                children: [
                  M3ETextButton(
                    onPressed: () => openUpdateWebPage(releasePageUrl),
                    child: const Text('前往 GitHub Releases'),
                  ),
                  M3ETextButton(
                    onPressed: () => openUpdateWebPage(updateProjectUrl),
                    child: const Text('專案首頁'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 進度條與按鈕二合一元件：
/// - `progress == 1.0`：完整實心主色按鈕（下載 / 安裝）
/// - `0.0 <= progress < 1.0`：以主色由左至右填充背景，雙色裁切文字確保任意進度下都清晰可讀。
class _ProgressActionButton extends StatelessWidget {
  const _ProgressActionButton({
    required this.label,
    required this.progress,
    required this.onPressed,
  });

  final String label;
  final double progress;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final clamped = progress.clamp(0.0, 1.0);
    final enabled = onPressed != null;

    final fillColor = enabled
        ? scheme.primary
        : scheme.onSurface.withValues(alpha: 0.12);
    final onFillColor = enabled
        ? scheme.onPrimary
        : scheme.onSurface.withValues(alpha: 0.38);
    final trackColor = scheme.surfaceContainerHighest;
    final onTrackColor = scheme.onSurface;

    final textStyle = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Material(
        color: trackColor,
        child: Stack(
          children: [
            SizedBox(
              height: 48,
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      // 未填充底層文字
                      Text(
                        label,
                        style: textStyle?.copyWith(color: onTrackColor),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // 進度填充層（裁切同位置的反白文字）
                      Positioned.fill(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: clamped),
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOut,
                            builder: (context, value, child) {
                              return ClipRect(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: value,
                                  child: SizedBox(
                                    width: constraints.maxWidth,
                                    height: constraints.maxHeight,
                                    child: ColoredBox(
                                      color: fillColor,
                                      child: Center(child: child),
                                    ),
                                  ),
                                ),
                              );
                            },
                            child: Text(
                              label,
                              style: textStyle?.copyWith(color: onFillColor),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            // 水波紋放在最上層，避免被進度填充色蓋住
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onPressed),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
