import 'package:flutter/material.dart';

import '../../../core/services/cache/offline_cache_policy.dart';
import '../../../core/services/cache/offline_cache_store.dart';

enum _OfflineSongSort { size, recent }

/// Material 3 modal sheet for managing offline cache entries grouped by song.
class OfflineCacheSongsSheet extends StatefulWidget {
  const OfflineCacheSongsSheet({super.key, this.onChanged});

  final VoidCallback? onChanged;

  static Future<void> show(
    BuildContext context, {
    VoidCallback? onChanged,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => OfflineCacheSongsSheet(onChanged: onChanged),
    );
  }

  @override
  State<OfflineCacheSongsSheet> createState() => _OfflineCacheSongsSheetState();
}

class _OfflineCacheSongsSheetState extends State<OfflineCacheSongsSheet> {
  final OfflineCacheStore _store = OfflineCacheStore.instance;
  List<OfflineCachedSongSummary> _songs = const <OfflineCachedSongSummary>[];
  OfflineCacheStats? _stats;
  _OfflineSongSort _sort = _OfflineSongSort.size;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        _store.getStats(),
        _store.listCachedSongSummaries(),
      ]);
      if (!mounted) return;
      final stats = results[0] as OfflineCacheStats;
      final songs = List<OfflineCachedSongSummary>.from(
        results[1] as List<OfflineCachedSongSummary>,
      );
      _applySort(songs);
      setState(() {
        _stats = stats;
        _songs = songs;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _applySort(List<OfflineCachedSongSummary> list) {
    switch (_sort) {
      case _OfflineSongSort.size:
        list.sort((a, b) {
          final diff = (b.totalDataBytes + b.tempCacheBytes).compareTo(
            a.totalDataBytes + a.tempCacheBytes,
          );
          if (diff != 0) return diff;
          return b.lastPlayedAt.compareTo(a.lastPlayedAt);
        });
      case _OfflineSongSort.recent:
        list.sort((a, b) => b.lastPlayedAt.compareTo(a.lastPlayedAt));
    }
  }

  Future<void> _deleteSong(OfflineCachedSongSummary item) async {
    if (_busy) return;
    if (item.isActive) {
      _showSnack('正在播放中的歌曲無法刪除');
      return;
    }
    setState(() => _busy = true);
    try {
      final deleted = await _store.deleteSongData(item.songId);
      if (!mounted) return;
      if (!deleted) {
        _showSnack('正在播放中的歌曲無法刪除');
      } else {
        widget.onChanged?.call();
      }
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearTempCache() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _store.clearTempCache();
      widget.onChanged?.call();
      await _reload();
      if (mounted) _showSnack('已清除未固化歌曲快取');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAllData() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空離線數據'),
        content: const Text('確定要清除所有已固化歌曲、封面、歌詞與快取嗎？正在播放中的歌曲會保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _store.clearAllData();
      widget.onChanged?.call();
      await _reload();
      if (mounted) _showSnack('已清空離線數據');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final stats = _stats;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('管理離線歌曲', style: textTheme.titleLarge),
                        if (stats != null)
                          Text(
                            '數據 ${formatDecimalBytes(stats.totalDataBytes)} / '
                            '${formatOfflineCacheLimit(stats.dataLimitBytes)} · '
                            '快取 ${formatDecimalBytes(stats.tempCacheBytes)} / '
                            '${formatDecimalBytes(stats.tempLimitBytes)}',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '重新整理',
                    onPressed: _busy ? null : _reload,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: <Widget>[
                  SegmentedButton<_OfflineSongSort>(
                    segments: const <ButtonSegment<_OfflineSongSort>>[
                      ButtonSegment<_OfflineSongSort>(
                        value: _OfflineSongSort.size,
                        label: Text('大小'),
                      ),
                      ButtonSegment<_OfflineSongSort>(
                        value: _OfflineSongSort.recent,
                        label: Text('最近播放'),
                      ),
                    ],
                    selected: <_OfflineSongSort>{_sort},
                    onSelectionChanged: (selection) {
                      setState(() {
                        _sort = selection.first;
                        final sorted = List<OfflineCachedSongSummary>.from(
                          _songs,
                        );
                        _applySort(sorted);
                        _songs = sorted;
                      });
                    },
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextButton(
                        onPressed: _busy || (stats?.tempCacheBytes ?? 0) == 0
                            ? null
                            : _clearTempCache,
                        child: const Text('清快取'),
                      ),
                      TextButton(
                        onPressed: _busy || _songs.isEmpty
                            ? null
                            : _clearAllData,
                        style: TextButton.styleFrom(
                          foregroundColor: colorScheme.error,
                        ),
                        child: const Text('清空數據'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _songs.isEmpty
                  ? Center(
                      child: Text(
                        '目前沒有離線緩存歌曲',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: _songs.length,
                      itemBuilder: (context, index) {
                        final item = _songs[index];
                        final title = item.song?.title ?? item.songId;
                        final artist = item.song?.artist ?? '未知歌手';
                        final sizeParts = <String>[];
                        if (item.totalDataBytes > 0) {
                          sizeParts.add(
                            '數據 ${formatDecimalBytes(item.totalDataBytes)}',
                          );
                        }
                        if (item.tempCacheBytes > 0) {
                          sizeParts.add(
                            '快取 ${formatDecimalBytes(item.tempCacheBytes)}',
                          );
                        }
                        final qualityBadge = item.quality.isEmpty
                            ? null
                            : offlineQualityLabel(item.quality);

                        return ListTile(
                          leading: Icon(
                            item.hasComplete
                                ? Icons.offline_pin_outlined
                                : Icons.cached_outlined,
                            color: item.hasComplete
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              artist,
                              ?qualityBadge,
                              sizeParts.join(' · '),
                            ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            tooltip: item.isActive ? '播放中' : '刪除',
                            onPressed: _busy || item.isActive
                                ? null
                                : () => _deleteSong(item),
                            icon: Icon(
                              item.isActive
                                  ? Icons.graphic_eq
                                  : Icons.delete_outline,
                              color: item.isActive
                                  ? colorScheme.primary
                                  : colorScheme.error,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
