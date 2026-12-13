import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class ResolvedAudioStream {
  final String url;
  final Map<String, String> headers;
  final String clientUsed;

  const ResolvedAudioStream({
    required this.url,
    required this.headers,
    required this.clientUsed,
  });
}

/// Cookieless 2026 YouTube Audio Stream Resolver
/// Primary: ANDROID_VR (1.65.10 / 1.60.19) -> Fallback: IOS -> YoutubeExplode 3.1.0
class InnerTubeStreamClient {
  static final http.Client _http = http.Client();
  static final Map<String, ({ResolvedAudioStream stream, DateTime expiresAt})>
      _cache = {};

  static const String _vrUserAgent =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String _vrFallbackUserAgent =
      'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; Quest 3 Build/SQ3A.220605.009.A1) gzip';

  static const String _iosUserAgent =
      'com.google.ios.youtube/20.11.6 (iPhone10,4; U; CPU iOS 16_7_7 like Mac OS X)';

  static void invalidate(String videoId) {
    _cache.remove(videoId);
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

    // 1. Primary: ANDROID_VR 1.65.10 (no PO token required)
    final vr1 = await _fetchFromInnerTube(
      videoId: cleanId,
      clientName: 'ANDROID_VR',
      clientIdHeader: '28',
      clientVersion: '1.65.10',
      userAgent: _vrUserAgent,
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
    if (vr1 != null) return _saveAndReturn(cleanId, vr1);

    // 2. Fallback: ANDROID_VR 1.60.19
    final vr2 = await _fetchFromInnerTube(
      videoId: cleanId,
      clientName: 'ANDROID_VR_1_60',
      clientIdHeader: '28',
      clientVersion: '1.60.19',
      userAgent: _vrFallbackUserAgent,
      clientContext: const {
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.60.19',
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (vr2 != null) return _saveAndReturn(cleanId, vr2);

    // 3. Fallback: iOS InnerTube client
    final ios = await _fetchFromInnerTube(
      videoId: cleanId,
      clientName: 'IOS',
      clientIdHeader: '5',
      clientVersion: '20.11.6',
      userAgent: _iosUserAgent,
      clientContext: const {
        'clientName': 'IOS',
        'clientVersion': '20.11.6',
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone10,4',
        'osName': 'iPhone',
        'osVersion': '16.7.7.20H330',
        'hl': 'en',
        'gl': 'IN',
      },
    );
    if (ios != null) return _saveAndReturn(cleanId, ios);

    // 4. Final fallback: youtube_explode_dart 3.1.0
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streams
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 10));
      final audioStreams = manifest.audioOnly.toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));

      for (final info in audioStreams) {
        final url = info.url.toString();
        final hdrs = const {'User-Agent': _vrUserAgent};
        if (await _verifyStreamReachable(url, hdrs)) {
          return _saveAndReturn(
            cleanId,
            ResolvedAudioStream(
              url: url,
              headers: hdrs,
              clientUsed: 'youtube_explode',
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

  static ResolvedAudioStream _saveAndReturn(
    String videoId,
    ResolvedAudioStream stream,
  ) {
    _cache[videoId] = (
      stream: stream,
      expiresAt: DateTime.now().add(const Duration(minutes: 90)),
    );
    return stream;
  }

  static Future<ResolvedAudioStream?> _fetchFromInnerTube({
    required String videoId,
    required String clientName,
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

      final adaptive = (streaming['adaptiveFormats'] as List?) ?? const [];
      final muxed = (streaming['formats'] as List?) ?? const [];

      final audioCandidates = [];
      for (final f in adaptive.whereType()) {
        final mime = (f['mimeType'] as String? ?? '').toLowerCase();
        final url = f['url'] as String?;
        if (mime.startsWith('audio/') && url != null && url.isNotEmpty) {
          audioCandidates.add(f);
        }
      }

      // Prefer M4A/AAC (itag 140) and high-bitrate Opus (itag 251)
      audioCandidates.sort((a, b) {
        final aMime = (a['mimeType'] as String? ?? '').toLowerCase();
        final bMime = (b['mimeType'] as String? ?? '').toLowerCase();
        final aMp4 = aMime.contains('audio/mp4') ? 1 : 0;
        final bMp4 = bMime.contains('audio/mp4') ? 1 : 0;
        if (aMp4 != bMp4) return bMp4.compareTo(aMp4);
        final aRate = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bRate = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bRate.compareTo(aRate);
      });

      final playbackHeaders = <String, String>{
        'User-Agent': userAgent,
      };

      for (final cand in audioCandidates.take(3)) {
        final url = cand['url'] as String;
        if (await _verifyStreamReachable(url, playbackHeaders)) {
          return ResolvedAudioStream(
            url: url,
            headers: playbackHeaders,
            clientUsed: clientName,
          );
        }
      }

      // Fallback to muxed format if adaptive audio URLs failed range check
      for (final f in muxed.whereType()) {
        final url = f['url'] as String?;
        if (url != null &&
            url.isNotEmpty &&
            await _verifyStreamReachable(url, playbackHeaders)) {
          return ResolvedAudioStream(
            url: url,
            headers: playbackHeaders,
            clientUsed: '$clientName-muxed',
          );
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> _verifyStreamReachable(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final res = await _http
          .get(
            Uri.parse(url),
            headers: {
              ...headers,
              'Range': 'bytes=0-1023',
            },
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode == 200 || res.statusCode == 206;
    } catch (_) {
      return false;
    }
  }
}
