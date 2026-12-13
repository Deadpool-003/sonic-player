import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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

/// 2026 Cookieless YouTube Audio Resolver + Local 127.0.0.1 Bounded-Range Proxy
/// Fixes PO-token 403s, dropped ExoPlayer User-Agent headers, and open-ended Range 403s.
class InnerTubeStreamClient {
  static final http.Client _http = http.Client();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};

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
    _cache.remove(videoId.trim());
  }

  /// Returns a ready-to-play URL for just_audio:
  /// - For direct/adaptive streams: http://127.0.0.1:<port>/s/<videoId> (injects headers + 512KB bounded ranges)
  /// - For HLS manifests: direct .m3u8 URL
  static Future<String?> getPlayableUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final stream = await resolveAudioStream(
      videoId,
      forceRefresh: forceRefresh,
    );
    if (stream == null) return null;
    if (stream.isHls) return stream.url;

    await _ensureProxyStarted();
    final port = _proxyPort;
    if (port == null) return stream.url;

    final nonce = DateTime.now().millisecondsSinceEpoch;
    return 'http://127.0.0.1:$port/s/${Uri.encodeComponent(videoId.trim())}?t=$nonce';
  }

  static Future<void> _ensureProxyStarted() async {
    if (_proxyServer != null && _proxyPort != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _proxyServer = server;
    _proxyPort = server.port;
    server.listen(_handleProxyRequest, onError: (_) {});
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
      if (stream == null) {
        stream = await resolveAudioStream(videoId, forceRefresh: true);
      }
      if (stream == null) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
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

      // Stream upstream in bounded 512 KB chunks so YouTube never returns 403
      const int chunkSize = 512 * 1024;
      int cursor = start;
      final client = http.Client();

      try {
        while (total <= 0 || cursor <= end) {
          final chunkEnd =
              total > 0 ? min(cursor + chunkSize - 1, end) : cursor + chunkSize - 1;

          final upstreamReq = http.Request('GET', Uri.parse(stream.url));
          upstreamReq.headers.addAll(stream.headers);
          upstreamReq.headers['Range'] = 'bytes=$cursor-$chunkEnd';

          final streamed = await client
              .send(upstreamReq)
              .timeout(const Duration(seconds: 12));

          if (streamed.statusCode != 200 && streamed.statusCode != 206) {
            invalidate(videoId);
            break;
          }

          int receivedInChunk = 0;
          await for (final data in streamed.stream) {
            res.add(data);
            receivedInChunk += data.length;
          }
          await res.flush();

          if (receivedInChunk == 0) break;
          cursor += receivedInChunk;
          if (streamed.statusCode == 200) break;
        }
      } catch (_) {
        // Expected when ExoPlayer cancels socket on seek or track skip
      } finally {
        client.close();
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

    // 1. Primary: VISIONOS 1.02 (PO-token-exempt in late 2026)
    final vision = await _fetchFromInnerTube(
      videoId: cleanId,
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

    // 2. Fallback: TVHTML5 (7.20260707.07.00, no login / no PO token)
    final tv = await _fetchFromInnerTube(
      videoId: cleanId,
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

    // 3. Fallback: ANDROID_VR (includes PO-token-exempt muxed format 18)
    final vr = await _fetchFromInnerTube(
      videoId: cleanId,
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

    // 4. Fallback: IOS (HLS + adaptive audio)
    final ios = await _fetchFromInnerTube(
      videoId: cleanId,
      clientTag: 'IOS',
      clientIdHeader: '5',
      clientVersion: '20.11.6',
      userAgent: _iosUa,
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

    // 5. Final fallback: youtube_explode_dart 3.1.0 (audioOnly + muxed)
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 10));
      final candidates = <StreamInfo>[
        ...manifest.audioOnly.toList()
          ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond)),
        ...manifest.muxed,
      ];
      final hdrs = const {'User-Agent': _visionOsUa};
      for (final info in candidates.take(4)) {
        final url = info.url.toString();
        final probe = await _probeStream(url, hdrs, knownLen: info.size.totalBytes);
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

      audioFormats.sort((a, b) {
        final aMp4 = (a['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
        final bMp4 = (b['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
        if (aMp4 != bMp4) return bMp4.compareTo(aMp4);
        final aRate = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bRate = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bRate.compareTo(aRate);
      });

      // 1. Try adaptive audio streams first (M4A / Opus)
      for (final f in audioFormats.take(3)) {
        final url = f['url'] as String;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime = (f['mimeType'] as String? ?? 'audio/mp4').split(';').first.trim();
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

      // 2. Try muxed MP4 formats (itag 18 plays cleanly in ExoPlayer without PO tokens)
      for (final f in muxed.whereType()) {
        final url = f['url'] as String?;
        if (url == null || url.isEmpty) continue;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime = (f['mimeType'] as String? ?? 'video/mp4').split(';').first.trim();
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

      // 3. Try HLS manifest URL (.m3u8) directly supported by ExoPlayer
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
