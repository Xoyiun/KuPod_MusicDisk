import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/models/song.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import 'media_notification_service.dart';

/// vivo 原子随身听（vivomusicmix）列表快照推送与点播回调。
///
/// 岛（com.vivo.musicwidgetmix）在能力位放行后，会经 MediaBrowserServiceCompat
/// 绑定取三棵列表树（岛面板标签为「播放列表 / 收藏列表 / 下载列表」；
/// 本 App 对应「当前队列 / 云端收藏 / 本地音乐」）。原生侧只读内存快照，
/// 由本类把 Dart 侧三份列表（去抖 + 内容指纹去重 + 条数上限）推送过去；
/// 同时承接岛端点播回调，按 `<来源>:<songId>` 稳定寻址回播。
///
/// v40 修复（第六轮独立审查）：
/// - attach 改为"换绑"语义：重复 attach 会先摘旧监听再绑新 provider，引擎重建
///   （AppViewState 重建窗口）后不再推送陈旧数据，也不阻止旧 provider 回收；
/// - 补 dispose 路径（去抖 Timer 取消、监听摘除、点播回调置空）；
/// - 内容指纹去重：三棵树的 id 串没变就不推（对齐 FmWidgetSync 的闸门）；
/// - 本地列表截断（[_localCap]）：设备级媒体库可达数千首，全量推送会把 UI
///   isolate 与原生主线程都拖住；岛分页每页 50，截断不影响浏览体验；
/// - 标题统一 [Song.displayName]（与 App 其它展示点一致，剥离 .mp3 等后缀）；
/// - payload 带 [Song.id]：原生 media id 用稳定键寻址，不受队列插删漂移影响；
/// - 本地樹按需載入：有控制端（岛／手錶／車機）真的瀏覽本地清單時，原生側才
///   回呼 [LibraryProvider.ensureSavedSongsLoaded]，載入後推送並通知對方刷新。
///   啟動時不讀，避免解析整個曲庫佔住主執行緒。
class VivoMixSync {
  VivoMixSync._();

  static final VivoMixSync instance = VivoMixSync._();

  /// 本地列表推送上限（对齐岛端分页深度；避免全库过通道）。
  static const int _localCap = 500;

  PlayerProvider? _player;
  FavoritesProvider? _favorites;
  LibraryProvider? _library;
  Timer? _debounce;
  (int, int, int)? _lastPayloadFingerprint;

  /// v50：最近一次成功推送的状态（循环模式、红心、当前曲 id、队列索引）。
  /// v64：曲目 id 也在内——两首都已收藏时红心不变，但换曲仍要重推。
  (int, bool?, String?, int)? _lastState;

  /// App 首帧后调用（provider 均已创建）；重复调用为换绑（引擎重建场景）。
  void attach({
    required PlayerProvider player,
    required FavoritesProvider favorites,
    required LibraryProvider library,
  }) {
    _detachListeners();
    _player = player;
    _favorites = favorites;
    _library = library;
    player.addListener(_schedule);
    favorites.addListener(_schedule);
    library.addListener(_schedule);
    MediaNotificationService.onVivoMixPlay = _handleVivoMixPlay;
    MediaNotificationService.onVivoMixPlayMode = _handleVivoMixPlayMode;
    // MD3Music fork v64：岛 ❤️ 收藏（目标态）回调。
    MediaNotificationService.onVivoMixRating = _handleVivoMixRating;
    MediaNotificationService.onVivoMixLocalRequested = _handleLocalRequested;
    debugPrint('[VivoMixSync] attach: player=${player.hashCode} '
        'fav=${favorites.hashCode} lib=${library.hashCode}');
    // MD3Music fork v65：收藏树同样主动拉云端「我喜欢」整表——FavoritesProvider
    // 的 _favorites 只装 App 内点过红心的歌（云端收藏仅同步 id 集合），不主动拉
    // 就会表现为岛上"收藏列表"只有测试收藏的那几首（真机 21 首只显示 1 首）。
    unawaited(favorites.loadCloudFavoriteSongs());
    _schedule();
  }

  /// App 退出/引擎重建时解绑（app.dart 的 dispose 会调用）。
  void dispose() {
    _detachListeners();
    _debounce?.cancel();
    _debounce = null;
    _player = null;
    _favorites = null;
    _library = null;
    if (MediaNotificationService.onVivoMixPlay == _handleVivoMixPlay) {
      MediaNotificationService.onVivoMixPlay = null;
    }
    if (MediaNotificationService.onVivoMixPlayMode == _handleVivoMixPlayMode) {
      MediaNotificationService.onVivoMixPlayMode = null;
    }
    // MD3Music fork v64: 收藏回调同样要摘干净（换绑/引擎重建不留旧闭包）。
    if (MediaNotificationService.onVivoMixRating == _handleVivoMixRating) {
      MediaNotificationService.onVivoMixRating = null;
    }
    if (MediaNotificationService.onVivoMixLocalRequested ==
        _handleLocalRequested) {
      MediaNotificationService.onVivoMixLocalRequested = null;
    }
  }

  /// 控制端瀏覽了本地清單：載入後由 [LibraryProvider] 的通知觸發推送。
  void _handleLocalRequested() {
    final library = _library;
    if (library != null) unawaited(library.ensureSavedSongsLoaded());
  }

  void _detachListeners() {
    _player?.removeListener(_schedule);
    _favorites?.removeListener(_schedule);
    _library?.removeListener(_schedule);
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _push);
  }

  void _push() {
    final player = _player;
    final favorites = _favorites;
    final library = _library;
    if (player == null || favorites == null || library == null) return;
    // 先列表后状态：状态里的队列索引必须落在新队列上。
    unawaited(_pushLists(player, favorites, library));
    unawaited(_pushState(player, favorites));
  }

  Future<void> _pushLists(
    PlayerProvider player,
    FavoritesProvider favorites,
    LibraryProvider library,
  ) async {
    final currentSongs = player.playlist;
    // MD3Music fork v65：收藏树 = 云端「我喜欢」整表 + App 内红心（按 id 去重），
    // 不能直接用 favorites.favorites（那只有 App 内点过红心的歌）。
    final favoriteSongs = favorites.favoritesForBridge;
    final localSongs = library.allSongs.take(_localCap).toList(growable: false);

    // v51：冷启动队列/收藏未恢复时的全空快照不推——岛会先拉到空树显示
    // "暂无歌曲"，队列就绪的下一份推送又刷回（真机实测偶现抖动）。
    if (currentSongs.isEmpty && favoriteSongs.isEmpty && localSongs.isEmpty) {
      return;
    }
    // 三棵树的内容未变就不推（高频 notify 下免重复编码/IPC）。
    final payload = (
      fingerprint(currentSongs),
      fingerprint(favoriteSongs),
      fingerprint(localSongs),
    );
    if (payload == _lastPayloadFingerprint) return;
    debugPrint('[VivoMixSync] push: current=${currentSongs.length} '
        'fav=${favoriteSongs.length} local=${localSongs.length}');
    final delivered = await MediaNotificationService.updateVivoMixLists(
      current: currentSongs.map(_toMap).toList(growable: false),
      favorites: favoriteSongs.map(_toMap).toList(growable: false),
      local: localSongs.map(_toMap).toList(growable: false),
      currentIndex: player.currentIndex,
    );
    // 送达才记账，失败的快照下次照常重推。
    if (delivered) _lastPayloadFingerprint = payload;
  }

  /// v50：状态回显（循环模式 + 当前曲红心 + 队列索引）——值没变就不推。
  Future<void> _pushState(
    PlayerProvider player,
    FavoritesProvider favorites,
  ) async {
    final loopMode = player.roomPlayModeValue;
    final song = player.currentSong;
    final songId = song?.id;
    final isFav = song == null ? null : favorites.isFavoriteSong(song);
    final currentIndex = player.currentIndex;
    final state = (loopMode, isFav, songId, currentIndex);
    if (state == _lastState) return;
    final delivered = await MediaNotificationService.updateVivoMixState(
      loopMode: loopMode,
      isFav: isFav,
      currentIndex: currentIndex,
    );
    if (delivered) _lastState = state;
  }

  /// 覆盖 [_toMap] 下发的全部字段：标题、封面等后补的信息变了也要重推。
  @visibleForTesting
  static int fingerprint(List<Song> songs) => Object.hashAll(
        songs.map(
          (s) => Object.hash(
            s.id,
            s.displayName,
            s.artist,
            s.album,
            s.artworkUri,
            s.duration,
          ),
        ),
      );

  Map<String, dynamic> _toMap(Song song) => {
        'id': song.id,
        'title': song.displayName,
        'artist': song.artist,
        'album': song.album,
        'artworkUri': song.artworkUri,
        'durationMs': song.duration.inMilliseconds,
      };

  /// 岛端点播：media id 两种口径——`<来源>:<songId>`（收藏/本地树）或
  /// `title|artist`（当前播放树，v41 起与岛高亮匹配口径一致）。按来源找 Song
  /// 后交 PlayerProvider 播放；找不到则放弃（快照未覆盖的条目宁可无响应也不
  /// 模糊匹配错歌）。
  /// v61：**game 改队列定位**——`title|artist` 树本来就是当前队列的镜像，点哪
  /// 首就 `playSongAt` 定位到队列下标；此前用 `playSong` 的"单击列表单播"语义
  /// 会把整个队列替换成 [song]，播放列表瞬间只剩一首（v60 真机实测）。收藏/
  /// 本地树仍是"把这首歌播起来"的语义，队列不在当前队列里则照旧 playSong。
  Future<void> _handleVivoMixPlay(String mediaId) async {
    final player = _player;
    final favorites = _favorites;
    final library = _library;
    debugPrint('[CardLyricLink] vivoMixPlay: $mediaId');
    if (player == null || favorites == null || library == null) return;

    Song? song;
    final sep = mediaId.indexOf(':');
    final hasKnownPrefix = sep > 0 &&
        (mediaId.startsWith('queue:') ||
            mediaId.startsWith('fav:') ||
            mediaId.startsWith('local:'));
    var fromCurrentTree = false;
    if (hasKnownPrefix) {
      final source = mediaId.substring(0, sep);
      final songId = mediaId.substring(sep + 1);
      switch (source) {
        case 'queue':
          song = player.playlist.where((s) => s.id == songId).firstOrNull;
          fromCurrentTree = true;
        case 'fav':
          // v65：收藏树含云端整表，必须在同一份合并视图里反查，否则云端收藏的歌
          // 点播必然"找不到"（favorites.favorites 里没有它们）。
          song = favorites.favoritesForBridge
              .where((s) => s.id == songId)
              .firstOrNull;
        case 'local':
          // 控制端可能還留著上次執行時的清單，這時曲庫尚未載入。
          await library.ensureSavedSongsLoaded();
          song = library.allSongs.where((s) => s.id == songId).firstOrNull;
      }
    } else {
      // `title|artist` 口径：与岛识别"正在播放"的身份一致。
      final pipe = mediaId.indexOf('|');
      if (pipe <= 0 || pipe + 1 >= mediaId.length) return;
      final title = mediaId.substring(0, pipe);
      final artist = mediaId.substring(pipe + 1);
      song = player.playlist
          .where((s) => s.displayName == title && s.artist == artist)
          .firstOrNull;
      fromCurrentTree = true;
    }
    if (song == null) {
      debugPrint('[CardLyricLink] vivoMixPlay: no match for $mediaId');
      return;
    }
    debugPrint('[CardLyricLink] vivoMixPlay: play ${song.displayName}');
    if (fromCurrentTree) {
      // 当前队列镜像：定位下标播放，不替换队列。
      final index = player.playlist.indexWhere((s) => s.id == song!.id);
      if (index >= 0) {
        await player.playSongAt(index);
        // v63：起播后主动刷新岛列表——列表内容没变时岛不会自己重渲染，
        // 高亮停在旧项要等 3~5 秒（真机实测）。刷新一次让高亮立即跟随。
        unawaited(MediaNotificationService.refreshVivoMixChildren());
        return;
      }
      // 队列定位失败（快照与队列漂移）：退回单播保证"至少能播"。
    }
    await player.playSong(song);
    // v63：同上（收藏/本地树点播也把岛列表刷新到最新高亮状态）。
    unawaited(MediaNotificationService.refreshVivoMixChildren());
  }

  /// MD3Music fork v64: 岛 heart 收藏（目标态）。
  ///
  /// 直接用 provider，不经 navigator 上下文：App 未起界面时（只有后台引擎）
  /// 走 UI 上下文那条链取不到 provider，表现为岛上点红心毫无反应。
  /// 用 toggleFavorite（而不是 removeFavorite）：toggle 会同步酷狗云端
  /// 「我喜欢」歌单，取消收藏也要删云端记录，removeFavorite 只动本地库。
  Future<void> _handleVivoMixRating(bool favorite) async {
    final player = _player;
    final favorites = _favorites;
    if (player == null || favorites == null) return;
    final song = player.currentSong;
    if (song == null) return;
    final isFav = favorites.isFavoriteSong(song);
    if (isFav == favorite) return; // 已是目标态，无需变更
    debugPrint('[VivoMixSync] vivoMixRating: favorite=$favorite song=${song.id}');
    await favorites.toggleFavorite(song);
  }

  /// v45：岛循环模式切换（1=列表 / 2=单曲 / 3=随机）→ setLoopMode/setShuffle。
  Future<void> _handleVivoMixPlayMode(int mode) async {
    final player = _player;
    if (player == null) return;
    debugPrint('[CardLyricLink] vivoMixPlayMode: $mode');
    switch (mode) {
      case 3:
        await player.setLoopMode(AppLoopMode.all);
        await player.setShuffle(true);
      case 2:
        await player.setShuffle(false);
        await player.setLoopMode(AppLoopMode.one);
      default:
        await player.setShuffle(false);
        await player.setLoopMode(AppLoopMode.all);
    }
  }
}
