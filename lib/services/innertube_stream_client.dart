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
  final bool needsProxy;
  final int priority;

  const ResolvedAudioStream({
    required this.url,
    required this.headers,
    required this.clientUsed,
    required this.mimeType,
    required this.contentLength,
    this.isHls = false,
    this.needsProxy = false,
    this.priority = 50,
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

class _CachedHlsBundle {
  final String playlistUrl;
  final Map<String, String> headers;
  final String rawPlaylistBody;
  final List<String> segmentUrls;
  final DateTime expiresAt;

  const _CachedHlsBundle({
    required this.playlistUrl,
    required this.headers,
    required this.rawPlaylistBody,
    required this.segmentUrls,
    required this.expiresAt,
  });
}

class _CachedSegment {
  final Uint8List bytes;
  final String contentType;

  const _CachedSegment(this.bytes, this.contentType);
}

class InnerTubeStreamClient {
  static final http.Client _http = _createHttpClient();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};
  static final Map<String, Future<ResolvedAudioStream?>> _inFlightResolve = {};
  static final Map<String, Set<String>> _failedClients = {};

  // Hybrid Instant-Start HLS cache:
  // - Stores parsed audio .m3u8 + first 2 segments (~10s of audio) in RAM
  // - Serves Segments 0..1 from RAM in ~1ms; Segments 2..N stream directly from YouTube HTTPS
  static final LinkedHashMap<String, _CachedHlsBundle> _hlsBundles =
      LinkedHashMap();
  static final LinkedHashMap<String, _CachedSegment> _hlsSegCache =
      LinkedHashMap();
  static final Map<String, Future<_CachedSegment?>> _inFlightSegFetch = {};
  static const int _maxCachedBundles = 24;
  static const int _maxCachedSegments = 48;

  static String? _visitorData;
  static DateTime? _visitorFetchedAt;
  static Future<String?>? _inFlightVisitor;

  static const int _blockSize = 512 * 1024;
  static const int _maxCachedBlocks = 48;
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

  static const List<String> _pipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
  ];

  static http.Client _createHttpClient() {
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..idleTimeout = const Duration(seconds: 25)
      ..maxConnectionsPerHost = 12;
    return IOClient(io);
  }

  static void markClientFailed(String videoId, String? clientTag) {
    final cleanId = videoId.trim();
    final tag = (clientTag ?? '').trim();
    if (cleanId.isEmpty || tag.isEmpty) return;
    _failedClients.putIfAbsent(cleanId, () => <String>{}).add(tag);
    _cache.remove(cleanId);
    _hlsBundles.remove(cleanId);
    _inFlightResolve.remove(cleanId);
  }

  static void clearFailedClients(String videoId) {
    _failedClients.remove(videoId.trim());
  }

  static Future<String?> _getVisitorData({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _visitorData != null &&
        _visitorFetchedAt != null &&
        DateTime.now().difference(_visitorFetchedAt!) <
            const Duration(minutes: 25)) {
      return _visitorData;
    }
    if (!forceRefresh && _inFlightVisitor != null) {
      return _inFlightVisitor;
    }

    final fut = () async {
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
            .timeout(const Duration(seconds: 3));
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body);
          final vd = j is Map
              ? (j['responseContext']?['visitorData'] as String?)
              : null;
          if (vd != null && vd.isNotEmpty) {
            _visitorData = vd;
            _visitorFetchedAt = DateTime.now();
            return vd;
          }
        }
      } catch (_) {}
      return _visitorData;
    }();

    _inFlightVisitor = fut;
    try {
      return await fut;
    } finally {
      if (identical(_inFlightVisitor, fut)) _inFlightVisitor = null;
    }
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
    _hlsBundles.remove(clean);
    _inFlightResolve.remove(clean);
    _hlsSegCache.removeWhere((k, _) => k.startsWith('$clean:'));
    _blockCache.removeWhere((k, _) => k.startsWith('$clean:'));
  }

  /// Warms URL + .m3u8 playlist + first 2 audio segments (~10s) in RAM so Next/Prev starts in <50ms
  static Future<void> prefetchTrack(String videoId) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return;
    try {
      await _ensureProxyStarted();
      final stream = await resolveAudioStream(clean);
      if (stream == null) return;
      if (stream.isHls) {
        final bundle = _hlsBundles[clean];
        if (bundle != null) {
          _warmHlsHeadSegments(clean, bundle, count: 2);
        }
      } else if (stream.needsProxy && stream.contentLength > 0) {
        _triggerBlockPrefetch(clean, stream, 0);
      }
    } catch (_) {}
  }

  static void prefetchQueue(List<String> videoIds) {
    final seen = <String>{};
    for (final rawId in videoIds) {
      final clean = rawId.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      if (seen.length > 4) break;
      unawaited(prefetchTrack(clean));
    }
  }

  static Future<PlayableTarget?> getPlayableTarget(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return null;
    setActiveTrack(clean);

    // Start local server in parallel with stream resolution
    final serverFuture = _ensureProxyStarted();

    final stream = await resolveAudioStream(
      clean,
      forceRefresh: forceRefresh,
    ).timeout(const Duration(seconds: 10), onTimeout: () => null);
    if (stream == null) return null;

    await serverFuture;
    final port = _proxyPort;

    // Hybrid Instant-Start HLS:
    // Serve cached .m3u8 + cached Segment 0..1 from 127.0.0.1 RAM (~1ms),
    // while Segments 2..N stream directly from YouTube's HTTPS CDN natively in ExoPlayer!
    if (stream.isHls) {
      final bundle = _hlsBundles[clean];
      if (port != null &&
          bundle != null &&
          DateTime.now().isBefore(bundle.expiresAt)) {
        _warmHlsHeadSegments(clean, bundle, count: 2);
        final nonce = DateTime.now().millisecondsSinceEpoch;
        return PlayableTarget(
          url:
              'http://127.0.0.1:$port/hls/${Uri.encodeComponent(clean)}.m3u8?t=$nonce',
          headers: stream.headers,
          clientUsed: stream.clientUsed,
          isHls: true,
        );
      }
      return PlayableTarget(
        url: stream.url,
        headers: stream.headers,
        clientUsed: stream.clientUsed,
        isHls: true,
      );
    }

    if (!stream.needsProxy || port == null) {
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
        final failed = _failedClients[cleanId];
        if (failed == null || !failed.contains(cached.stream.clientUsed)) {
          return cached.stream;
        }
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

  /// True First-Winner Race:
  /// Returns the INSTANT VISIONOS (or any other client) resolves a playable stream—
  /// NEVER blocks waiting for slower/failing clients!
  static Future<ResolvedAudioStream?> _resolveInternal(
    String cleanId, {
    required bool forceRefresh,
  }) async {
    final vd = await _getVisitorData(forceRefresh: forceRefresh);
    final blocked = _failedClients[cleanId] ?? const <String>{};

    Future<ResolvedAudioStream?> runSingleClient({
      required String clientTag,
      required String clientIdHeader,
      required String clientVersion,
      required String userAgent,
      required Map<String, dynamic> clientContext,
    }) async {
      final ctx = Map<String, dynamic>.from(clientContext);
      if (vd != null && vd.isNotEmpty) {
        ctx['visitorData'] = vd;
      }
      final list = await _fetchCandidatesFromInnerTube(
        videoId: cleanId,
        clientTag: clientTag,
        clientIdHeader: clientIdHeader,
        clientVersion: clientVersion,
        userAgent: userAgent,
        visitorData: vd,
        clientContext: ctx,
        blockedClients: blocked,
        verifyMidSegment: forceRefresh,
      );
      final valid =
          list.where((s) => !blocked.contains(s.clientUsed)).toList()
            ..sort((a, b) => b.priority.compareTo(a.priority));
      return valid.isNotEmpty ? valid.first : null;
    }

    // FAST PATH: VISIONOS audio-only HLS usually succeeds in ~350-500ms.
    // Launch VISIONOS immediately; if it hasn't won within 700ms (or fails),
    // race ANDROID_VR + IOS in parallel and return whichever wins FIRST.
    final completer = Completer<ResolvedAudioStream?>();
    int pending = 1;
    bool fallbacksLaunched = false;

    void finishOne(ResolvedAudioStream? candidate) {
      if (candidate != null && !completer.isCompleted) {
        completer.complete(candidate);
        return;
      }
      pending--;
      if (pending <= 0 && !completer.isCompleted) {
        completer.complete(null);
      }
    }

    void launchWave1Fallbacks() {
      if (fallbacksLaunched || completer.isCompleted) return;
      fallbacksLaunched = true;
      pending += 2;
      runSingleClient(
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
      ).then(finishOne, onError: (_) => finishOne(null));

      runSingleClient(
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
      ).then(finishOne, onError: (_) => finishOne(null));
    }

    final staggerTimer = Timer(const Duration(milliseconds: 700), () {
      launchWave1Fallbacks();
    });

    runSingleClient(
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
    ).then(
      (res) {
        if (res != null) {
          finishOne(res);
        } else {
          launchWave1Fallbacks();
          finishOne(null);
        }
      },
      onError: (_) {
        launchWave1Fallbacks();
        finishOne(null);
      },
    );

    final wave1Winner = await completer.future.timeout(
      const Duration(seconds: 7),
      onTimeout: () => null,
    );
    staggerTimer.cancel();

    if (wave1Winner != null) {
      return _save(cleanId, wave1Winner);
    }

    // WAVE 2 (First-winner race): TVHTML5 + youtube_explode + Piped mirrors
    final wave2Completer = Completer<ResolvedAudioStream?>();
    int w2Pending = 3;
    void finishW2(ResolvedAudioStream? c) {
      if (c != null && !wave2Completer.isCompleted) {
        wave2Completer.complete(c);
        return;
      }
      w2Pending--;
      if (w2Pending <= 0 && !wave2Completer.isCompleted) {
        wave2Completer.complete(null);
      }
    }

    runSingleClient(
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
    ).then(finishW2, onError: (_) => finishW2(null));

    _fetchFromYoutubeExplode(cleanId, blocked).then(
      (l) => finishW2(l.isNotEmpty ? l.first : null),
      onError: (_) => finishW2(null),
    );

    _fetchFromPipedMirrors(cleanId, blocked).then(
      (l) => finishW2(l.isNotEmpty ? l.first : null),
      onError: (_) => finishW2(null),
    );

    final wave2Winner = await wave2Completer.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => null,
    );
    if (wave2Winner != null) {
      return _save(cleanId, wave2Winner);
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

  static void _putHlsBundle(String videoId, _CachedHlsBundle bundle) {
    _hlsBundles.remove(videoId);
    _hlsBundles[videoId] = bundle;
    while (_hlsBundles.length > _maxCachedBundles) {
      _hlsBundles.remove(_hlsBundles.keys.first);
    }
  }

  static _CachedSegment? _getCachedSeg(String key) {
    final hit = _hlsSegCache.remove(key);
    if (hit != null) _hlsSegCache[key] = hit;
    return hit;
  }

  static void _putCachedSeg(String key, _CachedSegment seg) {
    if (seg.bytes.isEmpty) return;
    _hlsSegCache.remove(key);
    _hlsSegCache[key] = seg;
    while (_hlsSegCache.length > _maxCachedSegments) {
      _hlsSegCache.remove(_hlsSegCache.keys.first);
    }
  }

  static void _warmHlsHeadSegments(
    String videoId,
    _CachedHlsBundle bundle, {
    int count = 2,
  }) {
    final limit = min(count, bundle.segmentUrls.length);
    for (int i = 0; i < limit; i++) {
      _fetchHlsSegmentToRam(videoId, i, bundle.segmentUrls[i], bundle.headers);
    }
  }

  static Future<_CachedSegment?> _fetchHlsSegmentToRam(
    String videoId,
    int idx,
    String segUrl,
    Map<String, String> headers,
  ) {
    final key = '$videoId:$idx';
    final cached = _getCachedSeg(key);
    if (cached != null) return Future.value(cached);
    final running = _inFlightSegFetch[key];
    if (running != null) return running;

    final fut = () async {
      try {
        final res = await _http
            .get(Uri.parse(segUrl), headers: headers)
            .timeout(const Duration(seconds: 7));
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          final ct = (res.headers['content-type'] ?? 'audio/mp4')
              .split(';')
              .first
              .trim();
          final seg = _CachedSegment(
            res.bodyBytes,
            ct.isEmpty ? 'audio/mp4' : ct,
          );
          _putCachedSeg(key, seg);
          return seg;
        }
      } catch (_) {}
      return null;
    }();

    _inFlightSegFetch[key] = fut;
    return fut.whenComplete(() {
      if (identical(_inFlightSegFetch[key], fut)) {
        _inFlightSegFetch.remove(key);
      }
    });
  }

  static Future<List<ResolvedAudioStream>> _fetchCandidatesFromInnerTube({
    required String videoId,
    required String clientTag,
    required String clientIdHeader,
    required String clientVersion,
    required String userAgent,
    required String? visitorData,
    required Map<String, dynamic> clientContext,
    required Set<String> blockedClients,
    required bool verifyMidSegment,
  }) async {
    final results = <ResolvedAudioStream>[];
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
          .timeout(const Duration(seconds: 5));

      if (res.statusCode != 200) return results;
      final data = jsonDecode(res.body);
      if (data is! Map) return results;

      final playability = data['playabilityStatus'];
      if (playability is Map && playability['status'] != 'OK') return results;

      final streaming = data['streamingData'];
      if (streaming is! Map) return results;

      final headers = <String, String>{'User-Agent': userAgent};
      final hlsUrl = streaming['hlsManifestUrl'] as String?;

      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsCandidates = await _extractHlsCandidates(
          videoId,
          hlsUrl,
          headers,
          clientTag,
          blockedClients,
          verifyMidSegment: verifyMidSegment,
        );
        results.addAll(hlsCandidates);
        if (hlsCandidates.any((c) => c.priority >= 95)) {
          return results;
        }
      }

      final muxed = (streaming['formats'] as List?) ?? const [];
      if (!blockedClients.contains('$clientTag-muxed')) {
        for (final f in muxed.whereType()) {
          final url = f['url'] as String?;
          if (url == null || url.isEmpty) continue;
          final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
          final rawMime =
              (f['mimeType'] as String? ?? 'video/mp4').split(';').first.trim();
          final probe = await _probeHttpStream(
            url,
            headers,
            knownLen: knownLen,
            fallbackMime: rawMime,
          );
          if (probe != null) {
            results.add(
              ResolvedAudioStream(
                url: url,
                headers: headers,
                clientUsed: '$clientTag-muxed',
                mimeType: probe.mimeType,
                contentLength: probe.contentLength,
                isHls: false,
                needsProxy: !probe.openRangeOk,
                priority: probe.openRangeOk ? 85 : 65,
              ),
            );
            break;
          }
        }
      }

      final adaptive = (streaming['adaptiveFormats'] as List?) ?? const [];
      if (!blockedClients.contains(clientTag)) {
        final audioFormats = [];
        for (final f in adaptive.whereType()) {
          final mime = (f['mimeType'] as String? ?? '').toLowerCase();
          final url = f['url'] as String?;
          if (mime.startsWith('audio/') && url != null && url.isNotEmpty) {
            audioFormats.add(f);
          }
        }
        audioFormats.sort((a, b) {
          final aMp4 =
              (a['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
          final bMp4 =
              (b['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
          if (aMp4 != bMp4) return bMp4.compareTo(aMp4);
          final aRate = (a['bitrate'] as num?)?.toInt() ?? 0;
          final bRate = (b['bitrate'] as num?)?.toInt() ?? 0;
          return bRate.compareTo(aRate);
        });

        for (final f in audioFormats.take(2)) {
          final url = f['url'] as String;
          final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
          final rawMime =
              (f['mimeType'] as String? ?? 'audio/mp4').split(';').first.trim();
          final probe = await _probeHttpStream(
            url,
            headers,
            knownLen: knownLen,
            fallbackMime: rawMime,
          );
          if (probe != null) {
            results.add(
              ResolvedAudioStream(
                url: url,
                headers: headers,
                clientUsed: clientTag,
                mimeType: probe.mimeType,
                contentLength: probe.contentLength,
                isHls: false,
                needsProxy: !probe.openRangeOk,
                priority: probe.openRangeOk ? 92 : 70,
              ),
            );
            break;
          }
        }
      }
    } catch (_) {}
    return results;
  }

  static Future<List<ResolvedAudioStream>> _extractHlsCandidates(
    String videoId,
    String masterHlsUrl,
    Map<String, String> headers,
    String clientTag,
    Set<String> blockedClients, {
    required bool verifyMidSegment,
  }) async {
    final out = <ResolvedAudioStream>[];
    try {
      final masterUri = Uri.parse(masterHlsUrl);
      final res = await _http
          .get(masterUri, headers: headers)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200 || !res.body.contains('#EXTM3U')) return out;

      final audioTag = '$clientTag-hls-audio';
      final masterTag = '$clientTag-hls-master';

      if (!blockedClients.contains(audioTag)) {
        final audioTracks = <({String uri, int score})>[];
        for (final line in res.body.split(RegExp(r'\r?\n'))) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('#EXT-X-MEDIA:') ||
              !trimmed.contains('TYPE=AUDIO')) {
            continue;
          }
          final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
          if (uriMatch == null) continue;
          final rawUri = uriMatch.group(1)!;
          if (rawUri.isEmpty) continue;
          final resolvedUri = masterUri.resolve(rawUri).toString();

          int score = 10;
          if (trimmed.contains('DEFAULT=YES')) score += 100;
          if (trimmed.contains('AUTOSELECT=YES')) score += 20;
          if (resolvedUri.contains('/itag/234/') ||
              trimmed.contains('GROUP-ID="234"')) {
            score += 50;
          } else if (resolvedUri.contains('/itag/140/') ||
              trimmed.contains('GROUP-ID="140"')) {
            score += 45;
          } else if (resolvedUri.contains('/itag/233/') ||
              trimmed.contains('GROUP-ID="233"')) {
            score += 20;
          }
          if (trimmed.toLowerCase().contains('descriptive')) score -= 80;
          audioTracks.add((uri: resolvedUri, score: score));
        }

        audioTracks.sort((a, b) => b.score.compareTo(a.score));
        for (final cand in audioTracks.take(2)) {
          final bundle = await _fetchAndCacheHlsPlaylist(
            videoId,
            cand.uri,
            headers,
            verifyMidSegment: verifyMidSegment,
          );
          if (bundle != null) {
            // Immediately start downloading Segment 0 + 1 into RAM while returning!
            _warmHlsHeadSegments(videoId, bundle, count: 2);
            out.add(
              ResolvedAudioStream(
                url: cand.uri,
                headers: headers,
                clientUsed: audioTag,
                mimeType: 'application/vnd.apple.mpegurl',
                contentLength: 0,
                isHls: true,
                needsProxy: false,
                priority: 100,
              ),
            );
            break;
          }
        }
      }

      if (!blockedClients.contains(masterTag)) {
        out.add(
          ResolvedAudioStream(
            url: masterHlsUrl,
            headers: headers,
            clientUsed: masterTag,
            mimeType: 'application/vnd.apple.mpegurl',
            contentLength: 0,
            isHls: true,
            needsProxy: false,
            priority: 80,
          ),
        );
      }
    } catch (_) {}
    return out;
  }

  static Future<_CachedHlsBundle?> _fetchAndCacheHlsPlaylist(
    String videoId,
    String playlistUrl,
    Map<String, String> headers, {
    required bool verifyMidSegment,
  }) async {
    try {
      final plUri = Uri.parse(playlistUrl);
      final res = await _http
          .get(plUri, headers: headers)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200 || !res.body.contains('#EXTINF')) return null;

      final segments = <String>[];
      final normalizedLines = <String>[];

      for (final rawLine in res.body.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#')) {
          // Ensure any relative URI inside #EXT-X-MAP or #EXT-X-KEY becomes absolute https://
          if (line.contains('URI="')) {
            final rewritten = line.replaceAllMapped(
              RegExp(r'URI="([^"]+)"'),
              (m) => 'URI="${plUri.resolve(m.group(1)!).toString()}"',
            );
            normalizedLines.add(rewritten);
          } else {
            normalizedLines.add(line);
          }
        } else {
          final absUrl = plUri.resolve(line).toString();
          segments.add(absUrl);
          normalizedLines.add(absUrl);
        }
      }
      if (segments.isEmpty) return null;

      if (verifyMidSegment) {
        final midSeg = segments[segments.length ~/ 2];
        final segRes = await _http
            .get(
              Uri.parse(midSeg),
              headers: {...headers, 'Range': 'bytes=0-1023'},
            )
            .timeout(const Duration(seconds: 4));
        if (segRes.statusCode != 200 && segRes.statusCode != 206) return null;
      }

      final bundle = _CachedHlsBundle(
        playlistUrl: playlistUrl,
        headers: headers,
        rawPlaylistBody: '${normalizedLines.join('\n')}\n',
        segmentUrls: segments,
        expiresAt: DateTime.now().add(const Duration(minutes: 90)),
      );
      _putHlsBundle(videoId, bundle);
      return bundle;
    } catch (_) {
      return null;
    }
  }

  /// Builds the hybrid .m3u8 served to ExoPlayer:
  /// - Segments 0 & 1 (when cached or actively prefetching) point to 127.0.0.1 RAM (~1ms!)
  /// - Segments 2..N point DIRECTLY to YouTube's https:// CDN (100% native background & seek!)
  static String _buildHybridPlaylist(
    String videoId,
    _CachedHlsBundle bundle,
    int port,
  ) {
    final encodedId = Uri.encodeComponent(videoId);
    final out = StringBuffer();
    int segIdx = 0;

    for (final line in bundle.rawPlaylistBody.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('#')) {
        out.writeln(trimmed);
      } else {
        final key = '$videoId:$segIdx';
        final useLocalHead = segIdx < 2 &&
            (_hlsSegCache.containsKey(key) ||
                _inFlightSegFetch.containsKey(key));
        if (useLocalHead) {
          out.writeln('http://127.0.0.1:$port/seg/$encodedId/$segIdx');
        } else {
          out.writeln(trimmed);
        }
        segIdx++;
      }
    }
    return out.toString();
  }

  static Future<({int contentLength, String mimeType, bool openRangeOk})?>
      _probeHttpStream(
    String url,
    Map<String, String> headers, {
    int knownLen = 0,
    String fallbackMime = 'audio/mp4',
  }) async {
    try {
      final int midOffset = knownLen > 1400000 ? 1200000 : 0;
      final res = await _http
          .get(
            Uri.parse(url),
            headers: {...headers, 'Range': 'bytes=$midOffset-${midOffset + 1023}'},
          )
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200 && res.statusCode != 206) return null;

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

      bool openOk = false;
      try {
        final openReq = http.Request('GET', Uri.parse(url));
        openReq.headers.addAll(headers);
        openReq.headers['Range'] = 'bytes=0-';
        final openResp =
            await _http.send(openReq).timeout(const Duration(seconds: 2));
        openOk = openResp.statusCode == 200 || openResp.statusCode == 206;
        unawaited(openResp.stream.drain<void>().catchError((_) {}));
      } catch (_) {}

      return (
        contentLength: totalLen,
        mimeType: ct.isEmpty ? fallbackMime : ct,
        openRangeOk: openOk,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<ResolvedAudioStream>> _fetchFromYoutubeExplode(
    String cleanId,
    Set<String> blocked,
  ) async {
    if (blocked.contains('youtube_explode')) return const [];
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 5));
      final candidates = <StreamInfo>[
        ...manifest.muxed,
        ...manifest.audioOnly.toList()
          ..sort(
            (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
          ),
      ];
      final hdrs = const {'User-Agent': _visionOsUa};
      for (final info in candidates.take(3)) {
        final url = info.url.toString();
        final probe = await _probeHttpStream(
          url,
          hdrs,
          knownLen: info.size.totalBytes,
        );
        if (probe != null && probe.contentLength > 0) {
          return [
            ResolvedAudioStream(
              url: url,
              headers: hdrs,
              clientUsed: 'youtube_explode',
              mimeType: probe.mimeType,
              contentLength: probe.contentLength,
              isHls: false,
              needsProxy: !probe.openRangeOk,
              priority: probe.openRangeOk ? 75 : 55,
            ),
          ];
        }
      }
    } catch (_) {
    } finally {
      yt.close();
    }
    return const [];
  }

  static Future<List<ResolvedAudioStream>> _fetchFromPipedMirrors(
    String cleanId,
    Set<String> blocked,
  ) async {
    if (blocked.contains('piped_mirror')) return const [];
    final results = await Future.wait<ResolvedAudioStream?>(
      _pipedInstances.map((base) async {
        try {
          final res = await _http
              .get(Uri.parse('$base/streams/$cleanId'))
              .timeout(const Duration(seconds: 4));
          if (res.statusCode != 200) return null;
          final data = jsonDecode(res.body);
          if (data is! Map) return null;

          final hls = data['hls'] as String?;
          if (hls != null && hls.startsWith('https://')) {
            return ResolvedAudioStream(
              url: hls,
              headers: const {'User-Agent': _visionOsUa},
              clientUsed: 'piped_mirror',
              mimeType: 'application/vnd.apple.mpegurl',
              contentLength: 0,
              isHls: true,
              needsProxy: false,
              priority: 72,
            );
          }

          final audios = (data['audioStreams'] as List?) ?? const [];
          for (final a in audios.whereType()) {
            final url = a['url'] as String?;
            final mime = (a['mimeType'] as String? ?? 'audio/mp4').toLowerCase();
            if (url != null && url.startsWith('https://') && mime.contains('mp4')) {
              return ResolvedAudioStream(
                url: url,
                headers: const {'User-Agent': _visionOsUa},
                clientUsed: 'piped_mirror',
                mimeType: 'audio/mp4',
                contentLength: (a['contentLength'] as num?)?.toInt() ?? 0,
                isHls: false,
                needsProxy: false,
                priority: 70,
              );
            }
          }
        } catch (_) {}
        return null;
      }),
    );
    return results.whereType<ResolvedAudioStream>().toList();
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
      if (segs.isEmpty) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      // 1. Instant RAM-served hybrid .m3u8 playlist
      if (segs.first == 'hls' && segs.length >= 2) {
        var idPart = Uri.decodeComponent(segs[1]);
        if (idPart.endsWith('.m3u8')) {
          idPart = idPart.substring(0, idPart.length - 5);
        }
        final bundle = _hlsBundles[idPart];
        final port = _proxyPort;
        if (bundle == null || port == null) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        final bodyBytes = utf8.encode(_buildHybridPlaylist(idPart, bundle, port));
        res.statusCode = HttpStatus.ok;
        res.contentLength = bodyBytes.length;
        res.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/vnd.apple.mpegurl',
        );
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        if (request.method != 'HEAD') {
          res.add(bodyBytes);
        }
        await res.close();
        return;
      }

      // 2. Instant RAM-served head segment (Segment 0 or 1); redirects cleanly if uncached
      if (segs.first == 'seg' && segs.length >= 3) {
        final videoId = Uri.decodeComponent(segs[1]);
        final idx = int.tryParse(segs[2]) ?? -1;
        final bundle = _hlsBundles[videoId];
        if (bundle == null || idx < 0 || idx >= bundle.segmentUrls.length) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }

        final key = '$videoId:$idx';
        var cached = _getCachedSeg(key);
        if (cached == null && _inFlightSegFetch.containsKey(key)) {
          cached = await _inFlightSegFetch[key]?.timeout(
            const Duration(seconds: 4),
            onTimeout: () => null,
          );
        }
        if (closed) return;

        if (cached != null) {
          res.statusCode = HttpStatus.ok;
          res.contentLength = cached.bytes.length;
          res.headers.set(HttpHeaders.contentTypeHeader, cached.contentType);
          res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          if (request.method != 'HEAD') {
            res.add(cached.bytes);
          }
          await res.close();
          return;
        }

        // Seamless fallback redirect straight to YouTube CDN segment
        res.statusCode = HttpStatus.found;
        res.headers.set(HttpHeaders.locationHeader, bundle.segmentUrls[idx]);
        await res.close();
        return;
      }

      // 3. Fallback ranged byte proxy (only for rare non-HLS tracks)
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
