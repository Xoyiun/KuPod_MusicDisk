import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show Database, OpenDatabaseOptions;

import '../../../data/db/listen_stats_db.dart' show ensureDbFactory;
import '../../../data/models/song.dart';
import '../../../services/kugou_api/kugou_models.dart';

const int kOfflinePartialCacheLimitBytes = 2 * 1024 * 1024 * 1024;

@immutable
class CacheByteRange {
  const CacheByteRange(this.start, this.end);

  final int start;
  final int end;

  int get length => end - start;
}

@immutable
class OfflineAudioCacheEntry {
  const OfflineAudioCacheEntry({
    required this.songId,
    required this.quality,
    required this.filePath,
    required this.partPath,
    required this.fileSize,
    required this.totalBytes,
    required this.ranges,
    required this.lastPlayedAt,
    required this.songJson,
    required this.upstreamUrl,
    required this.isComplete,
  });

  final String songId;
  final String quality;
  final String filePath;
  final String partPath;
  final int fileSize;
  final int? totalBytes;
  final List<CacheByteRange> ranges;
  final int lastPlayedAt;
  final String? songJson;
  final String? upstreamUrl;
  final bool isComplete;

  bool covers(int start, int end) =>
      ranges.any((range) => range.start <= start && range.end >= end);
}

class OfflineCacheStore {
  OfflineCacheStore({String? databasePath, String? cacheDirectoryPath})
    : _databasePathOverride = databasePath,
      _cacheDirectoryPathOverride = cacheDirectoryPath;

  static final OfflineCacheStore instance = OfflineCacheStore();

  final String? _databasePathOverride;
  final String? _cacheDirectoryPathOverride;
  final Set<String> _activeKeys = <String>{};
  final Map<String, Set<String>> _activeKeysBySong = <String, Set<String>>{};
  final Map<String, RandomAccessFile> _partHandles =
      <String, RandomAccessFile>{};
  Database? _database;
  Future<Database>? _openFuture;
  Future<void>? _initializeFuture;

  Future<void> initialize() {
    return _initializeFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    if (kIsWeb) {
      throw UnsupportedError('Offline audio cache is not available on Web.');
    }
    final directory = Directory(await cacheDirectoryPath());
    await directory.create(recursive: true);
    await _open();
    await enforcePartialCacheLimit();
  }

  Future<String> cacheDirectoryPath() async {
    final override = _cacheDirectoryPathOverride;
    if (override != null) return override;
    final support = await getApplicationSupportDirectory();
    return '${support.path}${Platform.pathSeparator}offline_cache';
  }

  Future<String> _databasePath() async {
    final override = _databasePathOverride;
    if (override != null) return override;
    final directory = await cacheDirectoryPath();
    return '$directory${Platform.pathSeparator}offline_cache.db';
  }

  Future<Database> _open() {
    final current = _database;
    if (current != null) return Future<Database>.value(current);
    return _openFuture ??= _openDatabase();
  }

  Future<Database> _openDatabase() async {
    try {
      await ensureDbFactory();
      final path = await _databasePath();
      await Directory(File(path).parent.path).create(recursive: true);
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(version: 1, onCreate: _createSchema),
      );
      _database = db;
      return db;
    } catch (_) {
      _openFuture = null;
      rethrow;
    }
  }

  Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE offline_audio_cache (
        song_id TEXT NOT NULL,
        quality TEXT NOT NULL,
        file_path TEXT NOT NULL,
        part_path TEXT NOT NULL,
        file_size INTEGER NOT NULL DEFAULT 0,
        total_bytes INTEGER,
        ranges_json TEXT NOT NULL DEFAULT '[]',
        last_played_at INTEGER NOT NULL,
        song_json TEXT,
        upstream_url TEXT,
        state TEXT NOT NULL,
        PRIMARY KEY (song_id, quality)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_offline_audio_state_lru '
      'ON offline_audio_cache(state, last_played_at)',
    );
    await db.execute('''
      CREATE TABLE offline_cache_assets (
        song_id TEXT NOT NULL,
        asset_type TEXT NOT NULL,
        file_path TEXT,
        data_json TEXT,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (song_id, asset_type)
      )
    ''');
  }

  Future<OfflineAudioCacheEntry?> getEntry(
    String songId,
    String quality, {
    bool touch = true,
  }) async {
    final db = await _open();
    final rows = await db.query(
      'offline_audio_cache',
      where: 'song_id = ? AND quality = ?',
      whereArgs: <Object?>[songId, quality],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final entry = _entryFromRow(rows.first);
    if (touch) {
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.update(
        'offline_audio_cache',
        <String, Object?>{'last_played_at': now},
        where: 'song_id = ? AND quality = ?',
        whereArgs: <Object?>[songId, quality],
      );
      return OfflineAudioCacheEntry(
        songId: entry.songId,
        quality: entry.quality,
        filePath: entry.filePath,
        partPath: entry.partPath,
        fileSize: entry.fileSize,
        totalBytes: entry.totalBytes,
        ranges: entry.ranges,
        lastPlayedAt: now,
        songJson: entry.songJson,
        upstreamUrl: entry.upstreamUrl,
        isComplete: entry.isComplete,
      );
    }
    return entry;
  }

  Future<String?> findCompleteAudioPath(String songId, String quality) async {
    final entry = await getEntry(songId, quality);
    if (entry == null || !entry.isComplete) return null;
    final file = File(entry.filePath);
    if (!await file.exists()) {
      final db = await _open();
      await db.delete(
        'offline_audio_cache',
        where: 'song_id = ? AND quality = ?',
        whereArgs: <Object?>[songId, quality],
      );
      return null;
    }
    final length = await file.length();
    if (entry.totalBytes == null || length != entry.totalBytes) {
      await file.delete();
      final db = await _open();
      await db.delete(
        'offline_audio_cache',
        where: 'song_id = ? AND quality = ?',
        whereArgs: <Object?>[songId, quality],
      );
      return null;
    }
    return entry.filePath;
  }

  Future<List<Song>> listCachedSongs() async {
    final db = await _open();
    final rows = await db.query(
      'offline_audio_cache',
      columns: const <String>['song_id', 'song_json'],
      where: 'state = ? AND song_json IS NOT NULL',
      whereArgs: const <Object?>['complete'],
      orderBy: 'last_played_at DESC',
    );
    final seen = <String>{};
    final songs = <Song>[];
    for (final row in rows) {
      final songId = row['song_id']! as String;
      if (!seen.add(songId)) continue;
      final raw = row['song_json']! as String;
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) {
        throw FormatException('Cached song data is not a JSON object: $songId');
      }
      songs.add(Song.fromJson(json));
    }
    return songs;
  }

  Future<({String path, String quality})?> findCompleteAudioSource(
    String songId,
    String preferredQuality,
  ) async {
    final preferredPath = await findCompleteAudioPath(songId, preferredQuality);
    if (preferredPath != null) {
      return (path: preferredPath, quality: preferredQuality);
    }

    final db = await _open();
    final rows = await db.query(
      'offline_audio_cache',
      columns: const <String>['quality'],
      where: 'song_id = ? AND state = ?',
      whereArgs: <Object?>[songId, 'complete'],
      orderBy: 'last_played_at DESC',
    );
    for (final row in rows) {
      final quality = row['quality']! as String;
      if (quality == preferredQuality) continue;
      final path = await findCompleteAudioPath(songId, quality);
      if (path != null) return (path: path, quality: quality);
    }
    return null;
  }

  Future<OfflineAudioCacheEntry> ensurePartial(
    String songId,
    String quality, {
    String? songJson,
    String? upstreamUrl,
  }) async {
    final existing = await getEntry(songId, quality, touch: false);
    if (existing != null) {
      if (existing.isComplete) {
        throw StateError('Cannot write a completed audio cache entry.');
      }
      if (songJson != null && existing.songJson == null) {
        final db = await _open();
        await db.update(
          'offline_audio_cache',
          <String, Object?>{'song_json': songJson},
          where: 'song_id = ? AND quality = ?',
          whereArgs: <Object?>[songId, quality],
        );
      }
      return existing;
    }
    final directory = await cacheDirectoryPath();
    final key = _cacheKey(songId, quality);
    final base =
        '$directory${Platform.pathSeparator}audio'
        '${Platform.pathSeparator}$key';
    await Directory(File(base).parent.path).create(recursive: true);
    final db = await _open();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('offline_audio_cache', <String, Object?>{
      'song_id': songId,
      'quality': quality,
      'file_path': '$base${_audioExtension(upstreamUrl)}',
      'part_path': '$base.part',
      'file_size': 0,
      'total_bytes': null,
      'ranges_json': '[]',
      'last_played_at': now,
      'song_json': songJson,
      'upstream_url': upstreamUrl,
      'state': 'partial',
    });
    return (await getEntry(songId, quality, touch: false))!;
  }

  Future<void> setUpstreamUrl(
    String songId,
    String quality,
    String upstreamUrl, {
    String? songJson,
  }) async {
    final entry = await getEntry(songId, quality, touch: false);
    if (entry == null) {
      await ensurePartial(
        songId,
        quality,
        songJson: songJson,
        upstreamUrl: upstreamUrl,
      );
      return;
    }
    final basePath = entry.partPath.substring(
      0,
      entry.partPath.length - '.part'.length,
    );
    final nextFilePath = '$basePath${_audioExtension(upstreamUrl)}';
    if (entry.filePath != nextFilePath && entry.isComplete) {
      final currentFile = File(entry.filePath);
      if (await currentFile.exists()) {
        final nextFile = File(nextFilePath);
        await nextFile.parent.create(recursive: true);
        if (await nextFile.exists()) await nextFile.delete();
        await currentFile.rename(nextFilePath);
      }
    }
    final db = await _open();
    await db.update(
      'offline_audio_cache',
      <String, Object?>{
        'upstream_url': upstreamUrl,
        'file_path': nextFilePath,
        if (songJson != null) 'song_json': songJson,
      },
      where: 'song_id = ? AND quality = ? AND state = ?',
      whereArgs: <Object?>[
        songId,
        quality,
        entry.isComplete ? 'complete' : 'partial',
      ],
    );
  }

  Future<void> discardPartial(String songId, String quality) async {
    final entry = await getEntry(songId, quality, touch: false);
    if (entry == null || entry.isComplete) return;
    if (_activeKeys.contains(_key(songId, quality))) {
      throw StateError('Cannot discard an active partial audio cache.');
    }
    final file = File(entry.partPath);
    if (await file.exists()) await file.delete();
    final db = await _open();
    await db.delete(
      'offline_audio_cache',
      where: 'song_id = ? AND quality = ? AND state = ?',
      whereArgs: <Object?>[songId, quality, 'partial'],
    );
  }

  Future<File> partialFile(
    String songId,
    String quality, {
    String? songJson,
  }) async {
    final entry = await ensurePartial(songId, quality, songJson: songJson);
    final file = File(entry.partPath);
    if (!await file.exists()) await file.create(recursive: true);
    return file;
  }

  Future<RandomAccessFile> openPartForWrite(
    String songId,
    String quality, {
    String? songJson,
  }) async {
    final key = _key(songId, quality);
    final open = _partHandles[key];
    if (open != null) return open;
    final entry = await ensurePartial(songId, quality, songJson: songJson);
    final file = File(entry.partPath);
    final backup = File('${entry.partPath}.resume');
    await file.parent.create(recursive: true);
    if (await backup.exists()) {
      if (await file.exists()) await file.delete();
    } else if (await file.exists()) {
      await file.rename(backup.path);
    }
    final handle = await file.open(mode: FileMode.write);
    if (await backup.exists()) {
      await for (final chunk in backup.openRead()) {
        await handle.writeFrom(chunk);
      }
      await handle.flush();
      await backup.delete();
    }
    _partHandles[key] = handle;
    return handle;
  }

  Future<void> closePartHandle(String songId, String quality) async {
    final handle = _partHandles.remove(_key(songId, quality));
    if (handle != null) await handle.close();
  }

  Future<void> resetPartialData(String songId, String quality) async {
    await closePartHandle(songId, quality);
    final entry = await getEntry(songId, quality, touch: false);
    if (entry == null || entry.isComplete) return;
    await File(entry.partPath).writeAsBytes(const <int>[], flush: true);
    final db = await _open();
    await db.update(
      'offline_audio_cache',
      <String, Object?>{
        'file_size': 0,
        'total_bytes': null,
        'ranges_json': '[]',
        'last_played_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'song_id = ? AND quality = ? AND state = ?',
      whereArgs: <Object?>[songId, quality, 'partial'],
    );
  }

  Future<void> recordRange(
    String songId,
    String quality, {
    required int start,
    required int end,
    required int totalBytes,
    String? songJson,
  }) async {
    if (start < 0 || end <= start || totalBytes <= 0 || end > totalBytes) {
      throw RangeError('Invalid cache byte range [$start, $end) / $totalBytes');
    }
    final entry = await ensurePartial(songId, quality, songJson: songJson);
    if (entry.totalBytes != null && entry.totalBytes != totalBytes) {
      throw StateError(
        'Upstream total changed for $songId/$quality '
        '(${entry.totalBytes} != $totalBytes).',
      );
    }
    final ranges = _mergeRanges(<CacheByteRange>[
      ...entry.ranges,
      CacheByteRange(start, end),
    ]);
    final file = File(entry.partPath);
    final size = await file.exists() ? await file.length() : 0;
    final db = await _open();
    await db.update(
      'offline_audio_cache',
      <String, Object?>{
        'file_size': size,
        'total_bytes': totalBytes,
        'ranges_json': jsonEncode(
          ranges.map((range) => <int>[range.start, range.end]).toList(),
        ),
        'last_played_at': DateTime.now().millisecondsSinceEpoch,
        if (songJson != null) 'song_json': songJson,
      },
      where: 'song_id = ? AND quality = ? AND state = ?',
      whereArgs: <Object?>[songId, quality, 'partial'],
    );
  }

  Future<bool> promoteIfComplete(String songId, String quality) async {
    final entry = await getEntry(songId, quality, touch: false);
    if (entry == null || entry.isComplete || entry.totalBytes == null) {
      return entry?.isComplete ?? false;
    }
    if (!entry.ranges.any(
      (range) => range.start == 0 && range.end >= entry.totalBytes!,
    )) {
      return false;
    }
    final part = File(entry.partPath);
    if (!await part.exists() || await part.length() != entry.totalBytes) {
      throw FileSystemException(
        'Partial cache is not complete on disk',
        entry.partPath,
      );
    }
    await closePartHandle(songId, quality);
    final completed = File(entry.filePath);
    if (await completed.exists()) await completed.delete();
    await part.rename(entry.filePath);
    try {
      final db = await _open();
      await db.update(
        'offline_audio_cache',
        <String, Object?>{
          'file_size': entry.totalBytes,
          'ranges_json': jsonEncode(<List<int>>[
            <int>[0, entry.totalBytes!],
          ]),
          'state': 'complete',
          'last_played_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'song_id = ? AND quality = ?',
        whereArgs: <Object?>[songId, quality],
      );
    } catch (_) {
      await File(entry.filePath).rename(entry.partPath);
      rethrow;
    }
    return true;
  }

  Future<void> markActive(String songId, String quality) async {
    final entry = await getEntry(songId, quality, touch: false);
    if (entry?.isComplete ?? false) return;
    if (entry == null) await ensurePartial(songId, quality);
    final key = _key(songId, quality);
    _activeKeys.add(key);
    _activeKeysBySong.putIfAbsent(songId, () => <String>{}).add(key);
  }

  Future<void> releaseSong(String songId) async {
    final keys = _activeKeysBySong.remove(songId) ?? const <String>{};
    _activeKeys.removeAll(keys);
    await enforcePartialCacheLimit();
  }

  Future<void> enforcePartialCacheLimit({
    int maxBytes = kOfflinePartialCacheLimitBytes,
  }) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final db = await _open();
    final rows = await db.query(
      'offline_audio_cache',
      columns: <String>['song_id', 'quality', 'part_path', 'file_size'],
      where: 'state = ?',
      whereArgs: const <Object?>['partial'],
      orderBy: 'last_played_at ASC',
    );
    var totalBytes = rows.fold<int>(
      0,
      (total, row) => total + ((row['file_size'] as int?) ?? 0),
    );
    for (final row in rows) {
      if (totalBytes <= maxBytes) break;
      final songId = row['song_id']! as String;
      final quality = row['quality']! as String;
      if (_activeKeys.contains(_key(songId, quality))) continue;
      final partPath = row['part_path']! as String;
      await closePartHandle(songId, quality);
      final file = File(partPath);
      final bytes = file.existsSync() ? await file.length() : 0;
      if (await file.exists()) await file.delete();
      await db.delete(
        'offline_audio_cache',
        where: 'song_id = ? AND quality = ? AND state = ?',
        whereArgs: <Object?>[songId, quality, 'partial'],
      );
      totalBytes -= bytes;
    }
  }

  Future<void> storeArtwork(String songId, String sourceUrl) async {
    final uri = Uri.tryParse(sourceUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw FormatException('Unsupported artwork URL.', sourceUrl);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    final directory = await cacheDirectoryPath();
    final key = _cacheKey(songId, 'artwork');
    final extension = _artworkExtension(uri);
    final path =
        '$directory${Platform.pathSeparator}artwork'
        '${Platform.pathSeparator}$key$extension';
    final temporaryPath = '$path.tmp';
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Artwork request failed with HTTP ${response.statusCode}.',
          uri: uri,
        );
      }
      final file = File(temporaryPath);
      await file.parent.create(recursive: true);
      final sink = file.openWrite();
      await response.pipe(sink);
      if (await File(path).exists()) await File(path).delete();
      await file.rename(path);
      final db = await _open();
      await db.insert('offline_cache_assets', <String, Object?>{
        'song_id': songId,
        'asset_type': 'artwork',
        'file_path': path,
        'data_json': null,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } finally {
      client.close(force: true);
      final temporary = File(temporaryPath);
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<String?> findArtworkPath(String songId) async {
    final db = await _open();
    final rows = await db.query(
      'offline_cache_assets',
      columns: const <String>['file_path'],
      where: 'song_id = ? AND asset_type = ?',
      whereArgs: <Object?>[songId, 'artwork'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final path = rows.first['file_path'] as String?;
    if (path == null || !await File(path).exists()) {
      await db.delete(
        'offline_cache_assets',
        where: 'song_id = ? AND asset_type = ?',
        whereArgs: <Object?>[songId, 'artwork'],
      );
      return null;
    }
    return path;
  }

  Future<void> storeLyric(String songId, KugouLyric lyric) async {
    final db = await _open();
    await db.insert('offline_cache_assets', <String, Object?>{
      'song_id': songId,
      'asset_type': 'lyric',
      'file_path': null,
      'data_json': jsonEncode(<String, Object?>{
        'content': lyric.content,
        'decodedContent': lyric.decodedContent,
        'decodedKrcContent': lyric.decodedKrcContent,
        'translatedContent': lyric.translatedContent,
        'romaContent': lyric.romaContent,
      }),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<KugouLyric?> restoreLyric(String songId) async {
    final db = await _open();
    final rows = await db.query(
      'offline_cache_assets',
      columns: const <String>['data_json'],
      where: 'song_id = ? AND asset_type = ?',
      whereArgs: <Object?>[songId, 'lyric'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final raw = rows.first['data_json'] as String?;
    if (raw == null) return null;
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Cached lyric data is not a JSON object.');
    }
    return KugouLyric(
      content: json['content'] as String? ?? '',
      decodedContent: json['decodedContent'] as String?,
      decodedKrcContent: json['decodedKrcContent'] as String?,
      translatedContent: json['translatedContent'] as String?,
      romaContent: json['romaContent'] as String?,
    );
  }

  Future<void> close() async {
    for (final handle in _partHandles.values.toList()) {
      await handle.close();
    }
    _partHandles.clear();
    final db = _database;
    if (db == null) {
      _openFuture = null;
      _initializeFuture = null;
      return;
    }
    _database = null;
    _openFuture = null;
    _initializeFuture = null;
    await db.close();
  }

  OfflineAudioCacheEntry _entryFromRow(Map<String, Object?> row) {
    final rawRanges = jsonDecode(row['ranges_json']! as String);
    if (rawRanges is! List) {
      throw const FormatException('Cached byte ranges are not a JSON list.');
    }
    final ranges = rawRanges
        .map((item) {
          if (item is! List ||
              item.length != 2 ||
              item[0] is! int ||
              item[1] is! int) {
            throw const FormatException(
              'Cached byte range has an invalid shape.',
            );
          }
          return CacheByteRange(item[0] as int, item[1] as int);
        })
        .toList(growable: false);
    return OfflineAudioCacheEntry(
      songId: row['song_id']! as String,
      quality: row['quality']! as String,
      filePath: row['file_path']! as String,
      partPath: row['part_path']! as String,
      fileSize: row['file_size']! as int,
      totalBytes: row['total_bytes'] as int?,
      ranges: ranges,
      lastPlayedAt: row['last_played_at']! as int,
      songJson: row['song_json'] as String?,
      upstreamUrl: row['upstream_url'] as String?,
      isComplete: row['state'] == 'complete',
    );
  }

  String _cacheKey(String songId, String quality) =>
      sha256.convert(utf8.encode('$songId\u0000$quality')).toString();

  String _audioExtension(String? upstreamUrl) {
    final path = Uri.tryParse(upstreamUrl ?? '')?.path.toLowerCase() ?? '';
    for (final extension in const <String>[
      '.mp3',
      '.flac',
      '.m4a',
      '.m4b',
      '.wav',
      '.aac',
      '.ogg',
      '.opus',
      '.ape',
      '.wma',
    ]) {
      if (path.endsWith(extension)) return extension;
    }
    return '.audio';
  }

  String _key(String songId, String quality) => '$songId\u0000$quality';

  List<CacheByteRange> _mergeRanges(List<CacheByteRange> source) {
    if (source.isEmpty) return const <CacheByteRange>[];
    final sorted = List<CacheByteRange>.from(source)
      ..sort((a, b) => a.start.compareTo(b.start));
    final merged = <CacheByteRange>[];
    var current = sorted.first;
    for (final next in sorted.skip(1)) {
      if (next.start <= current.end) {
        current = CacheByteRange(
          current.start,
          next.end > current.end ? next.end : current.end,
        );
      } else {
        merged.add(current);
        current = next;
      }
    }
    merged.add(current);
    return merged;
  }

  String _artworkExtension(Uri uri) {
    final path = uri.path.toLowerCase();
    for (final extension in const <String>[
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.gif',
    ]) {
      if (path.endsWith(extension)) return extension;
    }
    return '.image';
  }
}
