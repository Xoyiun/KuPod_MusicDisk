import 'package:flutter/widgets.dart';

import '../../../data/models/song.dart';
import '../../../services/kugou_api/kugou_api_client.dart';
import '../../../services/kugou_api/kugou_models.dart';
import '../../../utils/playlist_write_payload.dart';
import '../../playlist/playlist_songs_loader.dart';

/// 歌单备份或还原失败的原因，可直接显示给用户。
class PlaylistBackupException implements Exception {
  const PlaylistBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 备份里的一张歌单；歌曲按歌单顺序排列。
@immutable
class PlaylistArchive {
  const PlaylistArchive({
    required this.name,
    required this.songs,
    this.collected = false,
    this.isPrivate = false,
    this.gid,
  });

  final String name;
  final List<Song> songs;

  /// 收藏别人的歌单；false 为自建（含「我喜欢」）。
  final bool collected;
  final bool isPrivate;

  /// 原歌单的酷狗编号，只有收藏的歌单需要它才能重新收藏。
  ///
  /// 编号里有建立者的用户 ID，所以自建歌单不记录。
  final String? gid;

  /// CSV 以外的歌单资料，写进备份的清单。
  Map<String, Object?> toJson() => {
    'name': name,
    'collected': collected,
    'private': isPrivate,
    if (collected) 'gid': gid,
  };

  factory PlaylistArchive.fromJson(
    Map<dynamic, dynamic> json,
    List<Song> songs,
  ) => PlaylistArchive(
    name: json['name'] as String,
    collected: json['collected'] as bool,
    isPrivate: json['private'] as bool,
    gid: json['gid'] as String?,
    songs: songs,
  );
}

/// 备份与还原时用到的账号歌单操作；失败一律抛出异常。
abstract class PlaylistAccount {
  bool get isLoggedIn;

  /// 账号里的歌单，不含收藏的专辑。
  Future<List<KugouPlaylistBrief>> list();
  bool isCollected(KugouPlaylistBrief playlist);

  /// 歌单的全部歌曲；只取到一部分时视为失败。
  Future<List<Song>> songs(BuildContext context, KugouPlaylistBrief playlist);

  /// 建立自建歌单，返回可写入的 listid；响应里没有时为 null。
  Future<String?> create(String name, {required bool isPrivate});
  Future<void> collect(PlaylistArchive playlist);
  Future<void> add(String listId, String data);

  /// 把自建歌单排成 [hashes] 的顺序。
  Future<void> reorder(String listId, List<String> hashes);
}

class KugouPlaylistAccount implements PlaylistAccount {
  final KugouApiClient _api = KugouApiClient();

  @override
  bool get isLoggedIn => _api.isLoggedIn;

  @override
  Future<List<KugouPlaylistBrief>> list() async {
    final data = (await _api.getAllUserPlaylists(noCache: true))?['data'];
    if (data is! Map) throw const PlaylistBackupException('无法读取歌单列表，请检查网络');
    return [
      for (final row in data['info'] as List)
        KugouPlaylistBrief.fromJson(Map<String, dynamic>.from(row as Map)),
    ]..removeWhere((playlist) => playlist.source == 2);
  }

  @override
  bool isCollected(KugouPlaylistBrief playlist) {
    final creator = playlist.listCreateUserid;
    return creator != null && creator.isNotEmpty
        ? creator != _api.userid
        : playlist.type != 0;
  }

  @override
  Future<List<Song>> songs(
    BuildContext context,
    KugouPlaylistBrief playlist,
  ) async {
    final result = await PlaylistSongsLoader.fetch(
      context,
      playlist.toPlaylist(),
    );
    // 接口出错时也可能回传空列表，要和歌单标示的数量对照。
    if (!result.apiSucceeded ||
        !result.isComplete ||
        (result.songs.isEmpty && playlist.songCount > 0)) {
      throw PlaylistBackupException('歌单「${playlist.name}」的歌曲没有读取完整');
    }
    return result.songs;
  }

  @override
  Future<String?> create(String name, {required bool isPrivate}) async {
    final result = _check(
      await _api.createPlaylist(name, isPri: isPrivate ? 1 : 0),
    );
    final data = result['data'];
    if (data is! Map) return null;
    final id = '${data['listid'] ?? data['list_id'] ?? ''}';
    return id.isEmpty || id == '0' ? null : id;
  }

  @override
  Future<void> collect(PlaylistArchive playlist) async => _check(
    await _api.createPlaylist(
      playlist.name,
      type: 1,
      globalCollectionId: playlist.gid,
    ),
  );

  @override
  Future<void> add(String listId, String data) async =>
      _check(await _api.addPlaylistTracks(listId, data));

  @override
  Future<void> reorder(String listId, List<String> hashes) async {
    final current = await _api.getPlaylistTrackOrder(listId);
    final rank = {for (final (i, hash) in hashes.indexed) hash: i};
    final indexed = current.songs.indexed.toList()
      ..sort((a, b) {
        final byRank = (rank[a.$2.id] ?? hashes.length).compareTo(
          rank[b.$2.id] ?? hashes.length,
        );
        return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
      });
    await _api.savePlaylistTrackOrder(current, [
      for (final (_, song) in indexed) song,
    ]);
  }

  /// 上游业务失败时也可能回 200，要看响应内容。
  static Map<String, dynamic> _check(Map<String, dynamic>? result) {
    if (result != null &&
        (result['status'] == 1 || result['error_code'] == 0)) {
      return result;
    }
    final message = '${result?['msg'] ?? ''}';
    throw PlaylistBackupException(message.isEmpty ? '酷狗没有接受请求' : message);
  }
}

/// 为备份里的每张歌单找出账号里对应的一张，没有则为 null。
///
/// 收藏的歌单比对编号，自建的比对名称；账号里的每张只对应一次。
List<KugouPlaylistBrief?> matchPlaylists(
  PlaylistAccount account,
  List<PlaylistArchive> archives,
  List<KugouPlaylistBrief> playlists,
) {
  final rest = [...playlists];
  return [
    for (final archive in archives)
      if (rest.indexWhere(
            (playlist) => archive.collected
                ? archive.gid != null && archive.gid == playlistGid(playlist)
                : !account.isCollected(playlist) &&
                      archive.name == playlist.name,
          )
          case final index)
        index < 0 ? null : rest.removeAt(index),
  ];
}

/// 收藏的歌单取原歌单的编号。
String? playlistGid(KugouPlaylistBrief playlist) {
  for (final gid in [playlist.listCreateGid, playlist.globalCollectionId]) {
    if (gid != null && gid.isNotEmpty) return gid;
  }
  return null;
}

/// 还原一张歌单，返回加入的歌曲数与顺序是否还原。
///
/// [existing] 是账号里对应的自建歌单，只补上缺少的歌曲，不删除也不调整顺序；
/// 中途失败后再导入一次即可补完。
Future<({int added, bool ordered})> restorePlaylist(
  BuildContext context,
  PlaylistAccount account,
  PlaylistArchive archive, {
  KugouPlaylistBrief? existing,
}) async {
  if (archive.collected) {
    if (existing == null) {
      if (archive.gid == null) {
        throw const PlaylistBackupException('备份里没有原歌单的编号');
      }
      await account.collect(archive);
    }
    return (added: 0, ordered: true);
  }
  final saved = existing == null
      ? const <String>{}
      : {
          for (final song in await account.songs(context, existing))
            song.id.toLowerCase(),
        };
  final missing = <String, Song>{
    for (final song in archive.songs)
      if (!saved.contains(song.id.toLowerCase()))
        song.id.toLowerCase(): song.copyWith(
          // 逗号与竖线是加歌请求的分隔符。
          title: song.title.replaceAll(',', '，').replaceAll('|', '｜'),
        ),
  };
  final listId =
      existing?.listId ??
      await account.create(archive.name, isPrivate: archive.isPrivate) ??
      await _findCreated(account, archive.name);
  // 顺序提交：同时写入同一张歌单会互相覆盖。
  for (final data in buildTrackAddBatches(missing.values.toList())) {
    await account.add(listId, data);
  }
  var ordered = true;
  if (existing == null && missing.length > 1) {
    try {
      await account.reorder(listId, missing.keys.toList());
    } catch (error) {
      debugPrint('[Backup] 还原歌单顺序失败: $error');
      ordered = false;
    }
  }
  return (added: missing.length, ordered: ordered);
}

Future<String> _findCreated(PlaylistAccount account, String name) async {
  for (final playlist in await account.list()) {
    if (playlist.name == name &&
        !account.isCollected(playlist) &&
        playlist.listId.isNotEmpty) {
      return playlist.listId;
    }
  }
  throw const PlaylistBackupException('歌单已建立，但找不到它的编号，请再导入一次');
}
