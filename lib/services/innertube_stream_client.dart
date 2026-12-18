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

class InnerTubeStreamClient {
  static final http.Client _http = _createHttpClient();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};
  static final Map<String, Future<ResolvedAudioStream?>> _inFlightResolve = {};
  static final Map<String, Set<String>> _failedClients = {};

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

  static const List<String> _pipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
  ];

  static http.Client _createHttpClient() {
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 10;
    return IOClient(io);
  }

  static void markClientFailed(String videoId, String? clientTag) {
    final cleanId = videoId.trim();
    final tag = (clientTag ?? '').trim();
    if (cleanId.isEmpty || tag.isEmpty) return;
    _failedClients.putIfAbsent(cleanId, () => <String>{}).add(tag);
    _cache.remove(cleanId);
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
          .timeout(const Duration(seconds: 4));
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
      if (stream != null &&
          !stream.isHls &&
          stream.needsProxy &&
          stream.contentLength > 0) {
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
    ).timeout(const Duration(seconds: 12), onTimeout: () => null);
    if (stream == null) return null;

    if (stream.isHls || !stream.needsProxy) {
      return PlayableTarget(
        url: stream.url,
        headers: stream.headers,
        clientUsed: stream.clientUsed,
        isHls: stream.isHls,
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

  static Future<ResolvedAudioStream?> _resolveInternal(
    String cleanId, {
    required bool forceRefresh,
  }) async {
    final vd = await _getVisitorData(forceRefresh: forceRefresh);
    final blocked = _failedClients[cleanId] ?? const <String>{};

    Future<List<ResolvedAudioStream>> runClient({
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
      return _fetchCandidatesFromInnerTube(
        videoId: cleanId,
        clientTag: clientTag,
        clientIdHeader: clientIdHeader,
        clientVersion: clientVersion,
        userAgent: userAgent,
        visitorData: vd,
        clientContext: ctx,
        blockedClients: blocked,
      );
    }

    // WAVE 1: Race VISIONOS (HLS + muxed), ANDROID_VR (muxed itag 18 + audio), and IOS in parallel (~1s)
    final wave1Lists = await Future.wait<List<ResolvedAudioStream>>([
      runClient(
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
      ),
      runClient(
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
      ),
      runClient(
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
      ),
    ]);

    final wave1 = wave1Lists
        .expand((l) => l)
        .where((s) => !blocked.contains(s.clientUsed))
        .toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));

    if (wave1.isNotEmpty) {
      return _save(cleanId, wave1.first);
    }

    // WAVE 2: Fallback race (TVHTML5 + youtube_explode_dart + Piped mirrors for flagged mobile IPs)
    final wave2Lists = await Future.wait<List<ResolvedAudioStream>>([
      runClient(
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
      ),
      _fetchFromYoutubeExplode(cleanId, blocked),
      _fetchFromPipedMirrors(cleanId, blocked),
    ]);

    final wave2 = wave2Lists
        .expand((l) => l)
        .where((s) => !blocked.contains(s.clientUsed))
        .toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));

    if (wave2.isNotEmpty) {
      return _save(cleanId, wave2.first);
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

  static Future<List<ResolvedAudioStream>> _fetchCandidatesFromInnerTube({
    required String videoId,
    required String clientTag,
    required String clientIdHeader,
    required String clientVersion,
    required String userAgent,
    required String? visitorData,
    required Map<String, dynamic> clientContext,
    required Set<String> blockedClients,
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

      // 1. Check HLS (extract pure audio-only .m3u8 AND keep master .m3u8 as backup)
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsCandidates = await _extractHlsCandidates(
          hlsUrl,
          headers,
          clientTag,
          blockedClients,
        );
        results.addAll(hlsCandidates);
        // Fast path: if verified audio-only HLS succeeded, return immediately
        if (hlsCandidates.any((c) => c.priority >= 95)) {
          return results;
        }
      }

      // 2. Check Muxed MP4 (itag 18 is PO-token-exempt on ANDROID_VR / VISIONOS / IOS)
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

      // 3. Check Adaptive Audio (itag 140 / 251)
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
    String masterHlsUrl,
    Map<String, String> headers,
    String clientTag,
    Set<String> blockedClients,
  ) async {
    final out = <ResolvedAudioStream>[];
    try {
      final masterUri = Uri.parse(masterHlsUrl);
      final res = await _http
          .get(masterUri, headers: headers)
          .timeout(const Duration(seconds: 5));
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
          final ok = await _verifyHlsMediaPlaylist(cand.uri, headers);
          if (ok) {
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

  static Future<bool> _verifyHlsMediaPlaylist(
    String playlistUrl,
    Map<String, String> headers,
  ) async {
    try {
      final plUri = Uri.parse(playlistUrl);
      final res = await _http
          .get(plUri, headers: headers)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200 || !res.body.contains('#EXTINF')) return false;

      final segments = <String>[];
      for (final rawLine in res.body.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        segments.add(plUri.resolve(line).toString());
      }
      if (segments.isEmpty) return false;

      final midSeg = segments[segments.length ~/ 2];
      final segRes = await _http
          .get(
            Uri.parse(midSeg),
            headers: {...headers, 'Range': 'bytes=0-1023'},
          )
          .timeout(const Duration(seconds: 4));
      return segRes.statusCode == 200 || segRes.statusCode == 206;
    } catch (_) {
      return false;
    }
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
          .timeout(const Duration(seconds: 4));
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

      // Quick open-range check so we know if native ExoPlayer can stream directly with zero proxy
      bool openOk = false;
      try {
        final openReq = http.Request('GET', Uri.parse(url));
        openReq.headers.addAll(headers);
        openReq.headers['Range'] = 'bytes=0-';
        final openResp =
            await _http.send(openReq).timeout(const Duration(seconds: 3));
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
          .timeout(const Duration(seconds: 6));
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

  // Fallback local proxy (only used when a stream rejects open-ended ranges)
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
