import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide RoundedPolygon, CornerRounding;
import 'package:m3e_core/m3e_core.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/build_flags.dart';
import '../../core/services/windows_app_lifecycle.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/utils/app_toast.dart';
import '../../widgets/scroll_aware_app_bar.dart';
import 'github_release_client.dart';
import 'release_info.dart';
import 'release_version.dart';
import 'update_web_links.dart';
import 'windows_update_service.dart';

/// 獨立的「軟體更新」頁面：
/// - 顯示目前版本與遠端最新版本比對狀態、建置規格標籤；
/// - 展示最新 Release 更新說明與發布時間；
/// - Windows 端可直接複用 [WindowsUpdateService] 下載並重啟覆蓋更新；
/// - Android / 其他平台依建置旗標篩選推薦 APK 資產並提供全部資產展開與複製連結；
/// - 支援檢視近期歷史版本紀錄。
class UpdatePage extends StatefulWidget {
  const UpdatePage({
    super.key,
    this.initialCurrentVersion = '',
    this.client,
    this.windowsService,
    this.onExitForUpdate,
  });

  final String initialCurrentVersion;
  final GithubReleaseClient? client;
  final WindowsUpdateService? windowsService;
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

  String _currentVersion = '';
  bool _loading = true;
  String? _loadError;
  ReleaseInfo? _latest;
  List<ReleaseInfo> _history = const [];

  // Windows 下載與安裝狀態
  CancelToken? _cancelToken;
  bool _downloading = false;
  bool _installing = false;
  int _received = 0;
  int _total = 0;
  File? _archive;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _currentVersion = widget.initialCurrentVersion;
    // ignore: discarded_futures
    _load();
  }

  @override
  void dispose() {
    if (_downloading) {
      _cancelToken?.cancel('page closed');
    }
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });

    try {
      if (_currentVersion.isEmpty) {
        try {
          final info = await PackageInfo.fromPlatform();
          _currentVersion = info.version;
        } catch (e) {
          debugPrint('[UpdatePage] 讀取本地版本失敗：$e');
        }
      }

      final results = await Future.wait([
        _client.fetchLatestDetails(),
        _client.fetchReleases(perPage: 10),
      ]);

      final latestDetails = results[0] as ReleaseInfo?;
      final releases = results[1] as List<ReleaseInfo>;
      ReleaseInfo? latest = latestDetails;
      latest ??= releases.where((r) => !r.isPrerelease).firstOrNull;
      latest ??= await _client.fetchLatest();

      if (!mounted) return;
      setState(() {
        _latest = latest;
        _history = releases;
        _loading = false;
        if (latest == null) {
          _loadError = '暫時無法連線到 GitHub 發布伺服器，請稍後重試。';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '檢查更新失敗：$error';
      });
    }
  }

  bool get _hasNewVersion {
    final latest = _latest;
    if (latest == null || _currentVersion.isEmpty) return false;
    return isNewerRelease(latest.version, _currentVersion);
  }

  String get _buildChannelLabel {
    if (!kIsWeb && Platform.isWindows) return 'Windows 便攜版';
    if (kTvBuild) return 'Android TV';
    if (kFullBuild) return 'Android Full';
    return 'Android Standard';
  }

  Future<void> _startWindowsDownload() async {
    final release = _latest;
    if (release == null || release.windowsZipUrl == null || _downloading) return;

    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _downloading = true;
      _received = 0;
      _total = release.windowsZipSize ?? 0;
      _archive = null;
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
        _archive = archive;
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

  Future<void> _installWindowsUpdate() async {
    final archive = _archive;
    final release = _latest;
    if (archive == null || release == null || _installing) return;

    setState(() {
      _installing = true;
      _actionError = null;
    });

    try {
      await _windowsService.installAndExit(
        archive,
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
  }

  List<ReleaseAsset> _recommendedAssets(ReleaseInfo release) {
    final nonSymbols = release.assets.where((a) => !a.isSymbols).toList();
    if (!kIsWeb && Platform.isWindows) {
      final win = nonSymbols.where((a) => a.isWindowsZip).toList();
      if (win.isNotEmpty) return win;
    }
    if (!kIsWeb && Platform.isAndroid) {
      final apks = nonSymbols.where((a) => a.isApk).toList();
      if (kTvBuild) {
        final tv = apks.where((a) => a.name.toLowerCase().contains('tv')).toList();
        if (tv.isNotEmpty) return tv;
      } else {
        final phone = apks
            .where((a) => !a.name.toLowerCase().contains('tv'))
            .toList();
        if (phone.isNotEmpty) return phone;
      }
      return apks;
    }
    return nonSymbols;
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    showToast('已複製連結');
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
    final historyOthers = _history
        .where((r) => latest == null || r.tagName != latest.tagName)
        .toList();

    return Scaffold(
      extendBodyBehindAppBar: glassAppBarFloats(),
      appBar: ScrollAwareAppBar(
        title: '軟體更新',
        scrollController: _scrollController,
        actions: [
          IconButton(
            tooltip: '重新檢查',
            onPressed: (_loading || _downloading || _installing) ? null : _load,
            icon: _loading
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
          onRefresh: _load,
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
              const SizedBox(height: AppSpacing.md),
              if (latest != null) ...[
                _buildDownloadSection(theme, scheme, latest),
                const SizedBox(height: AppSpacing.md),
                _buildReleaseNotesCard(theme, scheme, latest),
                if (latest.assets.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  _buildAllAssetsTile(theme, scheme, latest),
                ],
              ],
              if (historyOthers.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Padding(
                  padding: const EdgeInsets.only(
                    left: AppSpacing.xs,
                    bottom: AppSpacing.xs,
                  ),
                  child: Text(
                    '歷史版本',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                ...historyOthers.map(
                  (release) => _buildHistoryCard(theme, scheme, release),
                ),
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

    if (_loading && _latest == null) {
      icon = Icons.sync;
      iconColor = scheme.primary;
      headline = '正在檢查更新…';
      subtitle = '目前版本：${_currentVersion.isEmpty ? '讀取中' : 'v$_currentVersion'}';
    } else if (_loadError != null && _latest == null) {
      icon = Icons.cloud_off_outlined;
      iconColor = scheme.error;
      headline = '檢查更新失敗';
      subtitle = _loadError!;
    } else if (_hasNewVersion && _latest != null) {
      icon = Icons.system_update_outlined;
      iconColor = scheme.primary;
      headline = '發現新版本 ${_latest!.tagName}';
      subtitle = '目前版本 v$_currentVersion';
    } else {
      icon = Icons.verified_outlined;
      iconColor = scheme.tertiary;
      headline = '目前已是最新版本';
      subtitle = _currentVersion.isEmpty
          ? '已檢查遠端發布'
          : '目前版本 v$_currentVersion';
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
                    style: theme.textTheme.titleMedium?.copyWith(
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
                        label: Text(_buildChannelLabel),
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

  Widget _buildDownloadSection(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo release,
  ) {
    final isWindowsWithZip =
        !kIsWeb && Platform.isWindows && release.windowsZipUrl != null;

    if (isWindowsWithZip) {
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
                'Windows 便攜版更新',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _archive != null
                    ? (_installing
                          ? '正在解壓並校驗更新包，完成後將自動退出並重啟。'
                          : '更新包已下載完成，點擊「立即安裝」將自動重啟覆蓋更新。')
                    : '下載後會自動進行校驗，失敗時保留原版本。'
                          '${release.windowsZipSize != null ? '（約 ${_formatBytes(release.windowsZipSize)}）' : ''}',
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
                  else if (_archive != null)
                    M3EFilledButton(
                      onPressed: _installing ? null : _installWindowsUpdate,
                      child: Text(_installing ? '正在啟動更新…' : '立即安裝並重啟'),
                    )
                  else
                    M3EFilledButton(
                      onPressed: _startWindowsDownload,
                      child: Text(_hasNewVersion ? '下載更新' : '重新下載此版本'),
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

    final recommended = _recommendedAssets(release);
    if (recommended.isEmpty) {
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
            children: [
              const Expanded(child: Text('未找到對應平台的安裝包，請前往 GitHub Releases 頁面下載。')),
              const SizedBox(width: AppSpacing.sm),
              M3EFilledButton(
                onPressed: () => openUpdateWebPage(release.htmlUrl),
                child: const Text('前往下載'),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              '推薦下載（${_buildChannelLabel}）',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final asset in recommended)
            ListTile(
              leading: Icon(
                asset.isApk
                    ? Icons.android_outlined
                    : Icons.folder_zip_outlined,
                color: scheme.primary,
              ),
              title: Text(asset.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: asset.size != null
                  ? Text(_formatBytes(asset.size))
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '複製下載連結',
                    onPressed: () => _copyLink(asset.downloadUrl),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  M3EFilledButton(
                    onPressed: () => openUpdateWebPage(asset.downloadUrl),
                    child: const Text('下載'),
                  ),
                ],
              ),
            ),
        ],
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

  Widget _buildAllAssetsTile(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo release,
  ) {
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text('全部下載資產（${release.assets.length}）'),
        shape: const Border(),
        collapsedShape: const Border(),
        children: [
          for (final asset in release.assets)
            ListTile(
              dense: true,
              title: Text(asset.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: asset.size != null
                  ? Text(_formatBytes(asset.size))
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '複製下載連結',
                    onPressed: () => _copyLink(asset.downloadUrl),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  IconButton(
                    tooltip: '瀏覽器下載',
                    onPressed: () => openUpdateWebPage(asset.downloadUrl),
                    icon: const Icon(Icons.open_in_new, size: 18),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard(
    ThemeData theme,
    ColorScheme scheme,
    ReleaseInfo release,
  ) {
    final notes = release.body.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Card(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          title: Row(
            children: [
              Text(
                release.tagName,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (release.isPrerelease) ...[
                const SizedBox(width: AppSpacing.xs),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '預發布',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
          subtitle: release.publishedAt != null
              ? Text(_formatDate(release.publishedAt))
              : null,
          childrenPadding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              notes.isEmpty ? '此版本未提供更新說明。' : notes,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: M3ETextButton(
                onPressed: () => openUpdateWebPage(release.htmlUrl),
                child: const Text('查看此版本'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
