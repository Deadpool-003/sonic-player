import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class ResolvedAudioStream {
  final String url;
  final Map<String, String> headers;
  final String clientUsed;
  final String mimeType;
  final int contentLength;
  final bool isHls;

  const ResolvedAudioStream({
    required this.url,
    required this.headers,
    required this.clientUsed,
    required this.mimeType,
    required this.contentLength,
    this.isHls = false,
  });
}

class InnerTubeStreamClient {
  static http.Client _http = _createHttpClient();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};
  static final Map<String, Future<ResolvedAudioStream?>> _inFlightResolve = {};

  static const int _blockSize = 256 * 1024;
  static const int _maxCachedBlocks = 160;
  static const int _maxFullTrackCacheBytes = 16 * 1024 * 1024;
  static final LinkedHashMap<String, Uint8List> _blockCache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _inFlightPrefetch = {};

  static HttpServer? _proxyServer;
  static int? _proxyPort;
  static String? _activeTrackId;
  static int _downloadGeneration = 0;
  static int _activeForegroundFetches = 0;

  static const String _iosUa =
      'com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)';

  static const String _visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _tvUa =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

  static const String _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static http.Client _createHttpClient() {
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 7)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 6;
    return IOClient(io);
  }

  static void _resetHttpClient() {
    final old = _http;
    _http = _createHttpClient();
    try {
      old.close();
    } catch (_) {}
  }

  static void setActiveTrack(String videoId) {
    final clean = videoId.trim();
    if (clean.isNotEmpty && _activeTrackId != clean) {
      _activeTrackId = clean;
      _downloadGeneration++;
    }
  }

  static void invalidate(String videoId) {
    final clean = videoId.trim();
    _cache.remove(clean);
    _inFlightResolve.remove(clean);
    _blockCache.removeWhere((k, _) => k.startsWith('$clean:'));
  }

  static Future<void> prefetchTrack(String videoId) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return;
    try {
      final stream = await resolveAudioStream(clean);
      if (stream == null || stream.isHls || stream.contentLength <= 0) return;
      _triggerBlockPrefetch(clean, stream, 0);
    } catch (_) {}
  }

  static void prefetchQueue(List<String> videoIds) {
    final seen = <String>{};
    for (final rawId in videoIds) {
      final clean = rawId.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      if (seen.length > 3) break;
      prefetchTrack(clean);
    }
  }

  static Future<String?> getPlayableUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return null;
    setActiveTrack(clean);

    final stream = await resolveAudioStream(
      clean,
      forceRefresh: forceRefresh,
    );
    if (stream == null) return null;
    if (stream.isHls) return stream.url;

    await _ensureProxyStarted();
    final port = _proxyPort;
    if (port == null) return stream.url;

    if (stream.contentLength > 0) {
      _triggerBlockPrefetch(clean, stream, 0);
      _startFullTrackBackgroundCache(clean, stream);
    }

    final nonce = DateTime.now().millisecondsSinceEpoch;
    return 'http://127.0.0.1:$port/s/${Uri.encodeComponent(clean)}?t=$nonce';
  }

  static void _startFullTrackBackgroundCache(
    String videoId,
    ResolvedAudioStream stream,
  ) {
    if (stream.isHls || stream.contentLength <= 0) return;
    final bytesToCache = min(stream.contentLength, _maxFullTrackCacheBytes);
    final totalBlocks = (bytesToCache + _blockSize - 1) ~/ _blockSize;
    if (totalBlocks <= 1) return;

    final int myGen = ++_downloadGeneration;
    int nextBlock = 1;

    Future<void> worker() async {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      while (myGen == _downloadGeneration &&
          (_activeTrackId == null || _activeTrackId == videoId)) {
        // Yield bandwidth immediately while user is seeking/surfing
        while (_activeForegroundFetches > 0 && myGen == _downloadGeneration) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (myGen != _downloadGeneration) break;

        final idx = nextBlock++;
        if (idx >= totalBlocks) break;
        final key = '$videoId:$idx';
        if (_blockCache.containsKey(key)) continue;
        final f = _triggerBlockPrefetch(videoId, stream, idx);
        if (f != null) {
          await f;
        }
      }
    }

    unawaited(worker());
  }

  static Future<void> _ensureProxyStarted() async {
    if (_proxyServer != null && _proxyPort != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _proxyServer = server;
    _proxyPort = server.port;
    server.listen(_handleProxyRequest, onError: (_) {});
  }

  static Uint8List? _getCachedBlock(String key) {
    final hit = _blockCache.remove(key);
    if (hit != null) {
      _blockCache[key] = hit;
    }
    return hit;
  }

  static void _putCachedBlock(String key, Uint8List bytes) {
    if (bytes.isEmpty) return;
    _blockCache.remove(key);
    _blockCache[key] = bytes;
    while (_blockCache.length > _maxCachedBlocks) {
      _blockCache.remove(_blockCache.keys.first);
    }
  }

  static Future<Uint8List?>? _triggerBlockPrefetch(
    String videoId,
    ResolvedAudioStream stream,
    int blockIdx,
  ) {
    if (stream.contentLength <= 0) return null;
    final blockStart = blockIdx * _blockSize;
    if (blockStart >= stream.contentLength) return null;

    final key = '$videoId:$blockIdx';
    if (_blockCache.containsKey(key)) return null;
    final existing = _inFlightPrefetch[key];
    if (existing != null) return existing;

    final blockEnd = min(blockStart + _blockSize - 1, stream.contentLength - 1);
    final future = _downloadRangeToRam(
      videoId: videoId,
      stream: stream,
      start: blockStart,
      end: blockEnd,
    ).then((bytes) {
      if (bytes != null && bytes.length == (blockEnd - blockStart + 1)) {
        _putCachedBlock(key, bytes);
        return bytes;
      }
      return null;
    }).whenComplete(() {
      _inFlightPrefetch.remove(key);
    });

    _inFlightPrefetch[key] = future;
    return future;
  }

  static Future<Uint8List?> _downloadRangeToRam({
    required String videoId,
    required ResolvedAudioStream stream,
    required int start,
    required int end,
  }) async {
    var active = stream;
    final expectedLen = end - start + 1;
    final builder = BytesBuilder(copy: false);
    int cursor = start;

    for (int attempt = 0; attempt < 4 && cursor <= end; attempt++) {
      final bool useFreshClient = attempt >= 1;
      final client = useFreshClient ? _createHttpClient() : _http;
      try {
        final req = http.Request('GET', Uri.parse(active.url));
        req.headers.addAll(active.headers);
        req.headers['Range'] = 'bytes=$cursor-$end';

        final resp = await client.send(req).timeout(const Duration(seconds: 10));
        if (resp.statusCode == 403 || resp.statusCode == 410) {
          final refreshed =
              await resolveAudioStream(videoId, forceRefresh: true);
          if (refreshed == null ||
              refreshed.contentLength != stream.contentLength) {
            return null;
          }
          active = refreshed;
          continue;
        }
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
          continue;
        }

        await for (final chunk
            in resp.stream.timeout(const Duration(seconds: 10))) {
          final remaining = end - cursor + 1;
          if (remaining <= 0) break;
          if (chunk.length <= remaining) {
            builder.add(chunk);
            cursor += chunk.length;
          } else {
            builder.add(chunk.sublist(0, remaining));
            cursor += remaining;
            break;
          }
        }
      } catch (_) {
        if (!useFreshClient) _resetHttpClient();
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      } finally {
        if (useFreshClient) {
          try {
            client.close();
          } catch (_) {}
        }
      }
    }

    final bytes = builder.takeBytes();
    return bytes.length == expectedLen ? bytes : null;
  }

  static Future<void> _handleProxyRequest(HttpRequest request) async {
    final res = request.response;
    bool clientClosed = false;
    res.done.then(
      (_) => clientClosed = true,
      onError: (_) => clientClosed = true,
    );

    try {
      final segs = request.uri.pathSegments;
      if (segs.length < 2 || segs.first != 's') {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final videoId = Uri.decodeComponent(segs[1]);
      if (_activeTrackId != null && _activeTrackId != videoId) {
        res.statusCode = HttpStatus.serviceUnavailable;
        await res.close();
        return;
      }

      var activeStream = await resolveAudioStream(videoId);
      activeStream ??= await resolveAudioStream(videoId, forceRefresh: true);
      if (activeStream == null || activeStream.contentLength <= 0) {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
        return;
      }

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      int start = 0;
      int? requestedEnd;
      bool isRange = false;

      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        isRange = true;
        final parts = rangeHeader.substring(6).split('-');
        start = int.tryParse(parts[0].trim()) ?? 0;
        if (parts.length > 1 && parts[1].trim().isNotEmpty) {
          requestedEnd = int.tryParse(parts[1].trim());
        }
      }

      int total = activeStream.contentLength;
      int end = requestedEnd != null ? min(requestedEnd, total - 1) : total - 1;

      if (start < 0 || start >= total || end < start) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$total');
        await res.close();
        return;
      }

      res.bufferOutput = false;
      res.persistentConnection = false;
      bool headersCommitted = false;

      void commitHeaders() {
        if (headersCommitted) return;
        headersCommitted = true;
        res.statusCode = isRange ? HttpStatus.partialContent : HttpStatus.ok;
        res.headers.set(HttpHeaders.contentTypeHeader, activeStream!.mimeType);
        res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        res.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
        if (isRange) {
          res.headers.set('Content-Range', 'bytes $start-$end/$total');
        }
      }

      if (request.method == 'HEAD') {
        commitHeaders();
        await res.close();
        return;
      }

      int cursor = start;

      while (cursor <= end && !clientClosed) {
        if (_activeTrackId != null && _activeTrackId != videoId) {
          break;
        }

        final blockIdx = cursor ~/ _blockSize;
        final blockStart = blockIdx * _blockSize;
        var blockEnd = min(blockStart + _blockSize - 1, total - 1);
        var targetEnd = min(end, blockEnd);
        final key = '$videoId:$blockIdx';

        Uint8List? block = _getCachedBlock(key);
        if (block == null && _inFlightPrefetch.containsKey(key)) {
          block = await _inFlightPrefetch[key];
        }

        if (clientClosed) break;

        if (block != null) {
          final sliceStart = cursor - blockStart;
          final sliceEnd = targetEnd - blockStart + 1;
          if (sliceStart >= 0 && sliceEnd <= block.length) {
            commitHeaders();
            try {
              res.add(Uint8List.sublistView(block, sliceStart, sliceEnd));
              await res.flush();
            } catch (_) {
              clientClosed = true;
              return;
            }
            cursor = targetEnd + 1;
            continue;
          }
        }

        final canCacheFullBlock = (cursor == blockStart && targetEnd == blockEnd);
        var cacheBuilder = canCacheFullBlock ? BytesBuilder(copy: false) : null;
        int failedAttempts = 0;

        _activeForegroundFetches++;
        try {
          while (cursor <= targetEnd && failedAttempts < 5 && !clientClosed) {
            if (_activeTrackId != null && _activeTrackId != videoId) {
              break;
            }
            final bool useFreshClient = failedAttempts >= 1;
            final client = useFreshClient ? _createHttpClient() : _http;
            try {
              final req = http.Request('GET', Uri.parse(activeStream!.url));
              req.headers.addAll(activeStream.headers);
              req.headers['Range'] = 'bytes=$cursor-$targetEnd';

              final upstream =
                  await client.send(req).timeout(const Duration(seconds: 10));

              if (upstream.statusCode == 403 || upstream.statusCode == 410) {
                failedAttempts++;
                final refreshed =
                    await resolveAudioStream(videoId, forceRefresh: true);
                if (refreshed == null || refreshed.contentLength <= 0) break;

                if (!headersCommitted) {
                  activeStream = refreshed;
                  total = refreshed.contentLength;
                  end = requestedEnd != null
                      ? min(requestedEnd, total - 1)
                      : total - 1;
                  blockEnd = min(blockStart + _blockSize - 1, total - 1);
                  targetEnd = min(end, blockEnd);
                  cacheBuilder = (cursor == blockStart && targetEnd == blockEnd)
                      ? BytesBuilder(copy: false)
                      : null;
                  continue;
                }

                if (refreshed.contentLength != total) break;
                activeStream = refreshed;
                continue;
              }

              if (upstream.statusCode != 200 && upstream.statusCode != 206) {
                failedAttempts++;
                await Future<void>.delayed(
                  Duration(milliseconds: 180 * failedAttempts),
                );
                continue;
              }

              commitHeaders();

              await for (final chunk
                  in upstream.stream.timeout(const Duration(seconds: 10))) {
                if (clientClosed ||
                    (_activeTrackId != null && _activeTrackId != videoId)) {
                  return;
                }
                final remaining = targetEnd - cursor + 1;
                if (remaining <= 0) break;
                final toWrite = chunk.length <= remaining
                    ? chunk
                    : chunk.sublist(0, remaining);

                try {
                  res.add(toWrite);
                } catch (_) {
                  clientClosed = true;
                  return;
                }
                cacheBuilder?.add(toWrite);
                cursor += toWrite.length;
              }

              if (!clientClosed) {
                try {
                  await res.flush();
                } catch (_) {
                  clientClosed = true;
                  return;
                }
              }
            } catch (_) {
              if (!useFreshClient) _resetHttpClient();
              failedAttempts++;
              await Future<void>.delayed(
                Duration(milliseconds: 180 * failedAttempts),
              );
            } finally {
              if (useFreshClient) {
                try {
                  client.close();
                } catch (_) {}
              }
            }
          }
        } finally {
          _activeForegroundFetches = max(0, _activeForegroundFetches - 1);
        }

        if (cursor <= targetEnd || clientClosed) break;

        if (cacheBuilder != null) {
          final full = cacheBuilder.takeBytes();
          if (full.length == (blockEnd - blockStart + 1)) {
            _putCachedBlock(key, full);
          }
        }
      }

      if (!headersCommitted && !clientClosed) {
        res.statusCode = HttpStatus.badGateway;
      }
      try {
        await res.close();
      } catch (_) {}
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static Future<ResolvedAudioStream?> resolveAudioStream(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) return null;

    if (!forceRefresh) {
      final cached = _cache[cleanId];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.stream;
      }
      final existing = _inFlightResolve[cleanId];
      if (existing != null) return existing;
    }

    final future = _resolveInternal(cleanId, forceRefresh: forceRefresh);
    _inFlightResolve[cleanId] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightResolve[cleanId], future)) {
        _inFlightResolve.remove(cleanId);
      }
    }
  }

  static Future<ResolvedAudioStream?> _resolveInternal(
    String cleanId, {
    required bool forceRefresh,
  }) async {
    // 1. PRIMARY: IOS client (proven 177ms API + 2.2MB/s bounded 206 on music tracks where VR/TV/VISIONOS return LOGIN_REQUIRED)
    final ios = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'IOS',
      clientIdHeader: '5',
      clientVersion: '20.11.6',
      userAgent: _iosUa,
      skipProbeIfKnownLength: !forceRefresh,
      clientContext: const {
        'clientName': 'IOS',
        'clientVersion': '20.11.6',
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (ios != null) return _save(cleanId, ios);

    // 2. Fallback: VISIONOS
    final vision = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'VISIONOS',
      clientIdHeader: '101',
      clientVersion: '1.02',
      userAgent: _visionOsUa,
      skipProbeIfKnownLength: false,
      clientContext: const {
        'clientName': 'VISIONOS',
        'clientVersion': '1.02',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (vision != null) return _save(cleanId, vision);

    // 3. Fallback: TVHTML5
    final tv = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'TVHTML5',
      clientIdHeader: '7',
      clientVersion: '7.20260707.07.00',
      userAgent: _tvUa,
      skipProbeIfKnownLength: false,
      clientContext: const {
        'clientName': 'TVHTML5',
        'clientVersion': '7.20260707.07.00',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (tv != null) return _save(cleanId, tv);

    // 4. Fallback: ANDROID_VR
    final vr = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'ANDROID_VR',
      clientIdHeader: '28',
      clientVersion: '1.65.10',
      userAgent: _vrUa,
      skipProbeIfKnownLength: false,
      clientContext: const {
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.65.10',
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (vr != null) return _save(cleanId, vr);

    // 5. Final fallback: youtube_explode_dart
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 9));
      final candidates = <StreamInfo>[
        ...manifest.audioOnly.toList()
          ..sort(
            (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
          ),
        ...manifest.muxed,
      ];
      final hdrs = const {'User-Agent': _iosUa};
      for (final info in candidates.take(4)) {
        final url = info.url.toString();
        final probe =
            await _probeStream(url, hdrs, knownLen: info.size.totalBytes);
        if (probe != null && probe.contentLength > 0) {
          return _save(
            cleanId,
            ResolvedAudioStream(
              url: url,
              headers: hdrs,
              clientUsed: 'youtube_explode',
              mimeType: probe.mimeType,
              contentLength: probe.contentLength,
            ),
          );
        }
      }
    } catch (_) {
    } finally {
      yt.close();
    }

    return null;
  }

  static ResolvedAudioStream _save(String videoId, ResolvedAudioStream stream) {
    _cache[videoId] = (
      stream: stream,
      expiresAt: DateTime.now().add(const Duration(minutes: 90)),
    );
    return stream;
  }

  static Future<ResolvedAudioStream?> _fetchFromInnerTube({
    required String videoId,
    required String clientTag,
    required String clientIdHeader,
    required String clientVersion,
    required String userAgent,
    required bool skipProbeIfKnownLength,
    required Map<String, dynamic> clientContext,
  }) async {
    try {
      final uri = Uri.parse(
        'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
      );
      final res = await _http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': userAgent,
              'X-YouTube-Client-Name': clientIdHeader,
              'X-YouTube-Client-Version': clientVersion,
            },
            body: jsonEncode({
              'videoId': videoId,
              'context': {'client': clientContext},
              'contentCheckOk': true,
              'racyCheckOk': true,
            }),
          )
          .timeout(const Duration(seconds: 6));

      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map) return null;

      final playability = data['playabilityStatus'];
      if (playability is Map && playability['status'] != 'OK') return null;

      final streaming = data['streamingData'];
      if (streaming is! Map) return null;

      final headers = <String, String>{'User-Agent': userAgent};
      final adaptive = (streaming['adaptiveFormats'] as List?) ?? const [];
      final muxed = (streaming['formats'] as List?) ?? const [];

      final audioFormats = [];
      for (final f in adaptive.whereType()) {
        final mime = (f['mimeType'] as String? ?? '').toLowerCase();
        final url = f['url'] as String?;
        if (mime.startsWith('audio/') && url != null && url.isNotEmpty) {
          audioFormats.add(f);
        }
      }

      audioFormats.sort((a, b) {
        final aMp4 = (a['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
        final bMp4 = (b['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
        if (aMp4 != bMp4) return bMp4.compareTo(aMp4);
        final aRate = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bRate = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bRate.compareTo(aRate);
      });

      for (final f in audioFormats.take(3)) {
        final url = f['url'] as String;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime =
            (f['mimeType'] as String? ?? 'audio/mp4').split(';').first.trim();

        if (skipProbeIfKnownLength && knownLen > 0) {
          return ResolvedAudioStream(
            url: url,
            headers: headers,
            clientUsed: clientTag,
            mimeType: rawMime.isEmpty ? 'audio/mp4' : rawMime,
            contentLength: knownLen,
          );
        }

        final probe = await _probeStream(
          url,
          headers,
          knownLen: knownLen,
          fallbackMime: rawMime,
        );
        if (probe != null && probe.contentLength > 0) {
          return ResolvedAudioStream(
            url: url,
            headers: headers,
            clientUsed: clientTag,
            mimeType: probe.mimeType,
            contentLength: probe.contentLength,
          );
        }
      }

      for (final f in muxed.whereType()) {
        final url = f['url'] as String?;
        if (url == null || url.isEmpty) continue;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime =
            (f['mimeType'] as String? ?? 'video/mp4').split(';').first.trim();
        final probe = await _probeStream(
          url,
          headers,
          knownLen: knownLen,
          fallbackMime: rawMime,
        );
        if (probe != null && probe.contentLength > 0) {
          return ResolvedAudioStream(
            url: url,
            headers: headers,
            clientUsed: '$clientTag-muxed',
            mimeType: probe.mimeType,
            contentLength: probe.contentLength,
          );
        }
      }

      final hlsUrl = streaming['hlsManifestUrl'] as String?;
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsRes = await _http
            .get(Uri.parse(hlsUrl), headers: headers)
            .timeout(const Duration(seconds: 5));
        if (hlsRes.statusCode == 200 && hlsRes.body.contains('#EXTM3U')) {
          return ResolvedAudioStream(
            url: hlsUrl,
            headers: headers,
            clientUsed: '$clientTag-hls',
            mimeType: 'application/vnd.apple.mpegurl',
            contentLength: 0,
            isHls: true,
          );
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<({int contentLength, String mimeType})?> _probeStream(
    String url,
    Map<String, String> headers, {
    int knownLen = 0,
    String fallbackMime = 'audio/mp4',
  }) async {
    try {
      final res = await _http
          .get(
            Uri.parse(url),
            headers: {...headers, 'Range': 'bytes=0-1023'},
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode != 200 && res.statusCode != 206) return null;

      int totalLen = knownLen;
      final contentRange = res.headers['content-range'];
      if (contentRange != null && contentRange.contains('/')) {
        final parsed = int.tryParse(contentRange.split('/').last.trim());
        if (parsed != null && parsed > 0) totalLen = parsed;
      } else if (res.statusCode == 200) {
        final parsed = int.tryParse(res.headers['content-length'] ?? '');
        if (parsed != null && parsed > 0) totalLen = parsed;
      }

      final ct = (res.headers['content-type'] ?? fallbackMime)
          .split(';')
          .first
          .trim();

      return (contentLength: totalLen, mimeType: ct.isEmpty ? fallbackMime : ct);
    } catch (_) {
      return null;
    }
  }
}
