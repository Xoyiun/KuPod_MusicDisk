import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/core/services/cache/sync_cache.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/providers/listen_stats_provider.dart';

/// 年度回顾读取的云端历史缓存：按账号与读取源隔离，且不发起网络请求。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('cached_history_test');
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  test('只读取指定账号与来源的缓存', () async {
    const song = Song(
      id: 'h1',
      title: '云端歌',
      artist: '歌手',
      album: '',
      duration: Duration(minutes: 3),
    );
    await SyncCache.write(
      'listen_stats_history_cache_v1_7_concept',
      jsonEncode({
        'entries': [
          {'song': song.toJson(), 'ts': 1750000000, 'pc': 4},
        ],
      }),
    );

    final entries = await ListenStatsProvider.readCachedHistory(
      userid: '7',
      source: 'concept',
    );
    expect(entries.single.song.title, '云端歌');
    expect(entries.single.timestampSec, 1750000000);
    expect(entries.single.playCount, 4);

    for (final (userid, source) in [
      ('8', 'concept'),
      ('7', 'standard'),
      ('', 'concept'),
    ]) {
      expect(
        await ListenStatsProvider.readCachedHistory(
          userid: userid,
          source: source,
        ),
        isEmpty,
      );
    }
  });
}
