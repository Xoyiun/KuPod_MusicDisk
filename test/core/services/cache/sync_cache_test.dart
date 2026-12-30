import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/core/services/cache/sync_cache.dart';

/// 正式環境的檔案後端：位置、檔名與清除行為。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory base;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'fav_lists_albums_v1': '[]',
      'unrelated': 'keep',
    });
    base = await Directory.systemTemp.createTemp('sync_cache_test');
    messenger.setMockMethodCallHandler(channel, (_) async => base.path);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    if (await base.exists()) await base.delete(recursive: true);
  });

  test('預設使用檔案後端，寫入緩存目錄且不留暫存檔', () async {
    expect(SyncCache.store, isA<FileSyncCacheStore>());
    expect(await SyncCache.read('a/b'), isNull);

    await SyncCache.write('a/b', 'one');
    await SyncCache.write('a/b', 'two');
    expect(await SyncCache.read('a/b'), 'two');

    final dir = Directory('${base.path}/kupod_sync');
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toList();
    expect(names, hasLength(1));
    expect(File('${dir.path}/a%2Fb.json').readAsStringSync(), 'two');

    await SyncCache.remove('a/b');
    expect(await SyncCache.read('a/b'), isNull);
    await SyncCache.write('c', 'three');
    await SyncCache.clear();
    expect(dir.existsSync(), isFalse);

    // 首次讀取時清掉舊版 SharedPreferences 資料，不動其他鍵。
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'unrelated'});
  });
}
