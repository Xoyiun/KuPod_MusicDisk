import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:md3music/core/services/cache/offline_cache_store.dart';
import 'package:md3music/services/kugou_api/kugou_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDirectory;
  late OfflineCacheStore store;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('offline_cache_test');
    final path = tempDirectory.path;
    store = OfflineCacheStore(
      databasePath: '$path${Platform.pathSeparator}offline_cache.db',
      cacheDirectoryPath: path,
    );
    await store.initialize();
  });

  tearDown(() async {
    await store.close();
    try {
      await tempDirectory.delete(recursive: true);
    } on FileSystemException {
      // Windows may briefly hold SQLite sidecar files after close.
    }
  });

  test('merges written intervals and promotes a complete audio file', () async {
    await store.ensurePartial('song-a', '320');
    final handle = await store.openPartForWrite('song-a', '320');
    await handle.setPosition(0);
    await handle.writeFrom(<int>[1, 2, 3]);
    await handle.flush();
    await store.recordRange(
      'song-a',
      '320',
      start: 0,
      end: 3,
      totalBytes: 6,
    );

    await handle.setPosition(3);
    await handle.writeFrom(<int>[4, 5, 6]);
    await handle.flush();
    await store.recordRange(
      'song-a',
      '320',
      start: 3,
      end: 6,
      totalBytes: 6,
    );

    expect(await store.promoteIfComplete('song-a', '320'), isTrue);
    final entry = await store.getEntry('song-a', '320', touch: false);
    expect(entry?.isComplete, isTrue);
    expect(
      entry?.ranges.map((range) => <int>[range.start, range.end]).toList(),
      <List<int>>[
        <int>[0, 6],
      ],
    );
    final path = await store.findCompleteAudioPath('song-a', '320');
    expect(path, isNotNull);
    expect(await File(path!).readAsBytes(), <int>[1, 2, 3, 4, 5, 6]);
  });

  test('persists and restores LRC, KRC, translation, and romanization', () async {
    const lyric = KugouLyric(
      content: 'raw',
      decodedContent: 'lrc',
      decodedKrcContent: 'krc',
      translatedContent: 'translation',
      romaContent: 'romanized',
    );
    await store.storeLyric('song-b', lyric);

    final restored = await store.restoreLyric('song-b');
    expect(restored?.content, 'raw');
    expect(restored?.decodedContent, 'lrc');
    expect(restored?.decodedKrcContent, 'krc');
    expect(restored?.translatedContent, 'translation');
    expect(restored?.romaContent, 'romanized');
  });

  test('active partial audio survives an over-limit cleanup pass', () async {
    await store.markActive('song-c', '128');
    final handle = await store.openPartForWrite('song-c', '128');
    await handle.setPosition(0);
    await handle.writeFrom(<int>[9, 8, 7]);
    await handle.flush();
    await store.recordRange(
      'song-c',
      '128',
      start: 0,
      end: 3,
      totalBytes: 10,
    );

    await store.enforcePartialCacheLimit(maxBytes: 0);
    final entry = await store.getEntry('song-c', '128', touch: false);
    expect(entry, isNotNull);
    expect(await File(entry!.partPath).exists(), isTrue);
    await store.releaseSong('song-c');
  });
}
