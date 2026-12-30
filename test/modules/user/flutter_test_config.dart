import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/cache/sync_cache.dart';

import '../../test_helpers/memory_sync_cache_store.dart';

/// 本目錄每個測試共用的環境：
/// - 全新的記憶體快取：widget 測試的 FakeAsync 等不到真實檔案 IO，
///   頁面會一直停在讀快取那一步；
/// - 網路狀態通道替身：多個 Provider 建構時就會訂閱，缺少外掛的錯誤
///   由真實事件迴圈送回，會隨執行環境的時序落進任一斷言。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  setUp(() {
    SyncCache.store = MemorySyncCacheStore();
    messenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });
  await testMain();
}
