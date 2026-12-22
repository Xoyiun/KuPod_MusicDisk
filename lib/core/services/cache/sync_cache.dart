import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 雲端同步資料的檔案緩存（放在系統緩存目錄，可隨時清除後重新拉取）。
class SyncCache {
  SyncCache._();

  static const _legacyPrefixes = [
    'listen_stats_history_cache_v1_',
    'listen_stats_ranking_cache_v1_',
    'vip_month_record_cache_v1_',
    'fav_lists_',
  ];
  static bool _legacyRemoved = false;
  static int _seq = 0;

  static Future<Directory> _dir() async {
    final base = await getApplicationCacheDirectory();
    return Directory('${base.path}/kupod_sync');
  }

  static Future<File> _file(String key) async =>
      File('${(await _dir()).path}/${Uri.encodeComponent(key)}.json');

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
    final file = await _file(key);
    return await file.exists() ? file.readAsString() : null;
  }

  static Future<void> write(String key, String value) async {
    final file = await _file(key);
    await file.parent.create(recursive: true);
    // 先寫暫存檔再改名，避免中途被殺留下半份 JSON。
    final tmp = File('${file.path}.${_seq++}.tmp');
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(file.path);
  }

  static Future<void> remove(String key) async {
    final file = await _file(key);
    if (await file.exists()) await file.delete();
  }

  static Future<void> clear() async {
    final dir = await _dir();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
