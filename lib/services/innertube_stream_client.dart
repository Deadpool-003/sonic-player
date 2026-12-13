import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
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

/// Fast-Start, Instant-Seek, Zero-Pause YouTube Audio Proxy
class InnerTubeStreamClient {
  static final http.Client _http = http.Client();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};

  // 1 MB aligned block cache (max 24 MB in RAM) for instant seeking & gapless playback
  static const int _blockSize = 1024 * 1024;
  static const int _maxCachedBlocks = 24;
  static final LinkedHashMap<String, Uint8List> _blockCache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _inFlightPrefetch = {};

  static HttpServer? _proxyServer;
  static int? _proxyPort;

  static const String _visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _tvUa =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

  static const String _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String _iosUa =
      'com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)';

  static void invalidate(String videoId) {
    final clean = videoId.trim();
    _cache.remove(clean);
    _blockCache.removeWhere((k, _) => k.startsWith('$clean:'));
  }

  /// Warms up stream URL + first 1 MB block in background so Next track starts instantly
  static Future<void> prefetchTrack(String videoId) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return;
    try {
      final stream = await resolveAudioStream(clean);
      if (stream == null || stream.isHls || stream.contentLength <= 0) return;
      _triggerBlockPrefetch(clean, stream, 0);
    } catch (_) {}
  }

  static Future<String?> getPlayableUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final clean = videoId.trim();
    final stream = await resolveAudioStream(
      clean,
      forceRefresh: forceRefresh,
    );
    if (stream == null) return null;
    if (stream.isHls) return stream.url;

    await _ensureProxyStarted();
    final port = _proxyPort;
    if (port == null) return stream.url;

    // Immediately warm block 0 while ExoPlayer prepares the audio source
    if (stream.contentLength > 0) {
      _triggerBlockPrefetch(clean, stream, 0);
    }

    final nonce = DateTime.now().millisecondsSinceEpoch;
    return 'http://127.0.0.1:$port/s/${Uri.encodeComponent(clean)}?t=$nonce';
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
      _blockCache[key] = hit; // Refresh LRU order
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

  static void _triggerBlockPrefetch(
    String videoId,
    ResolvedAudioStream stream,
    int blockIdx,
  ) {
    if (stream.contentLength <= 0) return;
    final blockStart = blockIdx * _blockSize;
    if (blockStart >= stream.contentLength) return;

    final key = '$videoId:$blockIdx';
    if (_blockCache.containsKey(key) || _inFlightPrefetch.containsKey(key)) {
      return;
    }

    final blockEnd = min(blockStart + _blockSize - 1, stream.contentLength - 1);
    final future = _downloadBlockToRam(
      videoId: videoId,
      stream: stream,
      blockStart: blockStart,
      blockEnd: blockEnd,
    ).then((bytes) {
      if (bytes != null) _putCachedBlock(key, bytes);
      return bytes;
    }).whenComplete(() {
      _inFlightPrefetch.remove(key);
    });

    _inFlightPrefetch[key] = future;
  }

  static Future<Uint8List?> _downloadBlockToRam({
    required String videoId,
    required ResolvedAudioStream stream,
    required int blockStart,
    required int blockEnd,
  }) async {
    var active = stream;
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        final req = http.Request('GET', Uri.parse(active.url));
        req.headers.addAll(active.headers);
        req.headers['Range'] = 'bytes=$blockStart-$blockEnd';

        final resp = await _http.send(req).timeout(const Duration(seconds: 12));
        if (resp.statusCode == 403 || resp.statusCode == 410) {
          final refreshed =
              await resolveAudioStream(videoId, forceRefresh: true);
          if (refreshed == null) return null;
          active = refreshed;
          continue;
        }
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
          continue;
        }

        final builder = BytesBuilder(copy: false);
        await for (final chunk in resp.stream) {
          builder.add(chunk);
        }
        final data = builder.takeBytes();
        if (data.isNotEmpty) return data;
      } catch (_) {
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    return null;
  }

  static Future<void> _handleProxyRequest(HttpRequest request) async {
    try {
      final segs = request.uri.pathSegments;
      if (segs.length < 2 || segs.first != 's') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      final videoId = Uri.decodeComponent(segs[1]);
      var stream = await resolveAudioStream(videoId);
      stream ??= await resolveAudioStream(videoId, forceRefresh: true);
      if (stream == null) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }

      // Ensure total contentLength is known once (only if JSON omitted it)
      if (stream.contentLength <= 0) {
        final probed = await _probeStream(
          stream.url,
          stream.headers,
          fallbackMime: stream.mimeType,
        );
        if (probed != null && probed.contentLength > 0) {
          stream = _save(
            videoId,
            ResolvedAudioStream(
              url: stream.url,
              headers: stream.headers,
              clientUsed: stream.clientUsed,
              mimeType: probed.mimeType,
              contentLength: probed.contentLength,
            ),
          );
        }
      }

      final total = stream.contentLength;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);

      int start = 0;
      int end = total > 0 ? total - 1 : -1;
      bool isRange = false;

      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        isRange = true;
        final parts = rangeHeader.substring(6).split('-');
        start = int.tryParse(parts[0].trim()) ?? 0;
        if (parts.length > 1 && parts[1].trim().isNotEmpty) {
          final parsedEnd = int.tryParse(parts[1].trim());
          if (parsedEnd != null) {
            end = total > 0 ? min(parsedEnd, total - 1) : parsedEnd;
          }
        }
      }

      if (total > 0 && start >= total) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set('Content-Range', 'bytes */$total');
        await request.response.close();
        return;
      }

      final res = request.response;
      res.bufferOutput = false;
      res.statusCode =
          (isRange && total > 0) ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers.set(HttpHeaders.contentTypeHeader, stream.mimeType);
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

      if (total > 0) {
        final length = end - start + 1;
        res.headers.set(HttpHeaders.contentLengthHeader, length.toString());
        if (isRange) {
          res.headers.set('Content-Range', 'bytes $start-$end/$total');
        }
      }

      if (request.method == 'HEAD') {
        await res.close();
        return;
      }

      if (total <= 0) {
        await _streamUncachedFallback(videoId, stream, start, res);
        try {
          await res.close();
        } catch (_) {}
        return;
      }

      // Serve requested range block-by-block from RAM cache or live streaming pass-through
      int cursor = start;
      var activeStream = stream;

      while (cursor <= end) {
        final blockIdx = cursor ~/ _blockSize;
        final blockStart = blockIdx * _blockSize;
        final blockEnd = min(blockStart + _blockSize - 1, total - 1);
        final key = '$videoId:$blockIdx';

        final sliceStart = cursor - blockStart;
        final sliceEndExclusive = min(end, blockEnd) - blockStart + 1;

        // 1. Instant hit from RAM cache
        Uint8List? block = _getCachedBlock(key);
        if (block == null && _inFlightPrefetch.containsKey(key)) {
          block = await _inFlightPrefetch[key];
        }

        if (block != null && sliceStart < block.length) {
          final safeEnd = min(sliceEndExclusive, block.length);
          try {
            res.add(Uint8List.sublistView(block, sliceStart, safeEnd));
            await res.flush();
          } catch (_) {
            // Client closed socket (seek/skip)
            return;
          }
          // Keep next 1 MB (~60s) warm in RAM ahead of playback
          _triggerBlockPrefetch(videoId, activeStream, blockIdx + 1);
          cursor += (safeEnd - sliceStart);
          continue;
        }

        // 2. Cache miss (e.g., seek to new position): stream bytes directly to ExoPlayer
        //    as they arrive on the wire while populating the RAM cache simultaneously.
        bool servedBlock = false;
        for (int attempt = 0; attempt < 3 && !servedBlock; attempt++) {
          try {
            final req = http.Request('GET', Uri.parse(activeStream.url));
            req.headers.addAll(activeStream.headers);
            req.headers['Range'] = 'bytes=$blockStart-$blockEnd';

            final upstream =
                await _http.send(req).timeout(const Duration(seconds: 12));

            if (upstream.statusCode == 403 || upstream.statusCode == 410) {
              final refreshed =
                  await resolveAudioStream(videoId, forceRefresh: true);
              if (refreshed == null) break;
              activeStream = refreshed;
              continue;
            }
            if (upstream.statusCode != 200 && upstream.statusCode != 206) {
              await Future<void>.delayed(
                Duration(milliseconds: 200 * (attempt + 1)),
              );
              continue;
            }

            final blockBuilder = BytesBuilder(copy: false);
            int blockOffset = 0;

            await for (final chunk in upstream.stream) {
              blockBuilder.add(chunk);
              final chunkStart = blockOffset;
              final chunkEnd = blockOffset + chunk.length;
              blockOffset = chunkEnd;

              final writeFrom = max(chunkStart, sliceStart);
              final writeTo = min(chunkEnd, sliceEndExclusive);
              if (writeTo > writeFrom) {
                final relStart = writeFrom - chunkStart;
                final relEnd = writeTo - chunkStart;
                try {
                  res.add(
                    relStart == 0 && relEnd == chunk.length
                        ? chunk
                        : chunk.sublist(relStart, relEnd),
                  );
                } catch (_) {
                  // ExoPlayer cancelled socket during seek
                  return;
                }
                cursor += (writeTo - writeFrom);
              }
            }

            try {
              await res.flush();
            } catch (_) {
              return;
            }

            final fullBlock = blockBuilder.takeBytes();
            if (fullBlock.isNotEmpty) {
              _putCachedBlock(key, fullBlock);
              servedBlock = true;
              _triggerBlockPrefetch(videoId, activeStream, blockIdx + 1);
            }
          } catch (_) {
            await Future<void>.delayed(
              Duration(milliseconds: 250 * (attempt + 1)),
            );
          }
        }

        if (!servedBlock) break;
      }

      try {
        await res.close();
      } catch (_) {}
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  static Future<void> _streamUncachedFallback(
    String videoId,
    ResolvedAudioStream stream,
    int start,
    HttpResponse res,
  ) async {
    int cursor = start;
    var active = stream;
    while (true) {
      final chunkEnd = cursor + _blockSize - 1;
      final req = http.Request('GET', Uri.parse(active.url));
      req.headers.addAll(active.headers);
      req.headers['Range'] = 'bytes=$cursor-$chunkEnd';

      final upstream =
          await _http.send(req).timeout(const Duration(seconds: 12));
      if (upstream.statusCode != 200 && upstream.statusCode != 206) {
        invalidate(videoId);
        break;
      }
      int received = 0;
      await for (final data in upstream.stream) {
        try {
          res.add(data);
        } catch (_) {
          return;
        }
        received += data.length;
      }
      try {
        await res.flush();
      } catch (_) {
        return;
      }
      if (received == 0 || upstream.statusCode == 200) break;
      cursor += received;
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
    }

    // 1. Primary: VISIONOS 1.02 (fast-start: skips blocking pre-probe when length is in JSON)
    final vision = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'VISIONOS',
      clientIdHeader: '101',
      clientVersion: '1.02',
      userAgent: _visionOsUa,
      skipProbeIfKnownLength: !forceRefresh,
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

    // 2. Fallback: TVHTML5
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

    // 3. Fallback: ANDROID_VR (muxed format 18 + adaptive)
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

    // 4. Fallback: IOS (HLS + adaptive)
    final ios = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'IOS',
      clientIdHeader: '5',
      clientVersion: '20.11.6',
      userAgent: _iosUa,
      skipProbeIfKnownLength: false,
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

    // 5. Final fallback: youtube_explode_dart 3.1.0
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 10));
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
        if (probe != null) {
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
          .timeout(const Duration(seconds: 8));

      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map) return null;

      final playability = data['playabilityStatus'];
      if (playability is Map && playability['status'] != 'OK') {
        return null;
      }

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

      // Prefer M4A/AAC (itag 140) for universal ExoPlayer hardware decoding & fast seeking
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
        if (probe != null) {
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
        if (probe != null) {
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
            .timeout(const Duration(seconds: 6));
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
            headers: {
              ...headers,
              'Range': 'bytes=0-1023',
            },
          )
          .timeout(const Duration(seconds: 6));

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
