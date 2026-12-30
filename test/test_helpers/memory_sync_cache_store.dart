import 'package:kupod_musicdisk/core/services/cache/sync_cache.dart';

/// 記憶體版同步快取：不碰檔案系統，在 FakeAsync 下也能完成。
class MemorySyncCacheStore implements SyncCacheStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);

  @override
  Future<void> clear() async => values.clear();
}
