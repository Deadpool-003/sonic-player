import 'artist_catalog_service.dart';
import 'innertube_stream_client.dart';
import 'search_precision.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/track.dart';

class PlayableStream {

  static const List<String> _languageKeywords = [
    'tamil', 'hindi', 'telugu', 'malayalam', 'kannada',
    'punjabi', 'bengali', 'marathi', 'korean', 'japanese', 'spanish', 'english',
  ];

  bool _matchesRequestedLanguage(String sourceTitle, String candidateTitle) {
    final src = sourceTitle.toLowerCase();
    final cand = candidateTitle.toLowerCase();

    // 1. Check explicit language tags in source vs candidate
    String? srcLang;
    for (final lang in _languageKeywords) {
      if (RegExp(r'\b' + lang + r'\b').hasMatch(src)) {
        srcLang = lang;
        break;
      }
    }

    for (final lang in _languageKeywords) {
      final candHasLang = RegExp(r'\b' + lang + r'\b').hasMatch(cand);
      if (candHasLang) {
        if (srcLang != null && srcLang != lang) return false;
        if (srcLang == null && lang != 'english') return false;
      }
    }

    // 2. Reject dubbed/translated/version swaps unless explicitly requested
    if (!src.contains('dubbed') && cand.contains('dubbed')) return false;
    if (!src.contains('version') &&
        RegExp(r'\b(hindi|tamil|telugu|malayalam|kannada)\s+version\b').hasMatch(cand)) {
      return false;
    }

    // 3. Enforce Unicode script consistency (Devanagari, Tamil, Telugu, Malayalam, Kannada, Hangul, Kana)
    final scriptPatterns = [
      RegExp(r'[\u0900-\u097F]'), // Devanagari (Hindi/Marathi)
      RegExp(r'[\u0B80-\u0BFF]'), // Tamil
      RegExp(r'[\u0C00-\u0C7F]'), // Telugu
      RegExp(r'[\u0C80-\u0CFF]'), // Kannada
      RegExp(r'[\u0D00-\u0D7F]'), // Malayalam
      RegExp(r'[\uAC00-\uD7AF]'), // Korean Hangul
      RegExp(r'[\u3040-\u30FF]'), // Japanese
    ];
    for (final rx in scriptPatterns) {
      final srcHas = rx.hasMatch(sourceTitle);
      final candHas = rx.hasMatch(candidateTitle);
      if (srcHas != candHas) return false;
    }

    return true;
  }

  final String url;
  final Map<String, String> headers;
  final String qualityInfo;

  PlayableStream({
    required this.url,
    required this.headers,
    required this.qualityInfo,
  });
}

class AudioHeadBuffer {
  final String videoId;
  final PlayableStream stream;
  final Uint8List bytes;
  final int? totalLength;
  final String contentType;
  final DateTime fetchedAt;

  const AudioHeadBuffer({
    required this.videoId,
    required this.stream,
    required this.bytes,
    required this.totalLength,
    required this.contentType,
    required this.fetchedAt,
  });
}

class _CachedStream {
  final PlayableStream stream;
  final DateTime fetchedAt;

  _CachedStream(this.stream, this.fetchedAt);
}

class _TimedCache<T> {
  final T value;
  final DateTime fetchedAt;

  _TimedCache(this.value, this.fetchedAt);
}

class MusicService {
  final YoutubeExplode _yt = YoutubeExplode();
  final http.Client _http = http.Client();
  final HttpClient _ioClient = HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;

  final Map<String, _CachedStream> _streamCache = {};
  final Map<String, Future<PlayableStream>> _inFlight = {};

  final Map<String, AudioHeadBuffer> _headCache = {};
  final Map<String, Future<AudioHeadBuffer?>> _headInFlight = {};

  final Map<String, _TimedCache<SearchResults>> _searchCache = {};
  final Map<String, _TimedCache<List<Track>>> _artistCache = {};
  final Map<String, _TimedCache<List<Track>>> _radioCache = {};
  final Map<String, List<String>> _suggestCache = {};

  static const Duration _streamTtl = Duration(minutes: 40);
  static const Duration _headTtl = Duration(minutes: 35);
  static const Duration _searchTtl = Duration(minutes: 15);
  static const Duration _artistTtl = Duration(minutes: 20);
  static const Duration _radioTtl = Duration(minutes: 25);
  static const int _headBytesTarget = 256 * 1024;
  static const int _maxHeadEntries = 8;

  static const List<String> _spamKeywords = [
    '5000d',
    '100d',
    '32d',
    '16d',
    '8d audio',
    'reaction',
    'tutorial',
  ];

  static String upgradeArtworkUrl(String url, {int size = 1000}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final target = size < 544 ? 544 : size;
    if (trimmed.contains('googleusercontent.com') || trimmed.contains('ggpht.com')) {
      final qIdx = trimmed.indexOf('?');
      final base = qIdx == -1 ? trimmed : trimmed.substring(0, qIdx);
      if (RegExp(r'=w\d+-h\d+').hasMatch(base)) {
        return base.replaceAll(
          RegExp(r'=w\d+-h\d+.*$'),
          '=w$target-h$target-l90-rj',
        );
      }
      if (RegExp(r'=s\d+').hasMatch(base)) {
        return base.replaceAll(
          RegExp(r'=s\d+.*$'),
          '=s$target-c-k-c0x00ffffff-no-rj',
        );
      }
      if (!base.contains('=')) {
        return '$base=w$target-h$target-l90-rj';
      }
      return base;
    }
    if (trimmed.contains('ytimg.com/vi/')) {
      return trimmed
          .replaceAll('/default.jpg', '/hqdefault.jpg')
          .replaceAll('/mqdefault.jpg', '/hqdefault.jpg');
    }
    return trimmed;
  }

  Map? _asMap(dynamic v) => v is Map ? v : null;
  List? _asList(dynamic v) => v is List ? v : null;

  Duration? _parseDuration(String text) {
    final match = RegExp(r'^(\d+):(\d{2})(?::(\d{2}))?$').firstMatch(text.trim());
    if (match == null) return null;
    final p1 = int.parse(match.group(1)!);
    final p2 = int.parse(match.group(2)!);
    final p3Str = match.group(3);
    if (p3Str != null) {
      return Duration(hours: p1, minutes: p2, seconds: int.parse(p3Str));
    }
    return Duration(minutes: p1, seconds: p2);
  }

  String? _extractVideoId(Map item) {
    final playlistId = _asMap(item['playlistItemData'])?['videoId'];
    if (playlistId is String && playlistId.isNotEmpty) return playlistId;

    final overlay = _asMap(item['overlay']);
    final thumbOverlay = _asMap(overlay?['musicItemThumbnailOverlayRenderer']);
    final content = _asMap(thumbOverlay?['content']);
    final playBtn = _asMap(content?['musicPlayButtonRenderer']);
    final nav = _asMap(playBtn?['playNavigationEndpoint']);
    final watch = _asMap(nav?['watchEndpoint']);
    final overlayId = watch?['videoId'];
    if (overlayId is String && overlayId.isNotEmpty) return overlayId;

    return null;
  }

  String? _extractArtistBrowseId(Map? navEndpoint) {
    final browse = _asMap(navEndpoint?['browseEndpoint']);
    final browseId = browse?['browseId'];
    if (browseId is! String || browseId.isEmpty) return null;

    final configs = _asMap(browse?['browseEndpointContextSupportedConfigs']);
    final musicCfg = _asMap(configs?['browseEndpointContextMusicConfig']);
    final pageType = musicCfg?['pageType'];
    if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
      return browseId;
    }
    return null;
  }

  String _extractThumbnail(Map? thumbnailContainer, {String? fallbackVideoId}) {
    final renderer = _asMap(thumbnailContainer?['musicThumbnailRenderer']);
    final thumbs = _asList(_asMap(renderer?['thumbnail'])?['thumbnails']) ??
        _asList(thumbnailContainer?['thumbnails']);
    if (thumbs != null && thumbs.isNotEmpty) {
      final lastUrl = _asMap(thumbs.last)?['url'];
      if (lastUrl is String && lastUrl.startsWith('http')) {
        return upgradeArtworkUrl(lastUrl);
      }
    }
    if (fallbackVideoId != null) {
      return 'https://i.ytimg.com/vi/$fallbackVideoId/maxresdefault.jpg';
    }
    return '';
  }

  void _collectRadioItems(dynamic node, List<Track> out) {
    if (out.length >= 25) return;

    if (node is List) {
      for (final child in node) {
        if (out.length >= 25) return;
        _collectRadioItems(child, out);
      }
      return;
    }

    if (node is! Map) return;

    final item = _asMap(node['playlistPanelVideoRenderer']);
    if (item != null) {
      final videoId = item['videoId'];
      if (videoId is! String || videoId.isEmpty) return;

      final titleRuns = _asList(_asMap(item['title'])?['runs']);
      final rawTitle =
          (_asMap(titleRuns?.isNotEmpty == true ? titleRuns!.first : null)?['text']
                  as String?) ??
              (_asMap(item['title'])?['simpleText'] as String?);
      if (rawTitle == null || rawTitle.trim().isEmpty) return;

      final lenRuns = _asList(_asMap(item['lengthText'])?['runs']);
      final lenText =
          (_asMap(lenRuns?.isNotEmpty == true ? lenRuns!.first : null)?['text']
                  as String?) ??
              (_asMap(item['lengthText'])?['simpleText'] as String?) ??
              '';
      final duration = _parseDuration(lenText) ?? const Duration(minutes: 3);

      String? artist;
      final bylineRuns = _asList(_asMap(item['longBylineText'])?['runs']) ??
          _asList(_asMap(item['shortBylineText'])?['runs']) ??
          [];
      for (final run in bylineRuns) {
        final t = (_asMap(run)?['text'] as String? ?? '').trim();
        if (t.isEmpty || t == '•' || t == '&' || t == ',') continue;
        if (_parseDuration(t) != null) continue;
        final low = t.toLowerCase();
        if (low.contains('views') || low.contains('plays')) continue;
        artist = t;
        break;
      }

      out.add(
        Track(
          id: videoId,
          title: _cleanTitle(rawTitle),
          artist: (artist ?? 'YouTube Music').replaceAll(' - Topic', '').trim(),
          duration: duration,
          thumbnailUrl: _extractThumbnail(
            _asMap(item['thumbnail']),
            fallbackVideoId: videoId,
          ),
        ),
      );
      return;
    }

    for (final value in node.values) {
      if (out.length >= 25) return;
      _collectRadioItems(value, out);
    }
  }

  /// Queries YouTube Music's Radio (`RDAMVM`) endpoint for smart related tracks
  Future<List<Track>> getRadioTracks(
    String seedVideoId, {
    String? fallbackQuery,
    int limit = 18,
  }) async {
    final cached = _radioCache[seedVideoId];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _radioTtl) {
      prebufferTracks(cached.value.take(2));
      return cached.value.take(limit).toList();
    }

    final List<Track> raw = [];
    try {
      final res = await _http
          .post(
            Uri.parse(
              'https://music.youtube.com/youtubei/v1/next?prettyPrint=false',
            ),
            headers: {
              'Content-Type': 'application/json',
              'Origin': 'https://music.youtube.com',
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': '1.20260101.01.00',
                  'hl': 'en',
                },
              },
              'videoId': seedVideoId,
              'playlistId': 'RDAMVM$seedVideoId',
              'isAudioOnly': true,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        _collectRadioItems(data, raw);
      }
    } catch (e) {
      debugPrint('Radio endpoint fallback: $e');
    }

    final List<Track> unique = [];
    final Set<String> seen = {seedVideoId};
    for (final t in raw) {
      if (seen.add(t.id)) {
        unique.add(t);
      }
      if (unique.length >= limit) break;
    }

    // Fallback to YTM search if a rare upload has no radio mix
    if (unique.length < 4 && fallbackQuery != null && fallbackQuery.isNotEmpty) {
      final fallback = await _searchYouTubeMusic(fallbackQuery);
      for (final t in fallback.tracks) {
        if (seen.add(t.id)) unique.add(t);
        if (unique.length >= limit) break;
      }
    }

    if (unique.isNotEmpty) {
      if (_radioCache.length >= 20) {
        _radioCache.remove(_radioCache.keys.first);
      }
      _radioCache[seedVideoId] = _TimedCache(unique, DateTime.now());
      prebufferTracks(unique.take(2));
    }

    return unique;
  }

  void _collectYtmNodes(
    dynamic node,
    List<Artist> artists,
    List<Track> tracks, {
    String? defaultArtistName,
  }) {
    if (node is List) {
      for (final child in node) {
        _collectYtmNodes(
          child,
          artists,
          tracks,
          defaultArtistName: defaultArtistName,
        );
      }
      return;
    }

    if (node is! Map) return;

    final card = _asMap(node['musicCardShelfRenderer']);
    if (card != null) {
      final titleRuns = _asList(_asMap(card['title'])?['runs']);
      final titleRun =
          titleRuns != null && titleRuns.isNotEmpty ? _asMap(titleRuns.first) : null;
      final titleText = titleRun?['text'];
      final artistId = _extractArtistBrowseId(_asMap(titleRun?['navigationEndpoint']));

      if (artistId != null && titleText is String && titleText.trim().isNotEmpty) {
        final subRuns = _asList(_asMap(card['subtitle'])?['runs']) ?? [];
        final subText = subRuns
            .map((r) => (_asMap(r)?['text'] as String? ?? '').trim())
            .where((t) => t.isNotEmpty && t != '•')
            .join(' • ');

        artists.add(
          Artist(
            id: artistId,
            name: titleText.trim(),
            subtitle: subText.isEmpty ? 'Artist' : subText,
            thumbnailUrl: _extractThumbnail(_asMap(card['thumbnail'])),
          ),
        );
      } else {
        final watchId =
            _asMap(_asMap(titleRun?['navigationEndpoint'])?['watchEndpoint'])?['videoId'];
        if (watchId is String &&
            watchId.isNotEmpty &&
            titleText is String &&
            titleText.trim().isNotEmpty) {
          final subRuns = _asList(_asMap(card['subtitle'])?['runs']) ?? [];
          String? parsedArtist;
          Duration? parsedDuration;
          for (final run in subRuns) {
            final t = (_asMap(run)?['text'] as String? ?? '').trim();
            if (t.isEmpty || t == '•') continue;
            final dur = _parseDuration(t);
            if (dur != null) {
              parsedDuration = dur;
              continue;
            }
            final low = t.toLowerCase();
            if (low == 'song' || low == 'video' || low.contains('plays')) continue;
            parsedArtist ??= t;
          }
          tracks.add(
            Track(
              id: watchId,
              title: _cleanTitle(titleText),
              artist: parsedArtist ?? defaultArtistName ?? 'YouTube Music',
              duration: parsedDuration ?? const Duration(minutes: 3),
              thumbnailUrl: _extractThumbnail(
                _asMap(card['thumbnail']),
                fallbackVideoId: watchId,
              ),
            ),
          );
        }
      }
      final contents = card['contents'];
      if (contents != null) {
        _collectYtmNodes(
          contents,
          artists,
          tracks,
          defaultArtistName: defaultArtistName,
        );
      }
      return;
    }

    final item = _asMap(node['musicResponsiveListItemRenderer']);
    if (item != null) {
      final flexCols = _asList(item['flexColumns']);
      if (flexCols == null || flexCols.isEmpty) return;

      final col0 = _asMap(
        _asMap(flexCols[0])?['musicResponsiveListItemFlexColumnRenderer'],
      );
      final col0Runs = _asList(_asMap(col0?['text'])?['runs']);
      final rawTitle =
          _asMap(col0Runs?.isNotEmpty == true ? col0Runs!.first : null)?['text'];
      if (rawTitle is! String || rawTitle.trim().isEmpty) return;

      final artistId = _extractArtistBrowseId(_asMap(item['navigationEndpoint']));
      if (artistId != null) {
        String sub = 'Artist';
        if (flexCols.length > 1) {
          final col1 = _asMap(
            _asMap(flexCols[1])?['musicResponsiveListItemFlexColumnRenderer'],
          );
          final runs = _asList(_asMap(col1?['text'])?['runs']) ?? [];
          final joined = runs
              .map((r) => (_asMap(r)?['text'] as String? ?? '').trim())
              .where((t) => t.isNotEmpty && t != '•')
              .join(' • ');
          if (joined.isNotEmpty) sub = joined;
        }
        artists.add(
          Artist(
            id: artistId,
            name: rawTitle.trim(),
            subtitle: sub,
            thumbnailUrl: _extractThumbnail(_asMap(item['thumbnail'])),
          ),
        );
        return;
      }

      final videoId = _extractVideoId(item);
      if (videoId == null) return;

      String? artist;
      Duration? duration;

      if (flexCols.length > 1) {
        final col1 = _asMap(
          _asMap(flexCols[1])?['musicResponsiveListItemFlexColumnRenderer'],
        );
        final col1Runs = _asList(_asMap(col1?['text'])?['runs']) ?? [];

        for (final run in col1Runs) {
          final text = (_asMap(run)?['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•') continue;

          final parsed = _parseDuration(text);
          if (parsed != null) {
            duration = parsed;
            continue;
          }

          final lower = text.toLowerCase();
          if (lower == 'song' ||
              lower == 'video' ||
              lower == 'single' ||
              lower == 'album' ||
              lower == 'ep' ||
              lower.contains('views') ||
              lower.contains('plays')) {
            continue;
          }

          artist ??= text;
        }
      }

      final fixedCols = _asList(item['fixedColumns']);
      if (duration == null && fixedCols != null) {
        for (final fc in fixedCols) {
          final fcr =
              _asMap(_asMap(fc)?['musicResponsiveListItemFixedColumnRenderer']);
          final runs = _asList(_asMap(fcr?['text'])?['runs']) ?? [];
          for (final run in runs) {
            final parsed =
                _parseDuration((_asMap(run)?['text'] as String? ?? ''));
            if (parsed != null) {
              duration = parsed;
              break;
            }
          }
        }
      }

      tracks.add(
        Track(
          id: videoId,
          title: _cleanTitle(rawTitle),
          artist: artist ?? defaultArtistName ?? 'YouTube Music',
          duration: duration ?? const Duration(minutes: 3),
          thumbnailUrl: _extractThumbnail(
            _asMap(item['thumbnail']),
            fallbackVideoId: videoId,
          ),
        ),
      );
      return;
    }

    for (final value in node.values) {
      _collectYtmNodes(
        value,
        artists,
        tracks,
        defaultArtistName: defaultArtistName,
      );
    }
  }

  void _collectYouTubeWebVideos(
    dynamic node,
    List<Track> out,
    String lowerQuery,
  ) {
    if (out.length >= 20) return;

    if (node is List) {
      for (final child in node) {
        if (out.length >= 20) return;
        _collectYouTubeWebVideos(child, out, lowerQuery);
      }
      return;
    }

    if (node is! Map) return;

    final video = _asMap(node['videoRenderer']);
    if (video != null) {
      final videoId = video['videoId'];
      if (videoId is! String || videoId.isEmpty) return;

      final lengthText = _asMap(video['lengthText'])?['simpleText'];
      if (lengthText is! String) return;
      final duration = _parseDuration(lengthText);
      if (duration == null ||
          duration.inSeconds < 30 ||
          duration.inMinutes > 25) {
        return;
      }

      final titleRuns = _asList(_asMap(video['title'])?['runs']);
      final rawTitle =
          _asMap(titleRuns?.isNotEmpty == true ? titleRuns!.first : null)?['text'];
      if (rawTitle is! String || rawTitle.trim().isEmpty) return;

      final lowerTitle = rawTitle.toLowerCase();
      final isSpam = _spamKeywords.any(
        (word) => lowerTitle.contains(word) && !lowerQuery.contains(word),
      );
      if (isSpam) return;

      final ownerRuns = _asList(_asMap(video['ownerText'])?['runs']) ??
          _asList(_asMap(video['longBylineText'])?['runs']);
      final rawAuthor =
          (_asMap(ownerRuns?.isNotEmpty == true ? ownerRuns!.first : null)?['text']
                  as String?) ??
              'YouTube';

      out.add(
        Track(
          id: videoId,
          title: _cleanTitle(rawTitle),
          artist: rawAuthor.replaceAll(' - Topic', '').trim(),
          duration: duration,
          thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg',
        ),
      );
      return;
    }

    for (final value in node.values) {
      if (out.length >= 20) return;
      _collectYouTubeWebVideos(value, out, lowerQuery);
    }
  }

  Future<List<String>> getSuggestions(String query) async {
    final clean = query.trim().toLowerCase();
    if (clean.length < 2) return [];

    final cached = _suggestCache[clean];
    if (cached != null) return cached;

    try {
      final uri = Uri.https('suggestqueries.google.com', '/complete/search', {
        'client': 'firefox',
        'ds': 'yt',
        'q': clean,
      });
      final res = await _http.get(uri).timeout(const Duration(seconds: 2));
      if (res.statusCode != 200) return [];

      final decoded = jsonDecode(res.body);
      if (decoded is List && decoded.length > 1 && decoded[1] is List) {
        final list =
            (decoded[1] as List).whereType<String>().take(6).toList();
        if (_suggestCache.length > 40) {
          _suggestCache.remove(_suggestCache.keys.first);
        }
        _suggestCache[clean] = list;
        return list;
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<SearchResults> _searchYouTubeMusic(String query) async {
    try {
      final res = await _http
          .post(
            Uri.parse(
              'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
            ),
            headers: {
              'Content-Type': 'application/json',
              'Origin': 'https://music.youtube.com',
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': '1.20260101.01.00',
                  'hl': 'en',
                },
              },
              'query': query,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode != 200) {
        return const SearchResults(artists: [], tracks: []);
      }

      final data = jsonDecode(res.body);
      final List<Artist> artists = [];
      final List<Track> tracks = [];
      _collectYtmNodes(data, artists, tracks);
      return SearchResults(artists: artists, tracks: tracks);
    } catch (e) {
      debugPrint('YTM search fallback: $e');
      return const SearchResults(artists: [], tracks: []);
    }
  }

  Future<List<Track>> _searchYouTubeFast(String query) async {
    final lowerQuery = query.toLowerCase();
    try {
      final res = await _http
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
            ),
            headers: {
              'Content-Type': 'application/json',
              'Origin': 'https://www.youtube.com',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20260101.01.00',
                  'hl': 'en',
                },
              },
              'query': query,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final List<Track> tracks = [];
        _collectYouTubeWebVideos(data, tracks, lowerQuery);
        if (tracks.isNotEmpty) return SearchPrecision.rankSearchResults(query, tracks);
      }
    } catch (e) {
      debugPrint('YT InnerTube search error: $e');
    }

    try {
      final searchList =
          await _yt.search.search(query).timeout(const Duration(seconds: 6));
      final List<Track> tracks = [];
      for (final video in searchList) {
        if (video.duration == null) continue;
        if (video.duration!.inSeconds < 30 || video.duration!.inMinutes > 25) {
          continue;
        }
        final lowerTitle = video.title.toLowerCase();
        final isSpam = _spamKeywords.any(
          (word) => lowerTitle.contains(word) && !lowerQuery.contains(word),
        );
        if (isSpam) continue;

        tracks.add(
          Track(
            id: video.id.value,
            title: _cleanTitle(video.title),
            artist: video.author.replaceAll(' - Topic', '').trim(),
            duration: video.duration!,
            thumbnailUrl: upgradeArtworkUrl(video.thumbnails.highResUrl),
          ),
        );
        if (tracks.length >= 20) break;
      }
      return SearchPrecision.rankSearchResults(query, tracks);
    } catch (_) {
      return [];
    }
  }

  SearchResults _mergeResults(SearchResults ytm, List<Track> raw) {
    final List<Artist> uniqueArtists = [];
    final Set<String> seenArtistIds = {};
    for (final a in ytm.artists) {
      if (seenArtistIds.add(a.id)) uniqueArtists.add(a);
      if (uniqueArtists.length >= 8) break;
    }

    final List<Track> uniqueTracks = [];
    final Set<String> seenTrackIds = {};
    for (final list in [ytm.tracks, raw]) {
      for (final t in list) {
        if (seenTrackIds.add(t.id)) uniqueTracks.add(t);
        if (uniqueTracks.length >= 25) break;
      }
      if (uniqueTracks.length >= 25) break;
    }

    return SearchResults(artists: uniqueArtists, tracks: uniqueTracks);
  }

  SearchResults? getCachedSearch(String query) {
    final key = query.trim().toLowerCase();
    final cached = _searchCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _searchTtl) {
      return cached.value;
    }
    return null;
  }

  Stream<SearchResults> searchAllStream(String query) async* {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      yield const SearchResults(artists: [], tracks: []);
      return;
    }

    final key = trimmed.toLowerCase();
    final cached = getCachedSearch(key);
    if (cached != null) {
      yield cached;
      prebufferTracks(cached.tracks.take(3));
      return;
    }

    final controller = StreamController<SearchResults>();
    SearchResults ytmRes = const SearchResults(artists: [], tracks: []);
    List<Track> rawRes = [];
    int completed = 0;
    bool prefetched = false;

    void emitMerged() {
      if (controller.isClosed) return;
      final merged = _mergeResults(ytmRes, rawRes);
      if (merged.artists.isNotEmpty || merged.tracks.isNotEmpty || completed == 2) {
        controller.add(merged);
        if (!prefetched && merged.tracks.isNotEmpty) {
          prefetched = true;
          prebufferTracks(merged.tracks.take(3));
        }
      }
      if (completed == 2) {
        if (_searchCache.length >= 25) {
          _searchCache.remove(_searchCache.keys.first);
        }
        _searchCache[key] = _TimedCache(merged, DateTime.now());
        controller.close();
      }
    }

    _searchYouTubeMusic(trimmed).then((res) {
      ytmRes = res;
      completed++;
      emitMerged();
    });

    _searchYouTubeFast(trimmed).then((res) {
      rawRes = res;
      completed++;
      emitMerged();
    });

    yield* controller.stream;
  }

  Future<SearchResults> searchAll(String query) async {
    SearchResults latest = const SearchResults(artists: [], tracks: []);
    await for (final res in searchAllStream(query)) {
      latest = res;
    }
    return latest;
  }

  Future<List<Track>> searchTracks(String query) async {
    final res = await searchAll(query);
    return SearchPrecision.rankSearchResults(query, res.tracks);
  }

  List<Track>? getCachedArtistTracks(String artistId) {
    final cached = _artistCache[artistId];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _artistTtl) {
      return cached.value;
    }
    return null;
  }

  Stream<List<Track>> getArtistTracksStream(Artist artist) async* {
    bool emitted = false;
    await for (final batch in ArtistCatalogService.streamFullDiscography(
      artist.name,
      channelIdHint: artist.id,
    )) {
      emitted = true;
      yield batch;
    }
    if (emitted) return;

    final cached = getCachedArtistTracks(artist.id);
    if (cached != null) {
      yield cached;
      prebufferTracks(cached.take(3));
      return;
    }

    final List<Track> tracks = [];
    final Set<String> seen = {};

    try {
      final res = await _http
          .post(
            Uri.parse(
              'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false',
            ),
            headers: {
              'Content-Type': 'application/json',
              'Origin': 'https://music.youtube.com',
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': '1.20260101.01.00',
                  'hl': 'en',
                },
              },
              'browseId': artist.id,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final List<Artist> ignored = [];
        final List<Track> found = [];
        _collectYtmNodes(data, ignored, found, defaultArtistName: artist.name);
        for (final t in found) {
          if (seen.add(t.id)) tracks.add(t);
        }
      }
    } catch (e) {
      debugPrint('Artist browse fallback: $e');
    }

    if (tracks.isNotEmpty) {
      yield List<Track>.from(tracks);
      prebufferTracks(tracks.take(3));
    }

    if (tracks.length < 12) {
      final fallback = await _searchYouTubeMusic('${artist.name} songs');
      for (final t in fallback.tracks) {
        if (seen.add(t.id)) tracks.add(t);
        if (tracks.length >= 25) break;
      }
      if (tracks.isNotEmpty) {
        prebufferTracks(tracks.take(3));
      }
    }

    if (_artistCache.length >= 15) {
      _artistCache.remove(_artistCache.keys.first);
    }
    _artistCache[artist.id] =
        _TimedCache(List<Track>.from(tracks), DateTime.now());
    yield List<Track>.from(tracks);
  }

  Future<List<Track>> getArtistTracks(Artist artist) async {
    final fullCatalog = await ArtistCatalogService.fetchFullDiscography(
      artist.name,
      channelIdHint: artist.id,
    );
    if (fullCatalog.isNotEmpty) return fullCatalog;

    List<Track> latest = [];
    await for (final list in getArtistTracksStream(artist)) {
      latest = list;
    }
    return SearchPrecision.filterMusicOnly(latest);
  }

  AudioHeadBuffer? getCachedHead(String videoId) {
    final head = _headCache[videoId];
    if (head == null) return null;
    if (DateTime.now().difference(head.fetchedAt) >= _headTtl) {
      _headCache.remove(videoId);
      return null;
    }
    _headCache.remove(videoId);
    _headCache[videoId] = head;
    return head;
  }

  void invalidateStream(String videoId) {
    InnerTubeStreamClient.invalidate(videoId);

    _streamCache.remove(videoId);
    _headCache.remove(videoId);
  }

  void prebufferTracks(Iterable<Track> tracks) {
    for (final t in tracks.take(3)) {
      if (getCachedHead(t.id) != null || _headInFlight.containsKey(t.id)) {
        continue;
      }
      _fetchHeadBuffer(t.id).then((_) {}, onError: (_) {});
    }
  }

  void prefetchStreams(Iterable<Track> tracks) => prebufferTracks(tracks);

  Future<AudioHeadBuffer?> _fetchHeadBuffer(String videoId) {
    final cached = getCachedHead(videoId);
    if (cached != null) return Future.value(cached);

    final running = _headInFlight[videoId];
    if (running != null) return running;

    final future = _doFetchHeadBuffer(videoId).whenComplete(() {
      _headInFlight.remove(videoId);
    });
    _headInFlight[videoId] = future;
    return future;
  }

  Future<AudioHeadBuffer?> _doFetchHeadBuffer(String videoId) async {
    try {
      PlayableStream stream = await getPlayableStream(videoId);
      AudioHeadBuffer? head = await _downloadHeadBytes(videoId, stream);

      if (head == null) {
        invalidateStream(videoId);
        stream = await getPlayableStream(videoId, forceRefresh: true);
        head = await _downloadHeadBytes(videoId, stream);
      }

      if (head != null) {
        if (_headCache.length >= _maxHeadEntries) {
          _headCache.remove(_headCache.keys.first);
        }
        _headCache[videoId] = head;
      }
      return head;
    } catch (_) {
      return null;
    }
  }

  Future<AudioHeadBuffer?> _downloadHeadBytes(
    String videoId,
    PlayableStream stream,
  ) async {
    HttpClientRequest? req;
    try {
      req = await _ioClient.getUrl(Uri.parse(stream.url));
      stream.headers.forEach((k, v) => req!.headers.set(k, v));
      req.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
      req.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=0-${_headBytesTarget - 1}',
      );

      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 && res.statusCode != 206) {
        await res.drain<void>();
        return null;
      }

      int? totalLength;
      final cr = res.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null && cr.contains('/')) {
        totalLength = int.tryParse(cr.split('/').last);
      } else if (res.statusCode == 200 && res.contentLength > 0) {
        totalLength = res.contentLength;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
        if (builder.length >= _headBytesTarget) break;
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return null;

      return AudioHeadBuffer(
        videoId: videoId,
        stream: stream,
        bytes: bytes,
        totalLength: totalLength,
        contentType:
            res.headers.value(HttpHeaders.contentTypeHeader) ?? 'audio/mp4',
        fetchedAt: DateTime.now(),
      );
    } catch (_) {
      req?.abort();
      return null;
    }
  }

  Future<PlayableStream> getPlayableStream(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final target = await InnerTubeStreamClient.getPlayableTarget(
      videoId,
      forceRefresh: forceRefresh,
    );
    if (target != null) {
      return PlayableStream(
        url: target.url,
        headers: target.headers,
        qualityInfo: target.clientUsed,
      );
    }

    if (!forceRefresh) {
      final head = getCachedHead(videoId);
      if (head != null) return Future.value(head.stream);

      final cached = _streamCache[videoId];
      if (cached != null &&
          DateTime.now().difference(cached.fetchedAt) < _streamTtl) {
        return Future.value(cached.stream);
      }

      final running = _inFlight[videoId];
      if (running != null) return running;
    }

    final future = _resolveStream(videoId, verifyAll: forceRefresh).then((s) {
      _streamCache[videoId] = _CachedStream(s, DateTime.now());
      return s;
    }).whenComplete(() {
      _inFlight.remove(videoId);
    });

    _inFlight[videoId] = future;
    return future;
  }

  Future<PlayableStream> _resolveStream(
    String videoId, {
    required bool verifyAll,
  }) async {
    final clients = [
      {
        'name': 'ANDROID_VR',
        'ua':
            'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; Quest 3 Build/SQ3A.220605.009.A1) gzip',
        'body': {
          'context': {
            'client': {
              'clientName': 'ANDROID_VR',
              'clientVersion': '1.60.19',
              'deviceMake': 'Oculus',
              'deviceModel': 'Quest 3',
              'osName': 'Android',
              'osVersion': '12L',
              'androidSdkVersion': 32,
              'hl': 'en',
            },
          },
          'videoId': videoId,
        },
        'preferAdaptive': true,
      },
      {
        'name': 'VISIONOS',
        'ua':
            'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15',
        'body': {
          'context': {
            'client': {
              'clientName': 'VISIONOS',
              'clientVersion': '0.1',
              'deviceMake': 'Apple',
              'deviceModel': 'RealityDevice14,1',
              'osName': 'visionOS',
              'osVersion': '1.3.21O771',
              'hl': 'en',
            },
          },
          'videoId': videoId,
        },
        'preferAdaptive': true,
      },
      {
        'name': 'ANDROID_PROGRESSIVE',
        'ua':
            'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip',
        'body': {
          'context': {
            'client': {
              'clientName': 'ANDROID',
              'clientVersion': '20.10.38',
              'androidSdkVersion': 34,
              'hl': 'en',
            },
          },
          'videoId': videoId,
        },
        'preferAdaptive': false,
      },
    ];

    final playerUri = Uri.parse(
      'https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false',
    );

    for (final cfg in clients) {
      final name = cfg['name'] as String;
      final ua = cfg['ua'] as String;
      final preferAdaptive = cfg['preferAdaptive'] as bool;

      try {
        final res = await _http
            .post(
              playerUri,
              headers: {
                'Content-Type': 'application/json',
                'User-Agent': ua,
              },
              body: jsonEncode(cfg['body']),
            )
            .timeout(const Duration(seconds: 5));

        if (res.statusCode != 200) continue;

        final data = jsonDecode(res.body) as Map;
        final streamingData = data['streamingData'] as Map?;
        if (streamingData == null) continue;

        final List adaptive = streamingData['adaptiveFormats'] ?? [];
        final List progressive = streamingData['formats'] ?? [];
        final List candidates = [];

        if (preferAdaptive) {
          final audioOnly = adaptive.where((f) {
            final mime = (f['mimeType'] as String? ?? '');
            final url = f['url'] as String?;
            return mime.startsWith('audio/') &&
                url != null &&
                url.startsWith('http');
          }).toList()
            ..sort((a, b) {
              final aIsMp4 = (a['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
              final bIsMp4 = (b['mimeType'] as String? ?? '').contains('audio/mp4') ? 1 : 0;
              if (aIsMp4 != bIsMp4) return bIsMp4.compareTo(aIsMp4);

              final bRate = (b['averageBitrate'] ?? b['bitrate'] ?? 0) as int;
              final aRate = (a['averageBitrate'] ?? a['bitrate'] ?? 0) as int;
              return bRate.compareTo(aRate);
            });

          for (final f in audioOnly) {
            candidates.add({
              'url': f['url'] as String,
              'itag': f['itag'],
              'bitrate': (f['averageBitrate'] ?? f['bitrate'] ?? 0) as int,
              'mime': (f['mimeType'] as String? ?? '').split(';').first,
            });
          }
        }

        for (final f in progressive) {
          final url = f['url'] as String?;
          if (url != null && url.startsWith('http')) {
            candidates.add({
              'url': url,
              'itag': f['itag'],
              'bitrate': (f['averageBitrate'] ?? f['bitrate'] ?? 0) as int,
              'mime': (f['mimeType'] as String? ?? '').split(';').first,
            });
          }
        }

        for (int i = 0; i < candidates.length; i++) {
          final c = candidates[i] as Map;
          final url = c['url'] as String;
          final uri = Uri.tryParse(url);
          if (uri == null || uri.host.isEmpty) continue;

          final headers = {'User-Agent': ua};
          final kbps = ((c['bitrate'] as int) / 1000).round();
          final info = '$name | itag=${c['itag']} | ${kbps}kbps | ${c['mime']}';

          if (!verifyAll && name == 'ANDROID_VR' && i == 0) {
            debugPrint('Fast stream: $info');
            return PlayableStream(
              url: url,
              headers: headers,
              qualityInfo: info,
            );
          }

          final probe = await _http
              .get(uri, headers: {...headers, 'Range': 'bytes=0-1023'})
              .timeout(const Duration(seconds: 4));

          if (probe.statusCode == 200 || probe.statusCode == 206) {
            debugPrint('Verified stream: $info');
            return PlayableStream(
              url: url,
              headers: headers,
              qualityInfo: info,
            );
          }
        }
      } catch (e) {
        debugPrint('$name error: $e');
      }
    }

    throw Exception('No playable YouTube stream found.');
  }

  String _cleanTitle(String raw) {
    return raw
        .replaceAll(RegExp(r'\(Official Music Video\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official Music Video\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Official Video\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official Video\]', caseSensitive: false), '')
        .trim();
  }

  void dispose() {
    _yt.close();
    _http.close();
    _ioClient.close(force: true);
  }
}
