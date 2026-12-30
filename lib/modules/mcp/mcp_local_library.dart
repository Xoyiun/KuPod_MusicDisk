import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/mcp/mcp_ports.dart';
import 'package:kupod_musicdisk/providers/library_provider.dart';

/// [McpLocalLibrarySource] 的真实实现：读 LibraryProvider 已装载的本地曲库。
///
/// 只读访问，不触发扫描；工具查詢前以 [ensureLoaded] 還原上次的掃描結果。
class LibraryProviderBackedLocalSource implements McpLocalLibrarySource {
  LibraryProviderBackedLocalSource(this._provider);

  final LibraryProvider _provider;

  @override
  Future<void> ensureLoaded() => _provider.ensureSavedSongsLoaded();

  @override
  List<Song> search(String keyword, {int limit = 10}) =>
      _provider.searchLocal(keyword).take(limit).toList(growable: false);

  @override
  Song? findById(String id) {
    for (final s in _provider.allSongs) {
      if (s.id == id) return s;
    }
    return null;
  }
}
