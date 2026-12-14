import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:md3music/core/services/cache/audio_cache_proxy_server.dart';
import 'package:md3music/core/services/cache/offline_cache_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDirectory;
  late HttpServer upstreamServer;
  late OfflineCacheStore store;
  late AudioCacheProxyServer proxy;
  late List<int> audioBytes;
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
    upstreamRanges.clear();
    upstreamServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstreamServer.listen((request) async {
      final response = request.response;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      upstreamRanges.add(range);
      if (range == null) {
        response.statusCode = HttpStatus.ok;
        response.headers.contentLength = audioBytes.length;
        response.add(audioBytes);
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
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${audioBytes.length}',
      );
      response.headers.contentLength = end - start + 1;
      response.add(audioBytes.sublist(start, end + 1));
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

  test('proxies missing ranges, serves cached intervals, then promotes file', () async {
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
  });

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
