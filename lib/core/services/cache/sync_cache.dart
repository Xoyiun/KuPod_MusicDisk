import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 雲端同步資料的緩存（正式環境放在系統緩存目錄，可隨時清除後重新拉取）。
class SyncCache {
  SyncCache._();

  static const _legacyPrefixes = [
    'listen_stats_history_cache_v1_',
    'listen_stats_ranking_cache_v1_',
    'vip_month_record_cache_v1_',
    'fav_lists_',
  ];
  static bool _legacyRemoved = false;

  /// 實際儲存位置。widget 測試的 FakeAsync 等不到真實檔案 IO，需換成記憶體版。
  @visibleForTesting
  static SyncCacheStore store = FileSyncCacheStore();

  /// 刪除舊版寫在 SharedPreferences 裡的資料。
  static Future<void> _removeLegacy() async {
    if (_legacyRemoved) return;
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (_legacyPrefixes.any(key.startsWith)) await prefs.remove(key);
    }
    _legacyRemoved = true;
  }

  static Future<String?> read(String key) async {
    await _removeLegacy();
    return store.read(key);
  }

  static Future<void> write(String key, String value) =>
      store.write(key, value);

  static Future<void> remove(String key) => store.remove(key);

  static Future<void> clear() => store.clear();
}

/// [SyncCache] 的儲存後端。
abstract interface class SyncCacheStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
  Future<void> clear();
}

/// 每個鍵一個檔案，放在系統緩存目錄的 `kupod_sync/`。
class FileSyncCacheStore implements SyncCacheStore {
  int _seq = 0;

  Future<Directory> _dir() async {
    final base = await getApplicationCacheDirectory();
    return Directory('${base.path}/kupod_sync');
  }

  Future<File> _file(String key) async =>
      File('${(await _dir()).path}/${Uri.encodeComponent(key)}.json');

  @override
  Future<String?> read(String key) async {
    final file = await _file(key);
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String key, String value) async {
    final file = await _file(key);
    await file.parent.create(recursive: true);
    // 先寫暫存檔再改名，避免中途被殺留下半份 JSON。
    final tmp = File('${file.path}.${_seq++}.tmp');
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<void> remove(String key) async {
    final file = await _file(key);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> clear() async {
    final dir = await _dir();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
