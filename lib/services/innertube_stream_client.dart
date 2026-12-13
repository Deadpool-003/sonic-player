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

class PlayableTarget {
  final String url;
  final Map<String, String> headers;
  final String clientUsed;
  final bool isHls;

  const PlayableTarget({
    required this.url,
    required this.headers,
    required this.clientUsed,
    required this.isHls,
  });
}

class InnerTubeStreamClient {
  static final http.Client _http = _createHttpClient();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};
  static final Map<String, Future<ResolvedAudioStream?>> _inFlightResolve = {};

  static String? _visitorData;
  static DateTime? _visitorFetchedAt;

  static const int _blockSize = 512 * 1024;
  static const int _maxCachedBlocks = 96;
  static const int _maxFullTrackCacheBytes = 16 * 1024 * 1024;
  static final LinkedHashMap<String, Uint8List> _blockCache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _inFlightPrefetch = {};

  static HttpServer? _proxyServer;
  static int? _proxyPort;
  static String? _activeTrackId;
  static int _downloadGeneration = 0;
  static int _activeForegroundFetches = 0;

  static const String _visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _safariUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15';

  static const String _tvUa =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

  static const String _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String _iosUa =
      'com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)';

  static http.Client _createHttpClient() {
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 7)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 8;
    return IOClient(io);
  }

  static Future<String?> _getVisitorData({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _visitorData != null &&
        _visitorFetchedAt != null &&
        DateTime.now().difference(_visitorFetchedAt!) <
            const Duration(minutes: 25)) {
      return _visitorData;
    }

    // 1. Primary: YouTube InnerTube visitor_id endpoint
    try {
      final res = await _http
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _visionOsUa,
              'X-YouTube-Client-Name': '101',
              'X-YouTube-Client-Version': '1.02',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'VISIONOS',
                  'clientVersion': '1.02',
                  'hl': 'en',
                  'gl': 'IN',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final j = jsonDecode(res.body);
        final vd = j is Map ? (j['responseContext']?['visitorData'] as String?) : null;
        if (vd != null && vd.isNotEmpty) {
          _visitorData = vd;
          _visitorFetchedAt = DateTime.now();
          return vd;
        }
      }
    } catch (_) {}

    // 2. Fallback: sw.js_data visitor cookie extraction
    try {
      final res = await _http
          .get(
            Uri.parse('https://www.youtube.com/sw.js_data'),
            headers: const {'User-Agent': _safariUa},
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final m = RegExp(r'"(Cg[a-zA-Z0-9_%-]{10,})"').firstMatch(res.body);
        if (m != null) {
          _visitorData = Uri.decodeComponent(m.group(1)!);
          _visitorFetchedAt = DateTime.now();
          return _visitorData;
        }
      }
    } catch (_) {}

    // 3. Fallback: music.youtube.com homepage visitorData
    try {
      final res = await _http
          .get(
            Uri.parse('https://music.youtube.com/'),
            headers: const {'User-Agent': _safariUa},
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final m = RegExp(r'"VISITOR_DATA"\s*:\s*"([^"]+)"').firstMatch(res.body) ??
            RegExp(r'"visitorData"\s*:\s*"([^"]+)"').firstMatch(res.body);
        if (m != null) {
          _visitorData = m.group(1)!;
          _visitorFetchedAt = DateTime.now();
          return _visitorData;
        }
      }
    } catch (_) {}

    return _visitorData;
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

  static Future<PlayableTarget?> getPlayableTarget(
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

    if (stream.isHls) {
      return PlayableTarget(
        url: stream.url,
        headers: stream.headers,
        clientUsed: stream.clientUsed,
        isHls: true,
      );
    }

    await _ensureProxyStarted();
    final port = _proxyPort;
    if (port == null) {
      return PlayableTarget(
        url: stream.url,
        headers: stream.headers,
        clientUsed: stream.clientUsed,
        isHls: false,
      );
    }

    if (stream.contentLength > 0) {
      _triggerBlockPrefetch(clean, stream, 0);
      _startFullTrackBackgroundCache(clean, stream);
    }

    final nonce = DateTime.now().millisecondsSinceEpoch;
    return PlayableTarget(
      url: 'http://127.0.0.1:$port/s/${Uri.encodeComponent(clean)}?t=$nonce',
      headers: const <String, String>{},
      clientUsed: stream.clientUsed,
      isHls: false,
    );
  }

  static Future<String?> getPlayableUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final target = await getPlayableTarget(
      videoId,
      forceRefresh: forceRefresh,
    );
    return target?.url;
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
      await Future<void>.delayed(const Duration(milliseconds: 40));
      while (myGen == _downloadGeneration &&
          (_activeTrackId == null || _activeTrackId == videoId)) {
        while (_activeForegroundFetches > 0 && myGen == _downloadGeneration) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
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
    unawaited(worker());
    unawaited(worker());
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

  static String _appendRangeRaw(String rawUrl, int start, int end) {
    final sep = rawUrl.contains('?') ? '&' : '?';
    return '$rawUrl${sep}range=$start-$end';
  }

  static Future<http.StreamedResponse?> _sendBoundedRange(
    http.Client client,
    ResolvedAudioStream stream,
    int start,
    int end, {
    required bool useQueryRange,
  }) async {
    final urlStr =
        useQueryRange ? _appendRangeRaw(stream.url, start, end) : stream.url;
    final req = http.Request('GET', Uri.parse(urlStr));
    req.headers.addAll(stream.headers);
    if (!useQueryRange) {
      req.headers['Range'] = 'bytes=$start-$end';
    }
    return client.send(req).timeout(const Duration(seconds: 10));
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

    for (int attempt = 0; attempt < 5 && cursor <= end; attempt++) {
      final bool useFreshClient = attempt >= 1;
      final bool useQueryRange = attempt.isOdd;
      final client = useFreshClient ? _createHttpClient() : _http;
      try {
        final resp = await _sendBoundedRange(
          client,
          active,
          cursor,
          end,
          useQueryRange: useQueryRange,
        );
        if (resp == null) continue;

        if (resp.statusCode == 403 || resp.statusCode == 410) {
          if (attempt == 0) continue;
          final refreshed =
              await resolveAudioStream(videoId, forceRefresh: true);
          if (refreshed == null ||
              refreshed.contentLength != stream.contentLength) {
            return null;
          }
          active = refreshed;
          continue;
        }

        final bool validStatus = useQueryRange
            ? (resp.statusCode == 200 || resp.statusCode == 206)
            : (resp.statusCode == 206 || (resp.statusCode == 200 && cursor == 0));

        if (!validStatus) {
          await Future<void>.delayed(Duration(milliseconds: 180 * (attempt + 1)));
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
        await Future<void>.delayed(Duration(milliseconds: 180 * (attempt + 1)));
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
        res.contentLength = end - start + 1;
        res.headers.set(HttpHeaders.contentTypeHeader, activeStream!.mimeType);
        res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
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
          while (cursor <= targetEnd && failedAttempts < 6 && !clientClosed) {
            if (_activeTrackId != null && _activeTrackId != videoId) {
              break;
            }
            final bool useFreshClient = failedAttempts >= 1;
            final bool useQueryRange = failedAttempts.isOdd;
            final client = useFreshClient ? _createHttpClient() : _http;
            try {
              final upstream = await _sendBoundedRange(
                client,
                activeStream!,
                cursor,
                targetEnd,
                useQueryRange: useQueryRange,
              );
              if (upstream == null) {
                failedAttempts++;
                continue;
              }

              if (upstream.statusCode == 403 || upstream.statusCode == 410) {
                failedAttempts++;
                if (failedAttempts == 1) continue;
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

              final bool validStatus = useQueryRange
                  ? (upstream.statusCode == 200 || upstream.statusCode == 206)
                  : (upstream.statusCode == 206 ||
                      (upstream.statusCode == 200 && cursor == 0));

              if (!validStatus) {
                failedAttempts++;
                await Future<void>.delayed(
                  Duration(milliseconds: 160 * failedAttempts),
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
              failedAttempts++;
              await Future<void>.delayed(
                Duration(milliseconds: 160 * failedAttempts),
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
    final vd = await _getVisitorData(forceRefresh: forceRefresh);
    ResolvedAudioStream? partialFallback;

    Future<ResolvedAudioStream?> tryClient({
      required String clientTag,
      required String clientIdHeader,
      required String clientVersion,
      required String userAgent,
      required Map<String, dynamic> clientContext,
      bool preferHls = false,
    }) async {
      final ctx = Map<String, dynamic>.from(clientContext);
      if (vd != null && vd.isNotEmpty) {
        ctx['visitorData'] = vd;
      }
      final res = await _fetchFromInnerTube(
        videoId: cleanId,
        clientTag: clientTag,
        clientIdHeader: clientIdHeader,
        clientVersion: clientVersion,
        userAgent: userAgent,
        visitorData: vd,
        clientContext: ctx,
        preferHls: preferHls,
      );
      if (res == null) return null;
      if (res.passedFullLengthProbe) return res.stream;
      partialFallback ??= res.stream;
      return null;
    }

    // 1. VISIONOS with visitorData (full-length unthrottled audio, no 60s PO-token wall)
    final vision = await tryClient(
      clientTag: 'VISIONOS',
      clientIdHeader: '101',
      clientVersion: '1.02',
      userAgent: _visionOsUa,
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

    // 2. WEB_SAFARI HLS (m3u8 segments do NOT hit the 60s PO-token wall)
    final safari = await tryClient(
      clientTag: 'WEB_SAFARI',
      clientIdHeader: '1',
      clientVersion: '2.20260701.00.00',
      userAgent: _safariUa,
      preferHls: true,
      clientContext: const {
        'clientName': 'WEB_SAFARI',
        'clientVersion': '2.20260701.00.00',
        'osName': 'Macintosh',
        'osVersion': '15.7.3',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (safari != null) return _save(cleanId, safari);

    // 3. TVHTML5 with visitorData
    final tv = await tryClient(
      clientTag: 'TVHTML5',
      clientIdHeader: '7',
      clientVersion: '7.20260707.07.00',
      userAgent: _tvUa,
      clientContext: const {
        'clientName': 'TVHTML5',
        'clientVersion': '7.20260707.07.00',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (tv != null) return _save(cleanId, tv);

    // 4. ANDROID_VR with visitorData (checks full-length adaptive + muxed itag 18)
    final vr = await tryClient(
      clientTag: 'ANDROID_VR',
      clientIdHeader: '28',
      clientVersion: '1.65.10',
      userAgent: _vrUa,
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

    // 5. IOS with visitorData (prefers HLS m3u8 if present, checks past-1MB wall)
    final ios = await tryClient(
      clientTag: 'IOS',
      clientIdHeader: '5',
      clientVersion: '20.11.6',
      userAgent: _iosUa,
      preferHls: true,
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

    // 6. youtube_explode_dart fallback (verified past 1.2 MB wall)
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
      final hdrs = const {'User-Agent': _visionOsUa};
      for (final info in candidates.take(4)) {
        final url = info.url.toString();
        final probe =
            await _probeStream(url, hdrs, knownLen: info.size.totalBytes);
        if (probe != null && probe.contentLength > 0) {
          final resolved = ResolvedAudioStream(
            url: url,
            headers: hdrs,
            clientUsed: 'youtube_explode',
            mimeType: probe.mimeType,
            contentLength: probe.contentLength,
          );
          if (probe.passedMidTrack) return _save(cleanId, resolved);
          partialFallback ??= resolved;
        }
      }
    } catch (_) {
    } finally {
      yt.close();
    }

    if (partialFallback != null) {
      return _save(cleanId, partialFallback!);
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

  static Future<({ResolvedAudioStream stream, bool passedFullLengthProbe})?>
      _fetchFromInnerTube({
    required String videoId,
    required String clientTag,
    required String clientIdHeader,
    required String clientVersion,
    required String userAgent,
    required String? visitorData,
    required Map<String, dynamic> clientContext,
    required bool preferHls,
  }) async {
    try {
      final uri = Uri.parse(
        'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
      );
      final reqHeaders = <String, String>{
        'Content-Type': 'application/json',
        'User-Agent': userAgent,
        'X-YouTube-Client-Name': clientIdHeader,
        'X-YouTube-Client-Version': clientVersion,
      };
      if (visitorData != null && visitorData.isNotEmpty) {
        reqHeaders['X-Goog-Visitor-Id'] = visitorData;
      }

      final res = await _http
          .post(
            uri,
            headers: reqHeaders,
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
      final hlsUrl = streaming['hlsManifestUrl'] as String?;

      if (preferHls && hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsRes = await _http
            .get(Uri.parse(hlsUrl), headers: headers)
            .timeout(const Duration(seconds: 5));
        if (hlsRes.statusCode == 200 && hlsRes.body.contains('#EXTM3U')) {
          return (
            stream: ResolvedAudioStream(
              url: hlsUrl,
              headers: headers,
              clientUsed: '$clientTag-hls',
              mimeType: 'application/vnd.apple.mpegurl',
              contentLength: 0,
              isHls: true,
            ),
            passedFullLengthProbe: true,
          );
        }
      }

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

      ({ResolvedAudioStream stream, bool passedFullLengthProbe})? fallback;

      for (final f in audioFormats.take(3)) {
        final url = f['url'] as String;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime =
            (f['mimeType'] as String? ?? 'audio/mp4').split(';').first.trim();
        final probe = await _probeStream(
          url,
          headers,
          knownLen: knownLen,
          fallbackMime: rawMime,
        );
        if (probe != null && probe.contentLength > 0) {
          final cand = (
            stream: ResolvedAudioStream(
              url: url,
              headers: headers,
              clientUsed: clientTag,
              mimeType: probe.mimeType,
              contentLength: probe.contentLength,
            ),
            passedFullLengthProbe: probe.passedMidTrack,
          );
          if (probe.passedMidTrack) return cand;
          fallback ??= cand;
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
          final cand = (
            stream: ResolvedAudioStream(
              url: url,
              headers: headers,
              clientUsed: '$clientTag-muxed',
              mimeType: probe.mimeType,
              contentLength: probe.contentLength,
            ),
            passedFullLengthProbe: probe.passedMidTrack,
          );
          if (probe.passedMidTrack) return cand;
          fallback ??= cand;
        }
      }

      if (!preferHls && hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsRes = await _http
            .get(Uri.parse(hlsUrl), headers: headers)
            .timeout(const Duration(seconds: 5));
        if (hlsRes.statusCode == 200 && hlsRes.body.contains('#EXTM3U')) {
          return (
            stream: ResolvedAudioStream(
              url: hlsUrl,
              headers: headers,
              clientUsed: '$clientTag-hls',
              mimeType: 'application/vnd.apple.mpegurl',
              contentLength: 0,
              isHls: true,
            ),
            passedFullLengthProbe: true,
          );
        }
      }

      return fallback;
    } catch (_) {}
    return null;
  }

  /// Probes BOTH start and past the 1.2 MB wall so 60s-capped clients are detected immediately
  static Future<({int contentLength, String mimeType, bool passedMidTrack})?>
      _probeStream(
    String url,
    Map<String, String> headers, {
    int knownLen = 0,
    String fallbackMime = 'audio/mp4',
  }) async {
    try {
      final int midOffset = knownLen > 1400000 ? 1250000 : 0;
      final res = await _http
          .get(
            Uri.parse(url),
            headers: {...headers, 'Range': 'bytes=$midOffset-${midOffset + 1023}'},
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200 || res.statusCode == 206) {
        int totalLen = knownLen;
        final contentRange = res.headers['content-range'];
        if (contentRange != null && contentRange.contains('/')) {
          final parsed = int.tryParse(contentRange.split('/').last.trim());
          if (parsed != null && parsed > 0) totalLen = parsed;
        } else if (res.statusCode == 200 && midOffset == 0) {
          final parsed = int.tryParse(res.headers['content-length'] ?? '');
          if (parsed != null && parsed > 0) totalLen = parsed;
        }
        final ct = (res.headers['content-type'] ?? fallbackMime)
            .split(';')
            .first
            .trim();
        final mime = ct.isEmpty ? fallbackMime : ct;

        if (midOffset == 0 && totalLen > 1400000) {
          final midRes = await _http
              .get(
                Uri.parse(url),
                headers: {...headers, 'Range': 'bytes=1250000-1251023'},
              )
              .timeout(const Duration(seconds: 5));
          final okMid = midRes.statusCode == 206;
          return (contentLength: totalLen, mimeType: mime, passedMidTrack: okMid);
        }
        return (contentLength: totalLen, mimeType: mime, passedMidTrack: true);
      }

      // If midOffset failed (e.g. 60s PO-token wall), verify whether byte 0 works as last-resort fallback
      if (midOffset > 0) {
        final r0 = await _http
            .get(
              Uri.parse(url),
              headers: {...headers, 'Range': 'bytes=0-1023'},
            )
            .timeout(const Duration(seconds: 5));
        if (r0.statusCode == 200 || r0.statusCode == 206) {
          final ct = (r0.headers['content-type'] ?? fallbackMime)
              .split(';')
              .first
              .trim();
          return (
            contentLength: knownLen,
            mimeType: ct.isEmpty ? fallbackMime : ct,
            passedMidTrack: false,
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
