import 'dart:async';
import 'dart:convert';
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

/// Direct Native-ExoPlayer YouTube Audio Resolver (Zero Proxy Overhead)
/// Returns verified HTTPS audio streams + headers so Android ExoPlayer handles
/// seeking, buffering, and background playback natively at full CDN speed.
class InnerTubeStreamClient {
  static final http.Client _http = http.Client();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};
  static final Map<String, Future<ResolvedAudioStream?>> _inFlightResolve = {};

  static const String _visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _tvUa =
      'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

  static const String _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String _iosUa =
      'com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)';

  static void setActiveTrack(String videoId) {}

  static void invalidate(String videoId) {
    final clean = videoId.trim();
    _cache.remove(clean);
    _inFlightResolve.remove(clean);
  }

  static Future<void> prefetchTrack(String videoId) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return;
    try {
      await resolveAudioStream(clean);
    } catch (_) {}
  }

  static void prefetchQueue(List<String> videoIds) {
    final seen = <String>{};
    for (final rawId in videoIds) {
      final clean = rawId.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      if (seen.length > 4) break;
      prefetchTrack(clean);
    }
  }

  static Future<String?> getPlayableUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final stream = await resolveAudioStream(
      videoId,
      forceRefresh: forceRefresh,
    );
    return stream?.url;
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
        final ok = await _verifyOpenRange(url, hdrs);
        if (ok) {
          return _save(
            cleanId,
            ResolvedAudioStream(
              url: url,
              headers: hdrs,
              clientUsed: 'youtube_explode',
              mimeType: 'audio/mp4',
              contentLength: info.size.totalBytes,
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
          .timeout(const Duration(seconds: 7));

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

      // Highest-bitrate M4A/AAC (itag 140) first -> universal ExoPlayer seeking & crisp audio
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

        if (await _verifyOpenRange(url, headers)) {
          return ResolvedAudioStream(
            url: url,
            headers: headers,
            clientUsed: clientTag,
            mimeType: rawMime.isEmpty ? 'audio/mp4' : rawMime,
            contentLength: knownLen,
          );
        }
      }

      for (final f in muxed.whereType()) {
        final url = f['url'] as String?;
        if (url == null || url.isEmpty) continue;
        final knownLen = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final rawMime =
            (f['mimeType'] as String? ?? 'video/mp4').split(';').first.trim();
        if (await _verifyOpenRange(url, headers)) {
          return ResolvedAudioStream(
            url: url,
            headers: headers,
            clientUsed: '$clientTag-muxed',
            mimeType: rawMime.isEmpty ? 'video/mp4' : rawMime,
            contentLength: knownLen,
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

  static Future<bool> _verifyOpenRange(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final res = await _http
          .get(
            Uri.parse(url),
            headers: {...headers, 'Range': 'bytes=0-1023'},
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode == 200 || res.statusCode == 206;
    } catch (_) {
      return false;
    }
  }
}
