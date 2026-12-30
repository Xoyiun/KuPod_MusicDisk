import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/cache/sync_cache.dart';

import '../../test_helpers/memory_sync_cache_store.dart';

/// 本目錄每個測試都用全新的記憶體快取：widget 測試的 FakeAsync 等不到
/// 真實檔案 IO，頁面會一直停在讀快取那一步。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() => SyncCache.store = MemorySyncCacheStore());
  await testMain();
}
