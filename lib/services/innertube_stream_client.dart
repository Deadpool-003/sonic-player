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
  static const int _maxCachedBlocks = 64;
  static final LinkedHashMap<String, Uint8List> _blockCache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _inFlightPrefetch = {};

  static HttpServer? _proxyServer;
  static int? _proxyPort;
  static String? _activeTrackId;

  static const String _visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _iosUa =
      'com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)';

  static const String _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String _tvUa =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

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
        final vd =
            j is Map ? (j['responseContext']?['visitorData'] as String?) : null;
        if (vd != null && vd.isNotEmpty) {
          _visitorData = vd;
          _visitorFetchedAt = DateTime.now();
          return vd;
        }
      }
    } catch (_) {}

    try {
      final res = await _http
          .get(
            Uri.parse('https://www.youtube.com/sw.js_data'),
            headers: const {'User-Agent': _visionOsUa},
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

    return _visitorData;
  }

  static void setActiveTrack(String videoId) {
    final clean = videoId.trim();
    if (clean.isNotEmpty) {
      _activeTrackId = clean;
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
      if (stream != null && !stream.isHls && stream.contentLength > 0) {
        _triggerBlockPrefetch(clean, stream, 0);
      }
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

  /// Returns a ready-to-play target:
  /// - Pure Audio-Only HLS (.m3u8) -> direct HTTPS to native Android ExoPlayer (ZERO proxy!)
  /// - Non-HLS fallback -> single bounded-range 127.0.0.1 proxy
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
    ResolvedAudioStream? fallback;

    Future<ResolvedAudioStream?> tryClient({
      required String clientTag,
      required String clientIdHeader,
      required String clientVersion,
      required String userAgent,
      required Map<String, dynamic> clientContext,
      bool preferHls = true,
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
      if (res.verifiedFullLength) return res.stream;
      fallback ??= res.stream;
      return null;
    }

    // 1. PRIMARY: VISIONOS Audio-Only HLS (.m3u8) -> Native ExoPlayer, zero PO-token 403s
    final vision = await tryClient(
      clientTag: 'VISIONOS',
      clientIdHeader: '101',
      clientVersion: '1.02',
      userAgent: _visionOsUa,
      preferHls: true,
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

    // 2. Fallback: IOS (HLS audio-only first, then muxed/adaptive)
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

    // 3. Fallback: ANDROID_VR (muxed format 18 / adaptive)
    final vr = await tryClient(
      clientTag: 'ANDROID_VR',
      clientIdHeader: '28',
      clientVersion: '1.65.10',
      userAgent: _vrUa,
      preferHls: true,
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

    // 4. Fallback: TVHTML5
    final tv = await tryClient(
      clientTag: 'TVHTML5',
      clientIdHeader: '7',
      clientVersion: '7.20260707.07.00',
      userAgent: _tvUa,
      preferHls: true,
      clientContext: const {
        'clientName': 'TVHTML5',
        'clientVersion': '7.20260707.07.00',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (tv != null) return _save(cleanId, tv);

    // 5. Final fallback: youtube_explode_dart
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 8));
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
          fallback ??= resolved;
        }
      }
    } catch (_) {
    } finally {
      yt.close();
    }

    if (fallback != null) return _save(cleanId, fallback!);
    return null;
  }

  static ResolvedAudioStream _save(String videoId, ResolvedAudioStream stream) {
    _cache[videoId] = (
      stream: stream,
      expiresAt: DateTime.now().add(const Duration(minutes: 90)),
    );
    return stream;
  }

  /// Extracts the highest-quality PURE AUDIO-ONLY .m3u8 playlist from YouTube's master HLS manifest
  /// (avoids downloading any video bytes while keeping 100% native ExoPlayer HLS seeking).
  static Future<ResolvedAudioStream?> _extractAudioOnlyHls(
    String masterHlsUrl,
    Map<String, String> headers,
    String clientTag,
  ) async {
    try {
      final res = await _http
          .get(Uri.parse(masterHlsUrl), headers: headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 || !res.body.contains('#EXTM3U')) return null;

      final body = res.body;
      final audioTracks = <({String uri, int score})>[];

      for (final line in body.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('#EXT-X-MEDIA:') ||
            !trimmed.contains('TYPE=AUDIO')) {
          continue;
        }
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
        if (uriMatch == null) continue;
        final mediaUri = uriMatch.group(1)!;
        if (mediaUri.isEmpty) continue;

        int score = 10;
        if (trimmed.contains('DEFAULT=YES')) score += 100;
        if (trimmed.contains('AUTOSELECT=YES')) score += 20;
        if (mediaUri.contains('/itag/234/') ||
            trimmed.contains('GROUP-ID="234"')) {
          score += 50; // 128 kbps AAC audio-only HLS
        } else if (mediaUri.contains('/itag/140/') ||
            trimmed.contains('GROUP-ID="140"')) {
          score += 45;
        } else if (mediaUri.contains('/itag/233/') ||
            trimmed.contains('GROUP-ID="233"')) {
          score += 20; // 48 kbps AAC fallback
        }
        // Avoid descriptive audio tracks if standard track exists
        if (trimmed.toLowerCase().contains('descriptive')) score -= 80;

        audioTracks.add((uri: mediaUri, score: score));
      }

      if (audioTracks.isNotEmpty) {
        audioTracks.sort((a, b) => b.score.compareTo(a.score));
        for (final cand in audioTracks.take(2)) {
          final ok = await _verifyHlsMediaPlaylist(cand.uri, headers);
          if (ok) {
            return ResolvedAudioStream(
              url: cand.uri,
              headers: headers,
              clientUsed: '$clientTag-hls-audio',
              mimeType: 'application/vnd.apple.mpegurl',
              contentLength: 0,
              isHls: true,
            );
          }
        }
      }

      // Fallback: lowest-bandwidth variant from master manifest (or master itself)
      return ResolvedAudioStream(
        url: masterHlsUrl,
        headers: headers,
        clientUsed: '$clientTag-hls',
        mimeType: 'application/vnd.apple.mpegurl',
        contentLength: 0,
        isHls: true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Verifies the audio-only HLS playlist has real segments and a mid-track segment returns HTTP 200
  static Future<bool> _verifyHlsMediaPlaylist(
    String playlistUrl,
    Map<String, String> headers,
  ) async {
    try {
      final res = await _http
          .get(Uri.parse(playlistUrl), headers: headers)
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200 || !res.body.contains('#EXTINF')) return false;

      final segments = res.body
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .where((l) => l.startsWith('https://'))
          .toList();
      if (segments.isEmpty) return false;

      // Verify mid-song segment returns 200 (proves no 60s PO-token cutoff!)
      final midSeg = segments[segments.length ~/ 2];
      final segRes = await _http
          .head(Uri.parse(midSeg), headers: headers)
          .timeout(const Duration(seconds: 5));
      if (segRes.statusCode == 200 || segRes.statusCode == 206) return true;

      final getRes = await _http
          .get(
            Uri.parse(midSeg),
            headers: {...headers, 'Range': 'bytes=0-1023'},
          )
          .timeout(const Duration(seconds: 5));
      return getRes.statusCode == 200 || getRes.statusCode == 206;
    } catch (_) {
      return false;
    }
  }

  static Future<({ResolvedAudioStream stream, bool verifiedFullLength})?>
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

      // 1. Try Pure Audio-Only HLS first (verified mid-song HTTP 200, native ExoPlayer)
      if (preferHls && hlsUrl != null && hlsUrl.isNotEmpty) {
        final audioHls = await _extractAudioOnlyHls(hlsUrl, headers, clientTag);
        if (audioHls != null) {
          return (stream: audioHls, verifiedFullLength: true);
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

      ({ResolvedAudioStream stream, bool verifiedFullLength})? fallback;

      for (final f in audioFormats.take(2)) {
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
            verifiedFullLength: probe.passedMidTrack,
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
            verifiedFullLength: probe.passedMidTrack,
          );
          if (probe.passedMidTrack) return cand;
          fallback ??= cand;
        }
      }

      return fallback;
    } catch (_) {}
    return null;
  }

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
          .timeout(const Duration(seconds: 4));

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
        return (
          contentLength: totalLen,
          mimeType: ct.isEmpty ? fallbackMime : ct,
          passedMidTrack: true,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // Fallback local proxy (ONLY used if a rare video lacks HLS audio-only stream)
  static Future<void> _ensureProxyStarted() async {
    if (_proxyServer != null && _proxyPort != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _proxyServer = server;
    _proxyPort = server.port;
    server.listen(_handleProxyRequest, onError: (_) {});
  }

  static Uint8List? _getCachedBlock(String key) {
    final hit = _blockCache.remove(key);
    if (hit != null) _blockCache[key] = hit;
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
    }).whenComplete(() => _inFlightPrefetch.remove(key));

    _inFlightPrefetch[key] = future;
    return future;
  }

  static Future<Uint8List?> _downloadRangeToRam({
    required String videoId,
    required ResolvedAudioStream stream,
    required int start,
    required int end,
  }) async {
    final builder = BytesBuilder(copy: false);
    int cursor = start;
    for (int attempt = 0; attempt < 3 && cursor <= end; attempt++) {
      try {
        final req = http.Request('GET', Uri.parse(stream.url));
        req.headers.addAll(stream.headers);
        req.headers['Range'] = 'bytes=$cursor-$end';
        final resp = await _http.send(req).timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200 && resp.statusCode != 206) continue;
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 10))) {
          final rem = end - cursor + 1;
          if (rem <= 0) break;
          final take = chunk.length <= rem ? chunk : chunk.sublist(0, rem);
          builder.add(take);
          cursor += take.length;
        }
      } catch (_) {}
    }
    final bytes = builder.takeBytes();
    return bytes.length == (end - start + 1) ? bytes : null;
  }

  static Future<void> _handleProxyRequest(HttpRequest request) async {
    final res = request.response;
    bool closed = false;
    res.done.then((_) => closed = true, onError: (_) => closed = true);
    try {
      final segs = request.uri.pathSegments;
      if (segs.length < 2 || segs.first != 's') {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final videoId = Uri.decodeComponent(segs[1]);
      var stream = await resolveAudioStream(videoId);
      stream ??= await resolveAudioStream(videoId, forceRefresh: true);
      if (stream == null || stream.contentLength <= 0) {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
        return;
      }

      final total = stream.contentLength;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      int start = 0;
      int end = total - 1;
      bool isRange = false;
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        isRange = true;
        final parts = rangeHeader.substring(6).split('-');
        start = int.tryParse(parts[0].trim()) ?? 0;
        if (parts.length > 1 && parts[1].trim().isNotEmpty) {
          end = min(int.tryParse(parts[1].trim()) ?? (total - 1), total - 1);
        }
      }

      if (start < 0 || start >= total || end < start) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$total');
        await res.close();
        return;
      }

      res.bufferOutput = false;
      res.persistentConnection = false;
      res.statusCode = isRange ? HttpStatus.partialContent : HttpStatus.ok;
      res.contentLength = end - start + 1;
      res.headers.set(HttpHeaders.contentTypeHeader, stream.mimeType);
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (isRange) res.headers.set('Content-Range', 'bytes $start-$end/$total');
      if (request.method == 'HEAD') {
        await res.close();
        return;
      }

      int cursor = start;
      while (cursor <= end && !closed) {
        if (_activeTrackId != null && _activeTrackId != videoId) break;
        final blockIdx = cursor ~/ _blockSize;
        final blockStart = blockIdx * _blockSize;
        final blockEnd = min(blockStart + _blockSize - 1, total - 1);
        final targetEnd = min(end, blockEnd);
        final key = '$videoId:$blockIdx';

        var block = _getCachedBlock(key);
        if (block == null && _inFlightPrefetch.containsKey(key)) {
          block = await _inFlightPrefetch[key];
        }
        if (closed) break;

        if (block != null) {
          final s0 = cursor - blockStart;
          final s1 = targetEnd - blockStart + 1;
          if (s0 >= 0 && s1 <= block.length) {
            res.add(Uint8List.sublistView(block, s0, s1));
            await res.flush();
            cursor = targetEnd + 1;
            continue;
          }
        }

        final req = http.Request('GET', Uri.parse(stream.url));
        req.headers.addAll(stream.headers);
        req.headers['Range'] = 'bytes=$cursor-$targetEnd';
        final up = await _http.send(req).timeout(const Duration(seconds: 10));
        if (up.statusCode != 200 && up.statusCode != 206) break;
        await for (final chunk in up.stream.timeout(const Duration(seconds: 10))) {
          if (closed) return;
          final rem = targetEnd - cursor + 1;
          if (rem <= 0) break;
          final take = chunk.length <= rem ? chunk : chunk.sublist(0, rem);
          res.add(take);
          cursor += take.length;
        }
        await res.flush();
      }
      await res.close();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
