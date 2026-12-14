import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'offline_cache_store.dart';

class AudioCacheProxyServer {
  AudioCacheProxyServer._(this._store);

  @visibleForTesting
  AudioCacheProxyServer.forTesting(OfflineCacheStore store) : this._(store);

  static final AudioCacheProxyServer instance = AudioCacheProxyServer._(
    OfflineCacheStore.instance,
  );

  final OfflineCacheStore _store;
  HttpClient _upstreamClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..autoUncompress = false;
  final Map<String, String> _upstreamUrls = <String, String>{};
  final Map<String, ContentType> _contentTypes = <String, ContentType>{};
  final Map<String, Future<void>> _locks = <String, Future<void>>{};

  HttpServer? _server;
  String? _token;
  Future<void>? _startFuture;

  bool get isRunning => _server != null;

  Future<void> start() {
    if (_server != null) return Future<void>.value();
    return _startFuture ??= _start();
  }

  Future<void> _start() async {
    try {
      if (kIsWeb) {
        throw UnsupportedError('Audio cache proxy is not available on Web.');
      }
      await _store.initialize();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final random = Random.secure();
      _token = List<int>.generate(32, (_) => random.nextInt(256))
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      _server = server;
      server.listen(
        (request) => unawaited(_handleRequest(request)),
        onError: (Object error, _) {
          debugPrint('[AudioCacheProxy] server stream error: $error');
        },
      );
      _startFuture = null;
    } catch (_) {
      _startFuture = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _token = null;
    _upstreamUrls.clear();
    _contentTypes.clear();
    _startFuture = null;
    await server?.close(force: true);
    _upstreamClient.close(force: true);
    _upstreamClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30)
      ..autoUncompress = false;
  }

  Future<String> registerSource({
    required String songId,
    required String quality,
    required String upstreamUrl,
    String? songJson,
  }) async {
    final uri = Uri.tryParse(upstreamUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw FormatException('Unsupported audio source URL.', upstreamUrl);
    }
    await start();
    final key = _key(songId, quality);
    await _withKeyLock(key, () async {
      final oldUrl = _upstreamUrls[key];
      final entry = await _store.getEntry(songId, quality, touch: false);
      if (entry != null &&
          !entry.isComplete &&
          (oldUrl == null || oldUrl != upstreamUrl)) {
        await _store.resetPartialData(songId, quality);
      }
      _upstreamUrls[key] = upstreamUrl;
      if (entry == null || !entry.isComplete) {
        await _store.ensurePartial(
          songId,
          quality,
          songJson: songJson,
        );
      }
    });
    final server = _server!;
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      path: '/stream',
      queryParameters: <String, String>{
        'id': songId,
        'quality': quality,
        'token': _token!,
      },
    ).toString();
  }

  String? proxyUrlFor({
    required String songId,
    required String quality,
    String? expectedUpstreamUrl,
  }) {
    final key = _key(songId, quality);
    if (_server == null || _token == null) return null;
    final registered = _upstreamUrls[key];
    if (registered == null ||
        (expectedUpstreamUrl != null && registered != expectedUpstreamUrl)) {
      return null;
    }
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: _server!.port,
      path: '/stream',
      queryParameters: <String, String>{
        'id': songId,
        'quality': quality,
        'token': _token!,
      },
    ).toString();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method != 'GET' || request.uri.path != '/stream') {
        await _finish(request.response, HttpStatus.notFound);
        return;
      }
      if (!_tokenEquals(request.uri.queryParameters['token'], _token)) {
        await _finish(request.response, HttpStatus.forbidden);
        return;
      }
      final songId = request.uri.queryParameters['id'];
      final quality = request.uri.queryParameters['quality'];
      if (songId == null ||
          songId.isEmpty ||
          quality == null ||
          quality.isEmpty) {
        await _finish(request.response, HttpStatus.badRequest);
        return;
      }
      final key = _key(songId, quality);
      final upstreamUrl = _upstreamUrls[key];
      if (upstreamUrl == null) {
        await _finish(request.response, HttpStatus.notFound);
        return;
      }
      await _withKeyLock(key, () async {
        await _serveAudio(
          request,
          songId: songId,
          quality: quality,
          upstreamUrl: upstreamUrl,
        );
      });
    } catch (error, stack) {
      debugPrint('[AudioCacheProxy] request failed: $error\n$stack');
      final response = request.response;
      if (!response.headersSent) {
        response.statusCode = HttpStatus.badGateway;
        response.headers.contentType = ContentType.text;
        response.write('Audio source unavailable.');
      }
      await response.close();
    }
  }

  Future<void> _serveAudio(
    HttpRequest request, {
    required String songId,
    required String quality,
    required String upstreamUrl,
  }) async {
    await _store.markActive(songId, quality);
    var entry = await _store.getEntry(songId, quality);
    final key = _key(songId, quality);
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader == null) {
      await _serveWhole(request.response, songId, quality, upstreamUrl, entry);
      return;
    }
    if (!RegExp(r'^bytes=\d*-\d*$').hasMatch(rangeHeader.trim())) {
      await _serveWhole(request.response, songId, quality, upstreamUrl, entry);
      return;
    }
    final totalBytes = entry?.totalBytes;
    if (totalBytes == null) {
      await _serveUnknownRange(
        request.response,
        songId,
        quality,
        upstreamUrl,
        rangeHeader,
      );
      return;
    }
    _ByteSegment? parsed;
    try {
      parsed = _parseRange(rangeHeader, totalBytes);
    } on _UnsatisfiableRange {
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes */$totalBytes',
      );
      await _finish(request.response, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    if (parsed == null) {
      await _serveWhole(request.response, songId, quality, upstreamUrl, entry);
      return;
    }
    final ranges = entry?.ranges ?? const <CacheByteRange>[];
    final segments = _splitSegments(parsed.start, parsed.end, ranges);
    final upstreamResponses = <_ByteSegment, HttpClientResponse>{};
    for (final segment in segments.where((item) => !item.isCached)) {
      final upstream = await _openUpstream(
        upstreamUrl,
        range: 'bytes=${segment.start}-${segment.end - 1}',
      );
      if (upstream.statusCode != HttpStatus.partialContent) {
        await upstream.drain<void>();
        for (final pending in upstreamResponses.values) {
          await pending.drain<void>();
        }
        await _finish(request.response, HttpStatus.badGateway);
        return;
      }
      final contentRange = _parseContentRange(
        upstream.headers.value(HttpHeaders.contentRangeHeader),
      );
      if (contentRange == null ||
          contentRange.start != segment.start ||
          contentRange.end != segment.end ||
          contentRange.total != totalBytes) {
        await upstream.drain<void>();
        for (final pending in upstreamResponses.values) {
          await pending.drain<void>();
        }
        await _finish(request.response, HttpStatus.badGateway);
        return;
      }
      _contentTypes.putIfAbsent(
        key,
        () => upstream.headers.contentType ?? _contentType(upstreamUrl),
      );
      upstreamResponses[segment] = upstream;
    }
    final response = request.response;
    response.statusCode = HttpStatus.partialContent;
    _setRangeHeaders(
      response,
      url: upstreamUrl,
      start: parsed.start,
      end: parsed.end,
      total: totalBytes,
      contentLength: parsed.end - parsed.start,
      contentType:
          _contentTypes[key] ?? _contentType(upstreamUrl),
    );
    for (final segment in segments) {
      if (segment.isCached) {
        final file = File(entry!.isComplete ? entry.filePath : entry.partPath);
        await for (final chunk in file.openRead(segment.start, segment.end)) {
          response.add(chunk);
        }
      } else {
        await _proxyMissingSegment(
          response,
          songId: songId,
          quality: quality,
          segment: segment,
          totalBytes: totalBytes,
          upstream: upstreamResponses.remove(segment)!,
        );
        entry = await _store.getEntry(songId, quality, touch: false);
      }
    }
    await response.close();
  }

  Future<void> _serveWhole(
    HttpResponse response,
    String songId,
    String quality,
    String upstreamUrl,
    OfflineAudioCacheEntry? entry,
  ) async {
    if (entry != null && entry.totalBytes != null) {
      final fullRange = entry.covers(0, entry.totalBytes!);
      if (fullRange) {
        if (!entry.isComplete) {
          await _store.promoteIfComplete(songId, quality);
          entry = await _store.getEntry(songId, quality, touch: false);
        }
        final file = File(entry!.isComplete ? entry.filePath : entry.partPath);
        response.statusCode = HttpStatus.ok;
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        response.headers.contentType =
            _contentTypes[_key(songId, quality)] ?? _contentType(upstreamUrl);
        response.headers.contentLength = entry.totalBytes!;
        await file.openRead().pipe(response);
        return;
      }
    }

    final upstream = await _openUpstream(upstreamUrl);
    if (upstream.statusCode != HttpStatus.ok) {
      await upstream.drain<void>();
      await _finish(response, HttpStatus.badGateway);
      return;
    }
    final declaredLength = upstream.contentLength;
    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    final contentType =
        upstream.headers.contentType ?? _contentType(upstreamUrl);
    _contentTypes[_key(songId, quality)] = contentType;
    response.headers.contentType = contentType;
    if (declaredLength >= 0) response.headers.contentLength = declaredLength;

    await _store.resetPartialData(songId, quality);
    final handle = await _store.openPartForWrite(songId, quality);
    await handle.setPosition(0);
    var written = 0;
    try {
      await for (final chunk in upstream) {
        await handle.writeFrom(chunk);
        response.add(chunk);
        written += chunk.length;
      }
      await handle.flush();
      if (declaredLength >= 0 && written != declaredLength) {
        throw HttpException(
          'Upstream audio length mismatch ($written != $declaredLength).',
        );
      }
      if (written > 0) {
        await _store.recordRange(
          songId,
          quality,
          start: 0,
          end: written,
          totalBytes: declaredLength >= 0 ? declaredLength : written,
        );
        await _store.promoteIfComplete(songId, quality);
      }
    } finally {
      await handle.flush();
    }
    await response.close();
  }

  Future<void> _serveUnknownRange(
    HttpResponse response,
    String songId,
    String quality,
    String upstreamUrl,
    String requestedRange,
  ) async {
    final upstream = await _openUpstream(upstreamUrl, range: requestedRange);
    if (upstream.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
      final total = _unsatisfiedTotal(upstream.headers.value('content-range'));
      await upstream.drain<void>();
      if (total != null) {
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      }
      await _finish(response, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    if (upstream.statusCode == HttpStatus.ok) {
      await _serveRangeFromFullResponse(
        response,
        songId,
        quality,
        upstreamUrl,
        requestedRange,
        upstream,
      );
      return;
    }
    if (upstream.statusCode != HttpStatus.partialContent) {
      await upstream.drain<void>();
      await _finish(response, HttpStatus.badGateway);
      return;
    }
    final contentRange = _parseContentRange(
      upstream.headers.value(HttpHeaders.contentRangeHeader),
    );
    if (contentRange == null ||
        contentRange.end <= contentRange.start ||
        contentRange.total <= contentRange.end) {
      await upstream.drain<void>();
      await _finish(response, HttpStatus.badGateway);
      return;
    }
    try {
      final requested = _parseRange(requestedRange, contentRange.total);
      if (requested != null &&
          (requested.start != contentRange.start ||
              requested.end != contentRange.end)) {
        await upstream.drain<void>();
        await _finish(response, HttpStatus.badGateway);
        return;
      }
    } on _UnsatisfiableRange {
      await upstream.drain<void>();
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes */${contentRange.total}',
      );
      await _finish(response, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    response.statusCode = HttpStatus.partialContent;
    final contentType =
        upstream.headers.contentType ?? _contentType(upstreamUrl);
    _contentTypes[_key(songId, quality)] = contentType;
    _setRangeHeaders(
      response,
      url: upstreamUrl,
      start: contentRange.start,
      end: contentRange.end,
      total: contentRange.total,
      contentLength: contentRange.end - contentRange.start,
      contentType: contentType,
    );
    final handle = await _store.openPartForWrite(songId, quality);
    await handle.setPosition(contentRange.start);
    var written = 0;
    try {
      await for (final chunk in upstream) {
        await handle.writeFrom(chunk);
        response.add(chunk);
        written += chunk.length;
      }
      await handle.flush();
      if (written != contentRange.end - contentRange.start) {
        throw HttpException('Upstream Range body length did not match headers.');
      }
      await _store.recordRange(
        songId,
        quality,
        start: contentRange.start,
        end: contentRange.end,
        totalBytes: contentRange.total,
      );
      await _store.promoteIfComplete(songId, quality);
    } finally {
      await handle.flush();
    }
    await response.close();
  }

  Future<void> _serveRangeFromFullResponse(
    HttpResponse response,
    String songId,
    String quality,
    String upstreamUrl,
    String requestedRange,
    HttpClientResponse upstream,
  ) async {
    final total = upstream.contentLength;
    if (total <= 0) {
      await upstream.drain<void>();
      await _finish(response, HttpStatus.badGateway);
      return;
    }
    _ByteSegment? range;
    try {
      range = _parseRange(requestedRange, total);
    } on _UnsatisfiableRange {
      await upstream.drain<void>();
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await _finish(response, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    if (range == null) {
      response.statusCode = HttpStatus.ok;
      final contentType =
          upstream.headers.contentType ?? _contentType(upstreamUrl);
      _contentTypes[_key(songId, quality)] = contentType;
      response.headers.contentType = contentType;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.contentLength = total;
      await _store.resetPartialData(songId, quality);
      final handle = await _store.openPartForWrite(songId, quality);
      var written = 0;
      await for (final chunk in upstream) {
        await handle.writeFrom(chunk);
        response.add(chunk);
        written += chunk.length;
      }
      await handle.flush();
      if (written != total) {
        throw HttpException('Upstream full response length did not match.');
      }
      await _store.recordRange(
        songId,
        quality,
        start: 0,
        end: total,
        totalBytes: total,
      );
      await _store.promoteIfComplete(songId, quality);
      await response.close();
      return;
    }
    response.statusCode = HttpStatus.partialContent;
    final contentType =
        upstream.headers.contentType ?? _contentType(upstreamUrl);
    _contentTypes[_key(songId, quality)] = contentType;
    _setRangeHeaders(
      response,
      url: upstreamUrl,
      start: range.start,
      end: range.end,
      total: total,
      contentLength: range.end - range.start,
      contentType: contentType,
    );
    await _store.resetPartialData(songId, quality);
    final handle = await _store.openPartForWrite(songId, quality);
    var position = 0;
    await for (final chunk in upstream) {
      await handle.setPosition(position);
      await handle.writeFrom(chunk);
      final chunkEnd = position + chunk.length;
      final copyStart = max(position, range.start);
      final copyEnd = min(chunkEnd, range.end);
      if (copyEnd > copyStart) {
        response.add(
          chunk.sublist(copyStart - position, copyEnd - position),
        );
      }
      position = chunkEnd;
    }
    await handle.flush();
    if (position != total) {
      throw HttpException('Upstream full response length did not match.');
    }
    await _store.recordRange(
      songId,
      quality,
      start: 0,
      end: total,
      totalBytes: total,
    );
    await _store.promoteIfComplete(songId, quality);
    await response.close();
  }

  Future<void> _proxyMissingSegment(
    HttpResponse response, {
    required String songId,
    required String quality,
    required _ByteSegment segment,
    required int totalBytes,
    required HttpClientResponse upstream,
  }) async {
    final handle = await _store.openPartForWrite(songId, quality);
    await handle.setPosition(segment.start);
    var written = 0;
    try {
      await for (final chunk in upstream) {
        await handle.writeFrom(chunk);
        response.add(chunk);
        written += chunk.length;
      }
      await handle.flush();
      if (written != segment.end - segment.start) {
        throw HttpException('Upstream Range body length did not match.');
      }
      await _store.recordRange(
        songId,
        quality,
        start: segment.start,
        end: segment.end,
        totalBytes: totalBytes,
      );
      await _store.promoteIfComplete(songId, quality);
    } finally {
      await handle.flush();
    }
  }

  Future<HttpClientResponse> _openUpstream(
    String sourceUrl, {
    String? range,
  }) async {
    final uri = Uri.tryParse(sourceUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw FormatException('Invalid upstream audio URL.', sourceUrl);
    }
    final request = await _upstreamClient.getUrl(uri).timeout(
      const Duration(seconds: 20),
    );
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    return request.close().timeout(const Duration(seconds: 30));
  }

  Future<void> _finish(HttpResponse response, int statusCode) async {
    response.statusCode = statusCode;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    await response.close();
  }

  void _setRangeHeaders(
    HttpResponse response, {
    required String url,
    required int start,
    required int end,
    required int total,
    required int contentLength,
    ContentType? contentType,
  }) {
    response.headers.contentType = contentType ?? _contentType(url);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-${end - 1}/$total',
    );
    response.headers.contentLength = contentLength;
  }

  ContentType _contentType(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mp3')) return ContentType('audio', 'mpeg');
    if (path.endsWith('.flac')) return ContentType('audio', 'flac');
    if (path.endsWith('.m4a') || path.endsWith('.m4b')) {
      return ContentType('audio', 'mp4');
    }
    if (path.endsWith('.wav')) return ContentType('audio', 'wav');
    if (path.endsWith('.aac')) return ContentType('audio', 'aac');
    if (path.endsWith('.ogg')) return ContentType('audio', 'ogg');
    return ContentType('audio', 'mpeg');
  }

  _ByteSegment? _parseRange(String value, int total) {
    if (total <= 0) throw const _UnsatisfiableRange();
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(value.trim());
    if (match == null) return null;
    final startText = match.group(1)!;
    final endText = match.group(2)!;
    if (startText.isEmpty && endText.isEmpty) return null;
    if (startText.isEmpty) {
      final suffixLength = int.tryParse(endText);
      if (suffixLength == null || suffixLength <= 0) {
        throw const _UnsatisfiableRange();
      }
      final start = max(0, total - suffixLength);
      return _ByteSegment(start, total);
    }
    final start = int.tryParse(startText);
    final requestedEnd = endText.isEmpty ? total - 1 : int.tryParse(endText);
    if (start == null ||
        requestedEnd == null ||
        start < 0 ||
        requestedEnd < start ||
        start >= total) {
      throw const _UnsatisfiableRange();
    }
    return _ByteSegment(start, min(total, requestedEnd + 1));
  }

  _ParsedContentRange? _parseContentRange(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(value.trim());
    if (match == null) return null;
    final start = int.parse(match.group(1)!);
    final lastByte = int.parse(match.group(2)!);
    final total = int.parse(match.group(3)!);
    if (lastByte < start) return null;
    return _ParsedContentRange(start, lastByte + 1, total);
  }

  int? _unsatisfiedTotal(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^bytes \*/(\d+)$').firstMatch(value.trim());
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  List<_ByteSegment> _splitSegments(
    int start,
    int end,
    List<CacheByteRange> ranges,
  ) {
    final result = <_ByteSegment>[];
    var position = start;
    for (final range in ranges) {
      if (range.end <= position || range.start >= end) continue;
      if (range.start > position) {
        result.add(_ByteSegment(position, min(range.start, end)));
      }
      final cachedStart = max(position, range.start);
      final cachedEnd = min(end, range.end);
      if (cachedEnd > cachedStart) {
        result.add(_ByteSegment(cachedStart, cachedEnd, isCached: true));
        position = cachedEnd;
      }
      if (position >= end) break;
    }
    if (position < end) result.add(_ByteSegment(position, end));
    return result;
  }

  bool _tokenEquals(String? candidate, String? expected) {
    if (candidate == null || expected == null || candidate.length != expected.length) {
      return false;
    }
    final left = utf8.encode(candidate);
    final right = utf8.encode(expected);
    var difference = 0;
    for (var index = 0; index < left.length; index++) {
      difference |= left[index] ^ right[index];
    }
    return difference == 0;
  }

  String _key(String songId, String quality) => '$songId\u0000$quality';

  Future<void> _withKeyLock(String key, Future<void> Function() action) async {
    final previous = _locks[key] ?? Future<void>.value();
    final release = Completer<void>();
    final current = release.future;
    _locks[key] = current;
    await previous;
    try {
      await action();
    } finally {
      release.complete();
      if (identical(_locks[key], current)) _locks.remove(key);
    }
  }
}

class _ByteSegment {
  const _ByteSegment(this.start, this.end, {this.isCached = false});

  final int start;
  final int end;
  final bool isCached;
}

class _ParsedContentRange {
  const _ParsedContentRange(this.start, this.end, this.total);

  final int start;
  final int end;
  final int total;
}

class _UnsatisfiableRange implements Exception {
  const _UnsatisfiableRange();
}
