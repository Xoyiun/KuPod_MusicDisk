import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/cache/audio_cache_proxy_server.dart';
import 'package:kupod_musicdisk/core/services/cache/offline_cache_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDirectory;
  late HttpServer upstreamServer;
  late OfflineCacheStore store;
  late AudioCacheProxyServer proxy;
  late List<int> audioBytes;
  int? upstreamRangeLimit;
  late bool ignoreRangeRequests;
  late bool delayFullResponse;
  Completer<void>? pausedRequestStarted;
  Completer<void>? releasePausedRequest;
  final upstreamRanges = <String?>[];

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'audio_cache_proxy_test',
    );
    store = OfflineCacheStore(
      databasePath:
          '${tempDirectory.path}${Platform.pathSeparator}offline_cache.db',
      cacheDirectoryPath: tempDirectory.path,
    );
    await store.initialize();
    audioBytes = List<int>.generate(64, (index) => index);
    upstreamRangeLimit = null;
    ignoreRangeRequests = false;
    delayFullResponse = false;
    pausedRequestStarted = null;
    releasePausedRequest = null;
    upstreamRanges.clear();
    upstreamServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstreamServer.listen((request) async {
      final response = request.response;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      upstreamRanges.add(range);
      if (range == null || ignoreRangeRequests) {
        response.statusCode = HttpStatus.ok;
        response.headers.contentLength = audioBytes.length;
        final delayed = delayFullResponse;
        if (delayed) {
          final split = audioBytes.length ~/ 2;
          response.add(audioBytes.sublist(0, split));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 500));
          try {
            response.add(audioBytes.sublist(split));
          } on SocketException {
            return;
          }
        } else {
          response.add(audioBytes);
        }
        await response.close();
        return;
      }
      final match = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
      if (match == null) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        return;
      }
      final start = int.parse(match.group(1)!);
      final requestedEnd = match.group(2)!.isEmpty
          ? audioBytes.length - 1
          : int.parse(match.group(2)!);
      if (start >= audioBytes.length || start > requestedEnd) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */${audioBytes.length}',
        );
        await response.close();
        return;
      }
      final end = requestedEnd < audioBytes.length
          ? requestedEnd
          : audioBytes.length - 1;
      final rangeLimit = upstreamRangeLimit;
      final limitedEnd = rangeLimit == null || end < start + rangeLimit
          ? end
          : start + rangeLimit - 1;
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$limitedEnd/${audioBytes.length}',
      );
      response.headers.contentLength = limitedEnd - start + 1;
      final pausedStarted = pausedRequestStarted;
      if (start == 0 && pausedStarted != null) {
        await response.flush();
        if (!pausedStarted.isCompleted) pausedStarted.complete();
        await releasePausedRequest!.future;
      }
      response.add(audioBytes.sublist(start, limitedEnd + 1));
      await response.close();
    });
    proxy = AudioCacheProxyServer.forTesting(store);
    await proxy.start();
  });

  tearDown(() async {
    await proxy.stop();
    await upstreamServer.close(force: true);
    await store.close();
    try {
      await tempDirectory.delete(recursive: true);
    } on FileSystemException {
      // Windows may briefly hold SQLite sidecar files after close.
    }
  });

  test(
    'proxies missing ranges, serves cached intervals, then promotes file',
    () async {
      final proxyUrl = await proxy.registerSource(
        songId: 'song-range',
        quality: '320',
        upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final first = await _getRange(client, proxyUrl, 'bytes=10-19');
      expect(first.statusCode, HttpStatus.partialContent);
      expect(first.bytes, audioBytes.sublist(10, 20));
      expect(upstreamRanges, <String?>['bytes=10-19']);

      final cached = await _getRange(client, proxyUrl, 'bytes=10-19');
      expect(cached.bytes, audioBytes.sublist(10, 20));
      expect(upstreamRanges, hasLength(1));

      final suffix = await _getRange(client, proxyUrl, 'bytes=-5');
      expect(suffix.bytes, audioBytes.sublist(59));
      expect(upstreamRanges, <String?>['bytes=10-19', 'bytes=59-63']);

      final completed = await _getRange(client, proxyUrl, 'bytes=0-63');
      expect(completed.statusCode, HttpStatus.partialContent);
      expect(completed.bytes, audioBytes);
      expect(upstreamRanges, <String?>[
        'bytes=10-19',
        'bytes=59-63',
        'bytes=0-9',
        'bytes=20-58',
      ]);

      final entry = await store.getEntry('song-range', '320', touch: false);
      expect(entry?.isComplete, isTrue);
      expect(await File(entry!.filePath).readAsBytes(), audioBytes);
    },
  );

  test('rejects requests without the per-start token', () async {
    final proxyUrl = await proxy.registerSource(
      songId: 'song-auth',
      quality: '128',
      upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
    );
    final uri = Uri.parse(proxyUrl);
    final query = Map<String, String>.from(uri.queryParameters)
      ..remove('token');
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(uri.replace(queryParameters: query));
    final response = await request.close();
    expect(response.statusCode, HttpStatus.forbidden);
    await response.drain<void>();
    expect(upstreamRanges, isEmpty);
  });

  test('accepts a first open-ended range that reaches the file end', () async {
    final proxyUrl = await proxy.registerSource(
      songId: 'song-open-ended',
      quality: '320',
      upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final response = await _getRange(client, proxyUrl, 'bytes=0-');

    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.bytes, audioBytes);
    expect(upstreamRanges, <String?>['bytes=0-']);
    expect(
      (await store.getEntry(
        'song-open-ended',
        '320',
        touch: false,
      ))?.isComplete,
      isTrue,
    );
  });

  test('accepts a partial upstream response for an open-ended range', () async {
    upstreamRangeLimit = 16;
    final proxyUrl = await proxy.registerSource(
      songId: 'song-capped-range',
      quality: '320',
      upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final response = await _getRange(client, proxyUrl, 'bytes=0-');

    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.bytes, audioBytes.sublist(0, 16));
    expect(upstreamRanges, <String?>['bytes=0-']);
  });

  test('a stalled range does not block a concurrent seek request', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    pausedRequestStarted = started;
    releasePausedRequest = release;
    final proxyUrl = await proxy.registerSource(
      songId: 'song-concurrent',
      quality: '320',
      upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final firstFuture = _getRange(client, proxyUrl, 'bytes=0-9');
    await started.future.timeout(const Duration(seconds: 2));
    final second = await _getRange(
      client,
      proxyUrl,
      'bytes=10-19',
    ).timeout(const Duration(seconds: 2));

    expect(second.statusCode, HttpStatus.partialContent);
    expect(second.bytes, audioBytes.sublist(10, 20));
    release.complete();
    final first = await firstFuture;
    expect(first.bytes, audioBytes.sublist(0, 10));
  });

  test('an interrupted upstream 200 response is not marked complete', () async {
    audioBytes = List<int>.generate(256 * 1024, (index) => index % 256);
    ignoreRangeRequests = true;
    delayFullResponse = true;
    final proxyUrl = await proxy.registerSource(
      songId: 'song-cancelled',
      quality: '320',
      upstreamUrl: 'http://127.0.0.1:${upstreamServer.port}/audio.mp3',
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse(proxyUrl));
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
    final response = await request.close();
    expect(response.statusCode, HttpStatus.partialContent);
    final firstChunk = Completer<void>();
    final subscription = response.listen((_) {
      if (!firstChunk.isCompleted) firstChunk.complete();
    });

    await firstChunk.future.timeout(const Duration(seconds: 2));
    await subscription.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final entry = await store.getEntry('song-cancelled', '320', touch: false);
    expect(entry?.isComplete, isNot(true));
  });
}

Future<({int statusCode, List<int> bytes})> _getRange(
  HttpClient client,
  String url,
  String range,
) async {
  final request = await client.getUrl(Uri.parse(url));
  request.headers.set(HttpHeaders.rangeHeader, range);
  final response = await request.close();
  final bytes = await response.fold<List<int>>(
    <int>[],
    (buffer, chunk) => buffer..addAll(chunk),
  );
  return (statusCode: response.statusCode, bytes: bytes);
}
