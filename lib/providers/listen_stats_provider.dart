import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../core/services/cache/sync_cache.dart';
import '../data/models/song.dart';
import '../data/repositories/settings_repository.dart';
import '../services/kugou_api/kugou_api_client.dart';
import '../services/kugou_api/kugou_models.dart';

/// 云端听歌统计的跨页状态源。
///
/// **数据源 = 云端播放历史，排行由历史条目聚合派生**。读取数据源由
/// 设置项 `settings_play_history_read_source` 决定（独立于上传通道）：
/// - `concept`（默认）：概念版 `/youth/playhistory/get`（与概念版上传双向同步）；
/// - `standard`：旧版 `/user/history`。
///
/// 为什么不用 listenservice 榜单（`/user/listen`）：2026-10-11 实机核对确认
/// 它不消费 `/playhistory/upload` 的上传 —— 周榜恒空、全量榜快照停在
/// `data_date: 2024xxxx` 且 `listen_count` 全为 1。而同一账号的
/// `/user/history` 有 100+ 条带完整歌曲信息（`songs[].info{}`）、`pc`
/// 累计次数与 `ot` 播放时间的真实记录（含官方 App 的收听），故排行/统计
/// 统一由历史派生：口径与「听歌记录云端统一」写入路径完全一致，
/// 且天然跨设备（官方端写入的记录同样计入）。
///
/// 供三处共用：播放历史页「云端历史」Tab、听歌排行页、听歌统计页。
/// 与 KugouProvider 联动（app.dart 的 ChangeNotifierProxyProvider）：
/// 登录态/账号变化时清空缓存，防止跨账号串状态。
class ListenStatsProvider extends ChangeNotifier {
  ListenStatsProvider() {
    // 启动即同步读一次读取源，保证历史页首次 build 的按钮显示正确。
    // ignore: discarded_futures
    _syncReadSource();
    _initConnectivityWatch();
  }

  static const String _historyCachePrefix = 'listen_stats_history_cache_v1';
  static const String _rankingCachePrefix = 'listen_stats_ranking_cache_v1';

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _wasOnline = true;
  bool _historyCacheRestored = false;
  final Map<int, bool> _rankingCacheRestored = {0: false, 1: false};

  void _initConnectivityWatch() {
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        final online = results.any((r) => r != ConnectivityResult.none);
        if (!_wasOnline && online && _lastLoggedIn) {
          // 离线恢复上线时自动刷新历史与时光机排行
          // ignore: discarded_futures
          loadHistory(force: true);
          // ignore: discarded_futures
          loadRanking(0, force: true);
          // ignore: discarded_futures
          loadRanking(1, force: true);
        }
        _wasOnline = online;
      });
    } catch (_) {
      // 测试环境或平台无 connectivity 通道时忽略
    }
  }

  String? _historyCacheKey() {
    final uid = _lastUserid?.trim() ?? '';
    if (uid.isEmpty) return null;
    return _historyCacheKeyOf(uid, _historyReadSource);
  }

  static String _historyCacheKeyOf(String userid, String source) =>
      '${_historyCachePrefix}_${userid}_$source';

  /// 只读本机已有的云端历史缓存，不发起网络请求；没有缓存时返回空列表。
  static Future<List<KugouHistoryEntry>> readCachedHistory({
    required String userid,
    required String source,
  }) async {
    final uid = userid.trim();
    if (uid.isEmpty) return const [];
    final raw = await SyncCache.read(_historyCacheKeyOf(uid, source));
    if (raw == null || raw.isEmpty) return const [];
    final decoded = jsonDecode(raw);
    return decoded is Map ? _decodeHistoryEntries(decoded) : const [];
  }

  static List<KugouHistoryEntry> _decodeHistoryEntries(
    Map<dynamic, dynamic> decoded,
  ) {
    final rawEntries = decoded['entries'];
    if (rawEntries is! List) return const [];
    final entries = <KugouHistoryEntry>[];
    for (final item in rawEntries) {
      if (item is! Map) continue;
      final songMap = item['song'];
      if (songMap is! Map) continue;
      final song = Song.fromJson(Map<String, dynamic>.from(songMap));
      final ts = (item['ts'] is num) ? (item['ts'] as num).toInt() : 0;
      final pc = (item['pc'] is num) ? (item['pc'] as num).toInt() : 0;
      entries.add(
        KugouHistoryEntry(song: song, timestampSec: ts, playCount: pc),
      );
    }
    return entries;
  }

  String? _rankingCacheKey(int type) {
    final uid = _lastUserid?.trim() ?? '';
    if (uid.isEmpty) return null;
    return '${_rankingCachePrefix}_${uid}_${type == 1 ? 1 : 0}';
  }

  Future<void> _restoreHistoryCacheIfNeeded() async {
    if (_historyLoaded || _historyCacheRestored) return;
    _historyCacheRestored = true;
    final key = _historyCacheKey();
    if (key == null) return;
    try {
      final raw = await SyncCache.read(key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final entries = _decodeHistoryEntries(decoded);
      if (entries.isEmpty) return;
      _historyEntries = entries;
      _historyNextBp = decoded['nextBp'] as String?;
      _historySyncBp = decoded['syncBp'] as String?;
      _historyPagesFetched =
          (decoded['pages'] is num) ? (decoded['pages'] as num).toInt() : 1;
      _historyLoaded = true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveHistoryCache() async {
    final key = _historyCacheKey();
    if (key == null) return;
    try {
      final payload = jsonEncode({
        'entries': [
          for (final e in _historyEntries)
            {
              'song': e.song.toJson(),
              'ts': e.timestampSec,
              'pc': e.playCount,
            },
        ],
        'nextBp': _historyNextBp,
        'syncBp': _historySyncBp,
        'pages': _historyPagesFetched,
      });
      await SyncCache.write(key, payload);
    } catch (_) {}
  }

  Future<void> _restoreRankingCacheIfNeeded(int type) async {
    final t = type == 1 ? 1 : 0;
    final bucket = _bucketOf(t);
    if (bucket.loaded || (_rankingCacheRestored[t] ?? false)) return;
    _rankingCacheRestored[t] = true;
    final key = _rankingCacheKey(t);
    if (key == null) return;
    try {
      final raw = await SyncCache.read(key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final rawSongs = decoded['songs'];
      if (rawSongs is! List) return;
      final songs = <KugouRankedSong>[];
      for (final item in rawSongs) {
        if (item is! Map) continue;
        final songMap = item['song'];
        if (songMap is! Map) continue;
        final song = Song.fromJson(Map<String, dynamic>.from(songMap));
        final pc = item['pc'] is num ? (item['pc'] as num).toInt() : null;
        songs.add(KugouRankedSong(song: song, playCount: pc));
      }
      if (songs.isEmpty) return;
      bucket.songs
        ..clear()
        ..addAll(songs);
      bucket.dataDate = decoded['dataDate'] as String?;
      bucket.serverTimeSec = decoded['serverTimeSec'] is num
          ? (decoded['serverTimeSec'] as num).toInt()
          : null;
      bucket.loaded = true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveRankingCache(int type) async {
    final t = type == 1 ? 1 : 0;
    final key = _rankingCacheKey(t);
    if (key == null) return;
    final bucket = _bucketOf(t);
    try {
      final payload = jsonEncode({
        'songs': [
          for (final r in bucket.songs)
            {'song': r.song.toJson(), 'pc': r.playCount},
        ],
        'dataDate': bucket.dataDate,
        'serverTimeSec': bucket.serverTimeSec,
      });
      await SyncCache.write(key, payload);
    } catch (_) {}
  }

  String get historyReadSource => _historyReadSource;

  bool get historyReadSourceIsConcept =>
      _historyReadSource == SettingsRepository.playHistoryReadSourceConcept;

  /// 切换读取数据源（概念版 ⇄ 酷狗音乐）：持久化并清空缓存，随后由调用方
  /// （或 loadHistory）按新源重新拉取。
  Future<String> switchHistorySource() async {
    final current = await _settingsRepository.getPlayHistoryReadSource();
    final next = current == SettingsRepository.playHistoryReadSourceStandard
        ? SettingsRepository.playHistoryReadSourceConcept
        : SettingsRepository.playHistoryReadSourceStandard;
    await _settingsRepository.setPlayHistoryReadSource(next);
    _historyReadSource = next;
    reset();
    return next;
  }

  /// 读取设置里的读取源；若与当前不同则清空缓存并返回 true（调用方按强制
  /// 刷新处理）。外部改动 prefs（或切换后）都能被感知。
  Future<bool> _syncReadSource() async {
    final source = await _settingsRepository.getPlayHistoryReadSource();
    if (source == _historyReadSource) return false;
    _historyReadSource = source;
    _clearData();
    return true;
  }
  /// 排行/统计聚合最多翻取的历史页数（每页 100 条，3 页 = 300 首）。
  ///
  /// 越深越全但越慢；300 首对个人排行/歌手聚合已足够（官方账号常见
  /// 历史总条数在几百量级），且单页响应含完整歌曲信息、体积不小。
  static const int rankingMaxHistoryPages = 3;

  /// 最近一周窗口（秒）。
  static const int recentWeekSeconds = 7 * 24 * 3600;

  final KugouApiClient _apiClient = KugouApiClient();
  final SettingsRepository _settingsRepository = SettingsRepository();

  /// 当前历史读取数据源（默认概念版）；UI 按钮据此显示当前源。
  String _historyReadSource = SettingsRepository.playHistoryReadSourceConcept;

  /// 数据请求代次：切换数据源/清空缓存时自增，旧代次的迟到响应直接丢弃，
  /// 防止旧源的条目/错误写回新源的状态。
  int _fetchEpoch = 0;

  final Map<int, _RankingBucket> _rankings = {
    0: _RankingBucket(),
    1: _RankingBucket(),
  };

  /// 已成功翻取的历史页数（排行深度控制用）。
  int _historyPagesFetched = 0;

  List<KugouHistoryEntry> _historyEntries = [];
  String? _historyNextBp;
  /// 概念版持久化增量同步断点（即使 `has_more == 0` 也保留）。
  String? _historySyncBp;
  bool _historyLoading = false;
  bool _historyLoaded = false;
  Object? _historyError;
  Future<void>? _historyInFlight;

  // 登录态跟踪：isLoggedIn 或 userid 翻转（登录/登出/换号）即清空缓存。
  bool _lastLoggedIn = false;
  String? _lastUserid;

  /// 由 app.dart 在 KugouProvider 通知时同步（非公开 API，UI 不直接调用）。
  void syncLoginState({required bool loggedIn, String? userid}) {
    if (_lastLoggedIn == loggedIn && _lastUserid == userid) return;
    _lastLoggedIn = loggedIn;
    _lastUserid = userid;
    reset();
    if (loggedIn && userid != null && userid.isNotEmpty) {
      // ignore: discarded_futures
      _restoreHistoryCacheIfNeeded();
      // ignore: discarded_futures
      _restoreRankingCacheIfNeeded(0);
      // ignore: discarded_futures
      _restoreRankingCacheIfNeeded(1);
    }
  }

  // ---- 排行（概念版听歌时光机 `/youth/listen/rank` → `listenservice /v3/get_list`）----

  List<KugouRankedSong> rankingSongs(int type) =>
      List.unmodifiable(_bucketOf(type).songs);

  bool isLoadingRanking(int type) => _bucketOf(type).loading;

  bool isRankingLoaded(int type) => _bucketOf(type).loaded;

  Object? rankingError(int type) => _bucketOf(type).error;

  /// 上游榜单统计快照日期（格式化后，如 `2026-12-21`）。
  String? rankingDataDate(int type) => _bucketOf(type).dataDate;

  /// 上游服务器时间戳（秒，取自 `data.servertime`）。
  int? rankingServerTimeSec(int type) => _bucketOf(type).serverTimeSec;

  /// 拉取概念版听歌时光机排行（0=最近一周，1=全部累计）。
  ///
  /// [force] true 时强制重新请求；false 时复用缓存。
  Future<void> loadRanking(int type, {bool force = false}) async {
    final t = type == 1 ? 1 : 0;
    final bucket = _bucketOf(t);
    if (!force) {
      if (!bucket.loaded) await _restoreRankingCacheIfNeeded(t);
      if (bucket.loaded) return;
      if (bucket.inFlight != null) return bucket.inFlight!;
    }
    if (bucket.inFlight != null) return bucket.inFlight!;
    final future = _doFetchRanking(t);
    bucket.inFlight = future;
    return future;
  }

  Future<void> _doFetchRanking(int type) async {
    final epoch = _fetchEpoch;
    final bucket = _bucketOf(type);
    bucket.loading = true;
    bucket.error = null;
    notifyListeners();
    try {
      final resp = await _apiClient.getYouthListenRanking(type: type);
      if (epoch != _fetchEpoch) return;
      final ranking = resp == null
          ? null
          : KugouListenRanking.fromJson(resp, type: type);
      if (ranking == null || !ranking.ok) {
        bucket.error = Exception(ranking == null ? '时光机排行请求失败' : '时光机排行返回错误');
      } else {
        bucket.songs
          ..clear()
          ..addAll(ranking.songs);
        bucket.dataDate = ranking.formattedDataDate;
        bucket.serverTimeSec = ranking.serverTimeSec;
        bucket.loaded = true;
        // ignore: discarded_futures
        _saveRankingCache(type);
      }
    } catch (e) {
      if (epoch == _fetchEpoch) bucket.error = e;
    } finally {
      if (epoch == _fetchEpoch) {
        bucket.loading = false;
        bucket.inFlight = null;
        notifyListeners();
      }
    }
  }

  /// 翻取历史页直到满足排行深度（或没有更多页/拉取出错）。
  Future<void> _ensureHistoryPages({required bool force}) async {
    if (force) {
      await _doFetchHistory(force: true);
      // force 重拉只取第一页：此后按需继续翻页
    } else if (!_historyLoaded) {
      await _doFetchHistory(force: false);
    }
    while (_historyError == null &&
        _historyNextBp != null &&
        _historyNextBp!.isNotEmpty &&
        _historyPagesFetched < rankingMaxHistoryPages) {
      await _doFetchHistory(force: false);
    }
  }

  /// 由历史条目聚合出排行（按曲聚合：同曲取 pc 最大值与最新 ot）。
  ///
  /// - 全部累计（type 1）：按累计次数（pc）降序；
  /// - 最近一周（type 0）：仅保留 ot 在 7 天窗口内的曲目，同样按 pc 降序。
  void _rebuildRankings() {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final byId = <String, ({KugouHistoryEntry entry, int pc, int ot})>{};
    for (final e in _historyEntries) {
      final id = e.song.id;
      if (id.isEmpty) continue;
      final prev = byId[id];
      // pc = 该曲累计播放次数（服务端保持 max），缺失按 1 次计
      final pc = e.playCount > 0 ? e.playCount : 1;
      final ot = e.timestampSec;
      if (prev == null) {
        byId[id] = (entry: e, pc: pc, ot: ot);
      } else {
        // 同曲合并：pc 取最大（服务端保持 max），ot 取最新
        byId[id] = (
          entry: ot >= prev.ot ? e : prev.entry,
          pc: pc > prev.pc ? pc : prev.pc,
          ot: ot > prev.ot ? ot : prev.ot,
        );
      }
    }
    final all = byId.values.toList()
      ..sort((a, b) {
        final byPc = b.pc.compareTo(a.pc);
        return byPc != 0 ? byPc : b.ot.compareTo(a.ot);
      });
    _bucketOf(1).songs
      ..clear()
      ..addAll(
        all.map(
          (r) => KugouRankedSong(song: r.entry.song, playCount: r.pc),
        ),
      );
    final weekCutoff = nowSec - recentWeekSeconds;
    _bucketOf(0).songs
      ..clear()
      ..addAll(
        all
            .where((r) => r.ot >= weekCutoff)
            .map(
              (r) => KugouRankedSong(song: r.entry.song, playCount: r.pc),
            ),
      );
  }

  _RankingBucket _bucketOf(int type) => _rankings[type == 1 ? 1 : 0]!;

  // ---- 最近听歌历史（/user/history，bp 翻页）----

  List<KugouHistoryEntry> get historyEntries =>
      List.unmodifiable(_historyEntries);

  bool get historyLoading => _historyLoading;

  bool get historyLoaded => _historyLoaded;

  Object? get historyError => _historyError;

  bool get historyHasMore =>
      _historyLoaded && _historyNextBp != null && _historyNextBp!.isNotEmpty;

  /// 拉取第一页（已加载过且非强制时复用缓存）。
  Future<void> loadHistory({bool force = false}) async {
    if (await _syncReadSource()) {
      force = true;
      notifyListeners();
    }
    if (!force) {
      if (!_historyLoaded) await _restoreHistoryCacheIfNeeded();
      if (_historyLoaded) return;
      final f = _historyInFlight;
      if (f != null) return f;
    }
    if (_historyInFlight != null) return _historyInFlight!;
    final future = _doFetchHistory(force: force);
    _historyInFlight = future;
    return future;
  }

  /// 加载下一页（bp 游标翻页；无游标时为空操作）。
  Future<void> loadMoreHistory() async {
    if (await _syncReadSource()) {
      notifyListeners();
      return loadHistory(force: true);
    }
    if (_historyLoading || !_historyLoaded || !historyHasMore) {
      return;
    }
    if (_historyInFlight != null) return _historyInFlight!;
    final future = _doFetchHistory(force: false);
    _historyInFlight = future;
    return future;
  }

  /// 概念版 `/youth/playhistory/get` 单次同步拉取的最大页数（防游标异常死循环）。
  static const int _conceptSyncMaxPages = 20;

  Future<void> _doFetchHistory({required bool force}) async {
    final epoch = _fetchEpoch;
    final source = _historyReadSource;
    final isConcept = source == SettingsRepository.playHistoryReadSourceConcept;
    _historyLoading = true;
    _historyError = null;
    notifyListeners();
    try {
      if (isConcept && (force || !_historyLoaded)) {
        // 概念版 bp 为增量同步断点：若缓存已有记录与断点，仅拉取断点之后的新增/变更
        // 并按歌曲 ID 合并；否则从头拉齐后统一按播放时间降序排序。
        final bool incremental =
            _historyEntries.isNotEmpty &&
            _historySyncBp != null &&
            _historySyncBp!.isNotEmpty;
        final collected = <KugouHistoryEntry>[];
        final seenBps = <String>{};
        String? bp = incremental ? _historySyncBp : null;
        if (bp != null) seenBps.add(bp);
        String? latestSyncBp = _historySyncBp;
        int pages = 0;
        String? nextBp;
        while (pages < _conceptSyncMaxPages) {
          final resp = await _apiClient.getYouthHistory(bp: bp);
          if (epoch != _fetchEpoch) return;
          final snapshot =
              resp == null ? null : KugouHistorySnapshot.fromJson(resp);
          if (snapshot == null || !snapshot.ok) {
            if (pages == 0) {
              _historyError =
                  Exception(snapshot == null ? '历史请求失败' : '历史业务失败');
              if (force && !incremental) {
                _historyEntries.clear();
                _historyNextBp = null;
                _historyPagesFetched = 0;
              }
              return;
            }
            nextBp = bp;
            break;
          }
          if (snapshot.rawBp != null && snapshot.rawBp!.isNotEmpty) {
            latestSyncBp = snapshot.rawBp;
          }
          collected.addAll(snapshot.entries);
          pages += 1;
          final candidate = snapshot.nextBp;
          if (snapshot.entries.isEmpty ||
              candidate == null ||
              candidate.isEmpty ||
              !seenBps.add(candidate)) {
            nextBp = null;
            break;
          }
          bp = candidate;
          nextBp = candidate;
        }
        if (incremental) {
          _mergeHistoryEntries(collected);
        } else {
          _historyEntries
            ..clear()
            ..addAll(collected);
        }
        _sortHistoryByTimeDesc();
        _historySyncBp = latestSyncBp;
        _historyPagesFetched = incremental ? _historyPagesFetched + pages : pages;
        _historyNextBp = nextBp;
        _historyLoaded = true;
        // ignore: discarded_futures
        _saveHistoryCache();
        return;
      }

      final bp = force ? null : _historyNextBp;
      final resp = isConcept
          ? await _apiClient.getYouthHistory(bp: bp)
          : await _apiClient.getUserHistory(bp: bp);
      if (epoch != _fetchEpoch) return; // 已被切换数据源/重置淘汰
      final snapshot =
          resp == null ? null : KugouHistorySnapshot.fromJson(resp);
      if (snapshot == null || !snapshot.ok) {
        _historyError = Exception(snapshot == null ? '历史请求失败' : '历史业务失败');
        if (force) {
          _historyEntries.clear();
          _historyNextBp = null;
          _historyPagesFetched = 0;
        }
      } else {
        if (force) {
          _historyEntries.clear();
          _historyPagesFetched = 0;
        }
        _historyEntries.addAll(snapshot.entries);
        // 云端返回顺序**不保证按时间**（2026-10-11 实机核对：100 条里 ot
        // 逆序 15 次、当天记录散落在各处；官方 App 也是客户端自行排序）。
        // 客户端统一按播放时间降序排列，保证「最近播放」视图符合直觉。
        _sortHistoryByTimeDesc();
        _historyPagesFetched += 1;
        _historyNextBp = snapshot.nextBp;
        _historyLoaded = true;
        // 上游没给游标、游标未前进或本页为空都视为无更多页
        if (snapshot.entries.isEmpty || snapshot.nextBp == bp) {
          _historyNextBp = null;
        }
        // ignore: discarded_futures
        _saveHistoryCache();
      }
    } catch (e) {
      if (epoch == _fetchEpoch) _historyError = e;
    } finally {
      if (epoch == _fetchEpoch) {
        _historyLoading = false;
        _historyInFlight = null;
        notifyListeners();
      }
    }
  }

  /// 增量合并新拉取的历史记录（按歌曲 ID 去重：时间取最新、次数取最大）。
  void _mergeHistoryEntries(List<KugouHistoryEntry> incoming) {
    if (incoming.isEmpty) return;
    final byId = <String, KugouHistoryEntry>{};
    for (final e in _historyEntries) {
      if (e.song.id.isNotEmpty) byId[e.song.id] = e;
    }
    for (final e in incoming) {
      final id = e.song.id;
      if (id.isEmpty) continue;
      final prev = byId[id];
      if (prev == null) {
        byId[id] = e;
      } else {
        final latest = e.timestampSec >= prev.timestampSec ? e : prev;
        final maxPc = e.playCount > prev.playCount ? e.playCount : prev.playCount;
        byId[id] = KugouHistoryEntry(
          song: latest.song,
          timestampSec: latest.timestampSec,
          playCount: maxPc,
        );
      }
    }
    _historyEntries = byId.values.toList();
  }

  /// 按播放时间（ot）降序稳定排序；无时间戳（0）沉底。
  /// 服务端顺序不可依赖（见 [_doFetchHistory] 注释），客户端统一排序。
  void _sortHistoryByTimeDesc() {
    if (_historyEntries.length < 2) return;
    // Dart List.sort 不稳定：带原始下标做 tiebreak，同时间戳保持页内原序
    final decorated = <(int, KugouHistoryEntry)>[
      for (var i = 0; i < _historyEntries.length; i++)
        (i, _historyEntries[i]),
    ];
    decorated.sort((a, b) {
      final byTime = b.$2.timestampSec.compareTo(a.$2.timestampSec);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });
    _historyEntries
      ..clear()
      ..addAll(decorated.map((e) => e.$2));
  }

  /// 统计页聚合（全云端，一条计算路径）。数据不足时各维度返回空结构。
  ListenStatsAggregate aggregate() => computeListenStats(
        weekSongs: rankingSongs(0),
        allTimeSongs: rankingSongs(1),
        historyEntries: _historyEntries,
      );

  /// 清空全部数据缓存（不通知）并作废在途请求；读取源保持不变。
  void _clearData() {
    _fetchEpoch += 1;
    for (final b in _rankings.values) {
      b.clear();
    }
    _historyEntries = [];
    _historyNextBp = null;
    _historySyncBp = null;
    _historyPagesFetched = 0;
    _historyLoading = false;
    _historyLoaded = false;
    _historyError = null;
    _historyInFlight = null;
    _historyCacheRestored = false;
    _rankingCacheRestored[0] = false;
    _rankingCacheRestored[1] = false;
  }

  /// 清空全部缓存（登录/登出/换号、切换读取数据源时触发）。
  void reset() {
    _clearData();
    notifyListeners();
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }
}

class _RankingBucket {
  final List<KugouRankedSong> songs = [];
  bool loading = false;
  bool loaded = false;
  Object? error;
  String? dataDate;
  int? serverTimeSec;
  Future<void>? inFlight;

  void clear() {
    songs.clear();
    loading = false;
    loaded = false;
    error = null;
    dataDate = null;
    serverTimeSec = null;
    inFlight = null;
  }
}

// ==================== 统计页聚合（纯函数，可单测） ====================

/// 统计页的总览聚合结果。全云端口径：
/// - 总览卡：排行 TOP120 的播放次数合计（上游只回前 120，卡片副标题注明口径）；
/// - 7 天柱状图 / 时段偏好：最近历史条目的播放时间聚合（响应无时间戳时
///   [historyTimeAvailable] 为 false，UI 降级隐藏）；
/// - 歌手/歌曲/专辑 TOP：全部累计排行（type 1）聚合。
class ListenStatsAggregate {
  /// 本周（最近一周 TOP120）：总播放次数 / 歌曲数。
  final int weekTotalPlays;
  final int weekSongCount;

  /// 全部累计（TOP120）：总播放次数 / 歌曲数。
  final int totalPlays;
  final int totalSongCount;

  /// 常听歌手 TOP（全部累计聚合，按次数降序，最多 6）。
  final List<ListenStatsArtist> topArtists;

  /// 高频歌曲 TOP（全部累计前 6，已按次数降序）。
  final List<KugouRankedSong> topSongs;

  /// 最常回访专辑（全部累计聚合第一名；无可解析专辑时 null）。
  final ListenStatsAlbum? topAlbum;

  /// 最近 7 天（含今天，旧→新）每天播放条数（来自最近历史的时间聚合）。
  final List<ListenStatsDay> last7Days;

  /// 时段偏好 4 桶播放条数（凌晨 0-6 / 上午 6-12 / 下午 12-18 / 夜晚 18-24）。
  final List<int> timeBuckets;

  /// 最近历史是否携带可用时间戳（false 时柱状图/时段降级隐藏）。
  final bool historyTimeAvailable;

  /// 参与时间聚合的历史条数（UI 标注口径「基于最近 N 条」）。
  final int historySampleCount;

  const ListenStatsAggregate({
    this.weekTotalPlays = 0,
    this.weekSongCount = 0,
    this.totalPlays = 0,
    this.totalSongCount = 0,
    this.topArtists = const [],
    this.topSongs = const [],
    this.topAlbum,
    this.last7Days = const [],
    this.timeBuckets = const [],
    this.historyTimeAvailable = false,
    this.historySampleCount = 0,
  });
}

/// 聚合后的歌手条目（同名合并；[plays] 为次数加权，[songCount] 为去重歌曲数）。
class ListenStatsArtist {
  final String name;
  final int plays;
  final int songCount;

  /// 该歌手名下第一首能解析出歌手 id 的歌曲的 id（跳歌手页用，可空）。
  final String? artistId;

  const ListenStatsArtist({
    required this.name,
    required this.plays,
    required this.songCount,
    this.artistId,
  });
}

/// 聚合后的专辑条目。
class ListenStatsAlbum {
  final String name;
  final int plays;
  final int songCount;

  const ListenStatsAlbum({
    required this.name,
    required this.plays,
    required this.songCount,
  });
}

/// 7 天柱状图的单日数据。
class ListenStatsDay {
  final DateTime day;

  /// 当天最近历史条数（口径=历史记录条数，非精确播放次数）。
  final int plays;

  const ListenStatsDay({required this.day, required this.plays});
}

/// 聚合入口：排行两份 + 最近历史 → [ListenStatsAggregate]。纯函数无副作用。
ListenStatsAggregate computeListenStats({
  required List<KugouRankedSong> weekSongs,
  required List<KugouRankedSong> allTimeSongs,
  required List<KugouHistoryEntry> historyEntries,
}) {
  int sumPlays(List<KugouRankedSong> songs) {
    var total = 0;
    for (final s in songs) {
      total += s.playCount ?? 0;
    }
    return total;
  }

  // 歌手聚合：多位歌手连写按分隔符拆开分别计（与播放页跳歌手同一套拆分规则）
  final artistPlays = <String, int>{};
  final artistSongs = <String, Set<String>>{};
  final artistIds = <String, String>{};
  final albumPlays = <String, int>{};
  final albumSongs = <String, Set<String>>{};
  for (final ranked in allTimeSongs) {
    final song = ranked.song;
    final weight = ranked.playCount ?? 1;
    for (final name in splitSongArtistNames(song.artist)) {
      artistPlays[name] = (artistPlays[name] ?? 0) + weight;
      (artistSongs[name] ??= {}).add(song.id);
      final aid = song.artistId;
      if (aid != null && aid.isNotEmpty && !artistIds.containsKey(name)) {
        artistIds[name] = aid;
      }
    }
    final album = song.album.trim();
    if (album.isNotEmpty) {
      albumPlays[album] = (albumPlays[album] ?? 0) + weight;
      (albumSongs[album] ??= {}).add(song.id);
    }
  }
  final topArtists = artistPlays.entries
      .toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final artists = topArtists
      .take(6)
      .map(
        (e) => ListenStatsArtist(
          name: e.key,
          plays: e.value,
          songCount: artistSongs[e.key]?.length ?? 0,
          artistId: artistIds[e.key],
        ),
      )
      .toList();

  ListenStatsAlbum? topAlbum;
  if (albumPlays.isNotEmpty) {
    final entries = albumPlays.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final first = entries.first;
    topAlbum = ListenStatsAlbum(
      name: first.key,
      plays: first.value,
      songCount: albumSongs[first.key]?.length ?? 0,
    );
  }

  // 高频歌曲：上游本就按次数降序，这里兜底再排一次（null 沉底）
  final topSongs = allTimeSongs.toList()
    ..sort((a, b) => (b.playCount ?? -1).compareTo(a.playCount ?? -1));

  // 时间维度：来自最近历史的时间戳（今天 0 点为锚，往回 7 天）
  final today = DateTime.now();
  final todayStart = DateTime(today.year, today.month, today.day);
  final days = List<ListenStatsDay>.generate(
    7,
    (i) => ListenStatsDay(
      day: todayStart.subtract(Duration(days: 6 - i)),
      plays: 0,
    ),
  );
  // 时段 4 桶：凌晨 0-6 / 上午 6-12 / 下午 12-18 / 夜晚 18-24
  final buckets = List<int>.filled(4, 0);
  var timedCount = 0;
  for (final entry in historyEntries) {
    final ts = entry.timestampSec;
    if (ts <= 0) continue;
    timedCount++;
    final dt = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    final dayStart = DateTime(dt.year, dt.month, dt.day);
    final diff = todayStart.difference(dayStart).inDays;
    if (diff >= 0 && diff < 7) {
      days[6 - diff] = ListenStatsDay(day: days[6 - diff].day, plays: days[6 - diff].plays + 1);
    }
    buckets[dt.hour ~/ 6] += 1;
  }

  return ListenStatsAggregate(
    weekTotalPlays: sumPlays(weekSongs),
    weekSongCount: weekSongs.length,
    totalPlays: sumPlays(allTimeSongs),
    totalSongCount: allTimeSongs.length,
    topArtists: artists,
    topSongs: topSongs.take(6).toList(),
    topAlbum: topAlbum,
    last7Days: days,
    timeBuckets: buckets,
    historyTimeAvailable: timedCount > 0,
    historySampleCount: timedCount,
  );
}
