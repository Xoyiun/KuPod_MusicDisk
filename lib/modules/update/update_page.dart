import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' hide RoundedPolygon, CornerRounding;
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

/// 獨立的「軟體更新」頁面：
/// - 明確呈現「有最新版」／「是最新版」兩種檢查結果；
/// - 自動鎖定當下安裝的變體（Windows 便攜版 / 標準版 / 隨身聽相容版 / TV 32·64 位元），
///   不要求使用者自行挑選版本；
/// - Windows 複用 [WindowsUpdateService] 下載、校驗並重啟安裝；
/// - Android 支援使用者手動按下「下載更新」，下載完成後再手動點擊「前往安裝介面」
///   拉起系統安裝器（不自動跳轉）。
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

  // 下載與安裝狀態（Windows / Android 共用進度 UI）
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

      final hasNew = _currentVersion.isNotEmpty &&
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
      // 下載完成後不自動跳轉，等待使用者手動點擊「前往安裝介面」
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

    return Scaffold(
      extendBodyBehindAppBar: glassAppBarFloats(),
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
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _checkUpdate,
          child: ListView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md + glassAppBarTopOffset(context),
              AppSpacing.lg,
              AppSpacing.xl,
            ),
            children: [
              _buildStatusCard(theme, scheme),
              if (_checkState == _CheckState.hasUpdate && latest != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildUpdateActionCard(theme, scheme, latest),
                const SizedBox(height: AppSpacing.md),
                _buildReleaseNotesCard(theme, scheme, latest),
              ] else if (_checkState == _CheckState.upToDate &&
                  latest != null &&
                  latest.body.trim().isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                _buildReleaseNotesCard(theme, scheme, latest),
              ],
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                alignment: WrapAlignment.center,
                children: [
                  M3ETextButton(
                    onPressed: () =>
                        openUpdateWebPage('$updateProjectUrl/releases'),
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

  Widget _buildStatusCard(ThemeData theme, ColorScheme scheme) {
    final IconData icon;
    final Color iconColor;
    final String headline;
    final String subtitle;

    switch (_checkState) {
      case _CheckState.checking:
        icon = Icons.sync;
        iconColor = scheme.primary;
        headline = '正在檢查更新…';
        subtitle = '目前版本：${_currentVersion.isEmpty ? '讀取中' : 'v$_currentVersion'}';
      case _CheckState.hasUpdate:
        icon = Icons.system_update_outlined;
        iconColor = scheme.primary;
        headline = '有最新版';
        subtitle = 'v$_currentVersion → ${_latest!.tagName}';
      case _CheckState.upToDate:
        icon = Icons.verified_outlined;
        iconColor = scheme.tertiary;
        headline = '是最新版';
        subtitle = _currentVersion.isEmpty
            ? '目前已是最新版本'
            : '目前版本 v$_currentVersion';
      case _CheckState.failed:
        icon = Icons.cloud_off_outlined;
        iconColor = scheme.error;
        headline = '檢查失敗';
        subtitle = _loadError ?? '暫時無法連線到發布伺服器';
    }

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 26),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headline,
                    style: theme.textTheme.titleLarge?.copyWith(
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
                          label: Text(
                            '發布於 ${_formatDate(_latest!.publishedAt)}',
                          ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateActionCard(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo release,
  ) {
    final isWindows = !kIsWeb && Platform.isWindows;
    final isAndroid = !kIsWeb && Platform.isAndroid;

    final int? assetSize = isWindows
        ? release.windowsZipSize
        : _matchedAndroidAsset?.size;
    final String? assetName = isWindows
        ? 'kupod_musicdisk-windows-${release.version}.zip'
        : _matchedAndroidAsset?.name;
    final bool canDownload = isWindows
        ? release.windowsZipUrl != null
        : (isAndroid && _matchedAndroidAsset != null);

    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _currentVariantLabel,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (assetName != null) ...[
              const SizedBox(height: 4),
              Text(
                '$assetName${assetSize != null ? '（${_formatBytes(assetSize)}）' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            if (!canDownload)
              Text(
                '此版本未找到對應目前安裝包的更新檔，請前往 GitHub Releases 確認。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                ),
              )
            else if (_downloadedFile != null)
              Text(
                isWindows
                    ? (_installing
                          ? '正在解壓並校驗更新包，完成後將自動退出並重啟。'
                          : '更新包已下載完成，點擊「立即安裝並重啟」覆蓋更新。')
                    : '安裝包已下載並校驗完成，請點擊「前往安裝介面」手動啟動系統安裝。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else if (!_downloading)
              Text(
                isWindows
                    ? '下載完成後會自動進行校驗，失敗時保留原版本。'
                    : '下載完成後不會自動跳轉，需由你手動點擊前往安裝介面。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            if (_downloading) ...[
              const SizedBox(height: AppSpacing.md),
              M3ELinearProgressIndicator(value: progress),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '下載進度：${progress == null ? '準備中' : '${(progress * 100).round()}%'}'
                '${_total > 0 ? '（${_formatBytes(_received)} / ${_formatBytes(_total)}）' : ''}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_actionError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _actionError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                if (_downloading)
                  M3ETextButton(
                    onPressed: _cancelDownload,
                    child: const Text('取消下載'),
                  )
                else if (_downloadedFile != null) ...[
                  if (_needsInstallPermission && isAndroid)
                    M3ETextButton(
                      onPressed: _openPermissionSettings,
                      child: const Text('開啟安裝權限'),
                    ),
                  M3EFilledButton(
                    onPressed: _installing ? null : _triggerInstall,
                    child: Text(
                      isWindows
                          ? (_installing ? '正在啟動更新…' : '立即安裝並重啟')
                          : (_installing ? '正在開啟…' : '前往安裝介面'),
                    ),
                  ),
                ] else if (canDownload)
                  M3EFilledButton(
                    onPressed: _startDownload,
                    child: const Text('下載更新'),
                  ),
                M3ETextButton(
                  onPressed: () => openUpdateWebPage(release.htmlUrl),
                  child: const Text('瀏覽器開啟'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReleaseNotesCard(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo release,
  ) {
    final notes = release.body.trim();
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${release.tagName} 更新說明',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(
              notes.isEmpty ? '此版本未提供更新說明。' : notes,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
