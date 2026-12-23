import 'dart:convert';

import '../../core/services/cache/sync_cache.dart';
import '../../services/kugou_api/kugou_models.dart';
import '../models/song.dart';

/// 「我的收藏」与歌单数据的本地文件缓存仓库。
///
/// 存储：全部通过 [SyncCache] 写入系统缓存目录（`getApplicationCacheDirectory()`
/// 下的 `kupod_sync/`），可随「清除缓存」一并清理，不再占用 SharedPreferences。
/// 旧版 SharedPreferences 键名（`fav_lists_*`）由 [SyncCache] 首次读取时自动清理。
class FavoriteListsCache {
  static const String _kPlaylistsV1 = 'fav_lists_playlists_v1';
  static const String _kAlbumsV1 = 'fav_lists_albums_v1';
  static const String _kArtistsV1 = 'fav_lists_artists_v1';
  static const String _kPlaylistSongsIndexV1 = 'fav_lists_playlist_songs_idx_v1';
  static const String _kPlaylistSongsPrefixV1 = 'fav_lists_playlist_songs_v1_';
  static const String _kLastSyncV1 = 'fav_lists_last_sync_v1';

  // 歌单歌曲缓存条目上限，防止单用户歌单过多占用过多缓存空间。
  static const int _maxPlaylistSongsEntries = 200;
  static Future<void> _indexWriteChain = Future<void>.value();

  // ==================== 歌单/专辑 列表 ====================

  static Future<List<KugouPlaylistBrief>> readPlaylists() async {
    return _readList<KugouPlaylistBrief>(
      _kPlaylistsV1,
      (m) => KugouPlaylistBrief.fromJson(m),
    );
  }

  static Future<void> savePlaylists(List<KugouPlaylistBrief> items) async {
    await _writeList(_kPlaylistsV1, items.map((e) => _briefToJson(e)).toList());
  }

  static Future<List<KugouPlaylistBrief>> readAlbums() async {
    return _readList<KugouPlaylistBrief>(
      _kAlbumsV1,
      (m) => KugouPlaylistBrief.fromJson(m),
    );
  }

  static Future<void> saveAlbums(List<KugouPlaylistBrief> items) async {
    await _writeList(_kAlbumsV1, items.map((e) => _briefToJson(e)).toList());
  }

  // ==================== 歌手列表 ====================

  static Future<List<Map<String, dynamic>>> readArtists() async {
    return _readList<Map<String, dynamic>>(_kArtistsV1, (m) => m);
  }

  static Future<void> saveArtists(List<Map<String, dynamic>> items) async {
    await _writeList(_kArtistsV1, items);
  }

  // ==================== 歌单歌曲（按 playlistKey 独立文件） ====================

  static String _playlistSongsKey(String playlistKey) =>
      '$_kPlaylistSongsPrefixV1$playlistKey';

  /// 读取某个歌单的歌曲缓存。playlistKey 与 [PlaylistPage._fetchSongs] 取
  /// `subscribedListId ?? listCreateListid ?? id` 保持一致。
  static Future<List<Song>> readPlaylistSongs(String playlistKey) async {
    try {
      final raw = await SyncCache.read(_playlistSongsKey(playlistKey));
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list
          .map((e) {
            try {
              return Song.fromJson(Map<String, dynamic>.from(e as Map));
            } catch (_) {
              return null;
            }
          })
          .whereType<Song>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 写入某个歌单的歌曲缓存。每个歌单独立存为一个 JSON 文件，避免单次
  /// 写入重新序列化全部歌单。
  static Future<void> savePlaylistSongs(
    String playlistKey,
    List<Song> songs,
  ) async {
    try {
      await SyncCache.write(
        _playlistSongsKey(playlistKey),
        jsonEncode(songs.map((s) => s.toJson()).toList()),
      );
      final update = _indexWriteChain.then((_) async {
        final keys = await _readIndex();
        keys.remove(playlistKey);
        keys.add(playlistKey);
        while (keys.length > _maxPlaylistSongsEntries) {
          final oldest = keys.removeAt(0);
          try {
            await SyncCache.remove(_playlistSongsKey(oldest));
          } catch (_) {}
        }
        await SyncCache.write(_kPlaylistSongsIndexV1, jsonEncode(keys));
      });
      _indexWriteChain = update.catchError((_) {});
      await update;
    } catch (_) {
      // 写入失败忽略
    }
  }

  // ==================== 上次同步时间 ====================

  static Future<DateTime?> readLastSyncTime() async {
    try {
      final raw = await SyncCache.read(_kLastSyncV1);
      if (raw == null || raw.isEmpty) return null;
      final millis = int.tryParse(raw.trim());
      if (millis == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(millis);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveLastSyncTime(DateTime time) async {
    try {
      await SyncCache.write(
        _kLastSyncV1,
        time.millisecondsSinceEpoch.toString(),
      );
    } catch (_) {
      // 忽略
    }
  }

  // ==================== 内部辅助 ====================

  static Future<List<String>> _readIndex() async {
    try {
      final raw = await SyncCache.read(_kPlaylistSongsIndexV1);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<T>> _readList<T>(
    String key,
    T Function(Map<String, dynamic>) parse,
  ) async {
    try {
      final raw = await SyncCache.read(key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map((e) {
            try {
              return parse(Map<String, dynamic>.from(e as Map));
            } catch (_) {
              return null;
            }
          })
          .whereType<T>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeList(
    String key,
    List<Map<String, dynamic>> items,
  ) async {
    try {
      await SyncCache.write(key, jsonEncode(items));
    } catch (_) {
      // 忽略
    }
  }

  /// KugouPlaylistBrief 未自带 toJson，直接构造一份简洁 map，字段集与
  /// fromJson 读取的 key 对齐。
  static Map<String, dynamic> _briefToJson(KugouPlaylistBrief b) {
    return {
      'specialid': b.id,
      'specialname': b.name,
      'imgurl': b.coverUrl,
      'songcount': b.songCount,
      'global_collection_id': b.globalCollectionId,
      if (b.type == 1 && b.source == 2) 'musiclib_id': b.numericId,
      'albumid': b.numericId,
      'listid': b.listId,
      'list_create_userid': b.listCreateUserid,
      'list_create_listid': b.listCreateListid,
      'list_create_gid': b.listCreateGid,
      'type': b.type,
      'source': b.source,
      'intro': b.description,
      'is_pri': b.isPri ? 1 : 0,
      'sort': b.sort,
      'total_ver': b.totalVer,
    };
  }
}
