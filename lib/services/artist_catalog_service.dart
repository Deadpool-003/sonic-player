import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/track.dart';
import 'search_precision.dart';

class ArtistCatalogService {
  static final http.Client _http = http.Client();
  static final Map<String, ({List<Track> tracks, DateTime expiresAt})> _cache =
      {};

  static const Map<String, String> _headers = {
    'Content-Type': 'application/json',
    'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
    'X-YouTube-Client-Name': '67',
    'X-YouTube-Client-Version': '1.20260701.01.00',
  };

  static const Map<String, dynamic> _context = {
    'client': {
      'clientName': 'WEB_REMIX',
      'clientVersion': '1.20260701.01.00',
      'hl': 'en',
      'gl': 'IN',
    },
  };

  /// Progressive discography stream for ANY artist:
  /// - Wave 1 (~0.5s): Immediate top songs + page-1 songs search (clears spinner fast!)
  /// - Wave 2 (~1.5s): Official "See All Songs" (VL...) playlist pages
  /// - Wave 3 (~2.5s): Official Albums/Singles + extra paginated Songs-only search (up to 150 songs)
  static Stream<List<Track>> streamFullDiscography(
    String artistName, {
    String? channelIdHint,
    int maxTracks = 150,
    bool forceRefresh = false,
  }) async* {
    final cleanArtist = artistName
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .trim();
    if (cleanArtist.isEmpty) return;

    final cacheKey = cleanArtist.toLowerCase();
    if (!forceRefresh) {
      final hit = _cache[cacheKey];
      if (hit != null && DateTime.now().isBefore(hit.expiresAt)) {
        yield hit.tracks;
        return;
      }
    }

    final collected = <Track>[];
    final seenIds = <String>{};
    final seenTitleKeys = <String>{};

    bool addVerified(Track t, {required bool fromOfficialChannel}) {
      if (collected.length >= maxTracks) return false;
      if (t.id.isEmpty || seenIds.contains(t.id)) return false;
      if (SearchPrecision.isInterviewOrJunk(t, query: cleanArtist)) return false;

      final isOfficialArt = SearchPrecision.isOfficialAudioArt(t.thumbnailUrl);
      if (SearchPrecision.isVideoUpload(t) && !isOfficialArt) return false;

      if (!fromOfficialChannel && !_matchesArtist(cleanArtist, t)) {
        return false;
      }

      final titleKey = SearchPrecision.normalize(t.title);
      if (titleKey.isNotEmpty && seenTitleKeys.contains(titleKey)) return false;

      seenIds.add(t.id);
      if (titleKey.isNotEmpty) seenTitleKeys.add(titleKey);
      collected.add(t);
      return true;
    }

    // WAVE 1: Parallel channel browse + page-1 songs search for sub-second first paint
    final validHint = (channelIdHint != null && channelIdHint.startsWith('UC'))
        ? channelIdHint
        : null;

    final channelFuture = validHint != null
        ? _postBrowse(browseId: validHint)
        : _findArtistChannelId(cleanArtist).then(
            (cid) => cid != null ? _postBrowse(browseId: cid) : Future.value(null),
          );

    final searchPage1Future = _postJson('search', {
      'context': _context,
      'query': cleanArtist,
      'params': 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D',
    });

    final wave1 = await Future.wait([channelFuture, searchPage1Future]);
    final browseData = wave1[0];
    final searchPage1 = wave1[1];

    ({String? browseId, String? params, List<Track> inlineTracks})? topShelf;
    if (browseData != null) {
      topShelf = _extractArtistSongsShelf(browseData);
      for (final t in topShelf.inlineTracks) {
        addVerified(t, fromOfficialChannel: true);
      }
    }

    ({String token, bool isLegacyNext})? searchCont;
    if (searchPage1 != null) {
      for (final t in _extractItems(searchPage1, fallbackArtist: '')) {
        addVerified(t, fromOfficialChannel: false);
      }
      searchCont = _findContinuation(searchPage1);
    }

    if (collected.isNotEmpty) {
      yield List<Track>.unmodifiable(collected);
    }

    // WAVE 2: Official Artist "See All Songs" (VL...) paginated playlist
    if (topShelf?.browseId != null && collected.length < maxTracks) {
      final normalizedId = topShelf!.browseId!.startsWith('OLAK')
          ? 'VL${topShelf.browseId!}'
          : topShelf.browseId!;
      var plData = await _postBrowse(browseId: normalizedId, params: topShelf.params);
      final usedTokens = <String>{};

      for (int page = 0; page < 4 && plData != null && collected.length < maxTracks; page++) {
        int added = 0;
        for (final t in _extractItems(plData, fallbackArtist: cleanArtist)) {
          if (addVerified(t, fromOfficialChannel: true)) added++;
        }
        if (added > 0) {
          yield List<Track>.unmodifiable(collected);
        }
        final cont = _findContinuation(plData);
        if (cont == null || !usedTokens.add(cont.token)) break;
        plData = await _postContinuation('browse', cont);
      }
    }

    // WAVE 3: Official Albums/Singles (parallel batch) + extra Songs search pages
    if (browseData != null && collected.length < 70) {
      final albumIds = _extractAlbumBrowseIds(browseData).take(6).toList();
      if (albumIds.isNotEmpty) {
        final batches = await Future.wait(
          albumIds.map(
            (aid) => _fetchAlbumTracks(aid, fallbackArtist: cleanArtist),
          ),
        );
        int added = 0;
        for (final batch in batches) {
          for (final t in batch) {
            if (addVerified(t, fromOfficialChannel: true)) added++;
          }
        }
        if (added > 0) {
          yield List<Track>.unmodifiable(collected);
        }
      }
    }

    final usedSearchTokens = <String>{};
    for (int page = 0; page < 3 && searchCont != null && collected.length < maxTracks; page++) {
      if (!usedSearchTokens.add(searchCont.token)) break;
      final nextData = await _postContinuation('search', searchCont);
      if (nextData == null) break;
      int added = 0;
      for (final t in _extractItems(nextData, fallbackArtist: '')) {
        if (addVerified(t, fromOfficialChannel: false)) added++;
      }
      if (added > 0) {
        yield List<Track>.unmodifiable(collected);
      }
      searchCont = _findContinuation(nextData);
    }

    if (collected.isNotEmpty) {
      final finalSnapshot = List<Track>.unmodifiable(collected);
      _cache[cacheKey] = (
        tracks: finalSnapshot,
        expiresAt: DateTime.now().add(const Duration(minutes: 20)),
      );
      yield finalSnapshot;
    }
  }

  static Future<List<Track>> fetchFullDiscography(
    String artistName, {
    String? channelIdHint,
    int maxTracks = 150,
    bool forceRefresh = false,
  }) async {
    List<Track> latest = const [];
    await for (final batch in streamFullDiscography(
      artistName,
      channelIdHint: channelIdHint,
      maxTracks: maxTracks,
      forceRefresh: forceRefresh,
    )) {
      latest = batch;
    }
    return latest;
  }

  static List<Track> _extractItems(Map data, {required String fallbackArtist}) {
    final out = <Track>[];
    _walk(data, (map) {
      if (map['musicResponsiveListItemRenderer'] is Map) {
        final t = _parseResponsiveItem(
          map['musicResponsiveListItemRenderer'] as Map,
          fallbackArtist: fallbackArtist,
        );
        if (t != null) out.add(t);
      }
    });
    return out;
  }

  static bool _matchesArtist(String targetArtist, Track t) {
    final targetNorm = SearchPrecision.normalize(targetArtist);
    final targetTokens =
        targetNorm.split(' ').where((w) => w.length >= 2).toList();
    if (targetTokens.isEmpty) return true;

    final trackArtistNorm = SearchPrecision.normalize(t.artist);
    final trackTitleNorm = SearchPrecision.normalize(t.title);
    final combined = '$trackArtistNorm $trackTitleNorm';

    if (trackArtistNorm.contains(targetNorm) ||
        (targetNorm.contains(trackArtistNorm) && trackArtistNorm.length >= 4)) {
      return true;
    }

    final hits = targetTokens.where((tok) => combined.contains(tok)).length;
    return hits == targetTokens.length;
  }

  static Future<String?> _findArtistChannelId(String artistName) async {
    final targetNorm = SearchPrecision.normalize(artistName);

    for (final params in const ['EgWKAQIgAWoKEAkQBRAKEAMQBA%3D%3D', null]) {
      final body = <String, dynamic>{
        'context': _context,
        'query': artistName,
      };
      if (params != null) body['params'] = params;

      final data = await _postJson('search', body);
      if (data == null) continue;

      final candidates = <({String id, String name, double score})>[];
      _walk(data, (map) {
        if (!map.containsKey('musicResponsiveListItemRenderer')) return;
        final item = map['musicResponsiveListItemRenderer'];
        if (item is! Map) return;

        final browse = item['navigationEndpoint']?['browseEndpoint'];
        if (browse is! Map) return;

        final bid = browse['browseId'] as String?;
        if (bid == null || !bid.startsWith('UC')) return;

        final pageType = browse['browseEndpointContextSupportedConfigs']
            ?['browseEndpointContextMusicConfig']?['pageType'] as String?;
        if (pageType != null && pageType != 'MUSIC_PAGE_TYPE_ARTIST') return;

        final name = _flexColumnText(item, 0);
        if (name.isEmpty) return;

        final candNorm = SearchPrecision.normalize(name);
        double score = 0;
        if (candNorm == targetNorm) {
          score = 100;
        } else if (candNorm.contains(targetNorm) ||
            targetNorm.contains(candNorm)) {
          score = 70;
        } else {
          final tTokens =
              targetNorm.split(' ').where((w) => w.length >= 2).toSet();
          final cTokens =
              candNorm.split(' ').where((w) => w.length >= 2).toSet();
          if (tTokens.isNotEmpty) {
            score = (tTokens.where(cTokens.contains).length / tTokens.length) *
                60;
          }
        }
        if (score >= 55) {
          candidates.add((id: bid, name: name, score: score));
        }
      });

      if (candidates.isNotEmpty) {
        candidates.sort((a, b) => b.score.compareTo(a.score));
        return candidates.first.id;
      }
    }
    return null;
  }

  static ({
    String? browseId,
    String? params,
    List<Track> inlineTracks,
  }) _extractArtistSongsShelf(Map data) {
    String? songsBrowseId;
    String? songsParams;
    final inline = <Track>[];

    _walk(data, (map) {
      if (!map.containsKey('musicShelfRenderer')) return;
      final shelf = map['musicShelfRenderer'];
      if (shelf is! Map) return;

      final title = _runsText(shelf['title']?['runs']).toLowerCase();
      if (!title.contains('song')) return;

      final bottomBrowse = shelf['bottomEndpoint']?['browseEndpoint'];
      if (bottomBrowse is Map && bottomBrowse['browseId'] is String) {
        songsBrowseId ??= bottomBrowse['browseId'] as String;
        songsParams ??= bottomBrowse['params'] as String?;
      }

      final titleRuns = shelf['title']?['runs'];
      if (songsBrowseId == null && titleRuns is List && titleRuns.isNotEmpty) {
        final first = titleRuns.first;
        if (first is Map) {
          final tb = first['navigationEndpoint']?['browseEndpoint'];
          if (tb is Map && tb['browseId'] is String) {
            songsBrowseId = tb['browseId'] as String;
            songsParams = tb['params'] as String?;
          }
        }
      }

      final contents = shelf['contents'];
      if (contents is List) {
        for (final entry in contents) {
          if (entry is Map && entry['musicResponsiveListItemRenderer'] is Map) {
            final t = _parseResponsiveItem(
              entry['musicResponsiveListItemRenderer'] as Map,
              fallbackArtist: '',
            );
            if (t != null) inline.add(t);
          }
        }
      }
    });

    return (
      browseId: songsBrowseId,
      params: songsParams,
      inlineTracks: inline,
    );
  }

  static List<String> _extractAlbumBrowseIds(Map data) {
    final ids = <String>{};
    _walk(data, (map) {
      if (!map.containsKey('musicCarouselShelfRenderer')) return;
      final shelf = map['musicCarouselShelfRenderer'];
      if (shelf is! Map) return;

      final headerTitle = _runsText(
        shelf['header']?['musicCarouselShelfBasicHeaderRenderer']?['title']
            ?['runs'],
      ).toLowerCase();
      if (!headerTitle.contains('album') &&
          !headerTitle.contains('single') &&
          !headerTitle.contains('release')) {
        return;
      }

      final contents = shelf['contents'];
      if (contents is List) {
        for (final entry in contents) {
          if (entry is! Map) continue;
          final twoRow = entry['musicTwoRowItemRenderer'];
          if (twoRow is! Map) continue;
          final bid = twoRow['navigationEndpoint']?['browseEndpoint']
              ?['browseId'] as String?;
          if (bid != null && bid.startsWith('MPREb_')) {
            ids.add(bid);
          }
        }
      }
    });
    return ids.toList();
  }

  static Future<List<Track>> _fetchAlbumTracks(
    String albumBrowseId, {
    required String fallbackArtist,
  }) async {
    final data = await _postBrowse(browseId: albumBrowseId);
    if (data == null) return const [];

    String albumThumb = '';
    _walk(data, (map) {
      if (albumThumb.isNotEmpty) return;
      if (map.containsKey('musicResponsiveHeaderRenderer') ||
          map.containsKey('musicDetailHeaderRenderer')) {
        final hdr = map['musicResponsiveHeaderRenderer'] ??
            map['musicDetailHeaderRenderer'];
        if (hdr is Map) {
          albumThumb = _extractBestThumbnail(hdr);
        }
      }
    });

    final tracks = <Track>[];
    _walk(data, (map) {
      if (map['musicResponsiveListItemRenderer'] is Map) {
        final t = _parseResponsiveItem(
          map['musicResponsiveListItemRenderer'] as Map,
          fallbackArtist: fallbackArtist,
          fallbackThumb: albumThumb,
        );
        if (t != null) tracks.add(t);
      }
    });
    return tracks;
  }

  static Track? _parseResponsiveItem(
    Map item, {
    required String fallbackArtist,
    String fallbackThumb = '',
  }) {
    String? videoId = item['playlistItemData']?['videoId'] as String?;
    videoId ??= item['overlay']?['musicItemThumbnailOverlayRenderer']
            ?['content']?['musicPlayButtonRenderer']?['playNavigationEndpoint']
        ?['watchEndpoint']?['videoId'] as String?;

    if (videoId == null || videoId.isEmpty) {
      final flex0 = _flexColumnRuns(item, 0);
      for (final r in flex0) {
        final vid = r['navigationEndpoint']?['watchEndpoint']?['videoId'];
        if (vid is String && vid.isNotEmpty) {
          videoId = vid;
          break;
        }
      }
    }
    if (videoId == null || videoId.isEmpty) return null;

    final title = _flexColumnText(item, 0).trim();
    if (title.isEmpty) return null;

    final artistParts = <String>[];
    final fallbackRuns = <String>[];
    Duration? duration;

    final allColumns = <dynamic>[];
    if (item['flexColumns'] is List) {
      final fc = item['flexColumns'] as List;
      for (int i = 1; i < fc.length; i++) {
        allColumns.add(fc[i]);
      }
    }
    if (item['fixedColumns'] is List) {
      allColumns.addAll(item['fixedColumns'] as List);
    }

    for (final col in allColumns) {
      if (col is! Map) continue;
      final renderer = col['musicResponsiveListItemFlexColumnRenderer'] ??
          col['musicResponsiveListItemFixedColumnRenderer'];
      if (renderer is! Map) continue;
      final runs = renderer['text']?['runs'];
      if (runs is! List) continue;

      for (final run in runs.whereType()) {
        final txt = (run['text'] as String? ?? '').trim();
        if (txt.isEmpty ||
            txt == '•' ||
            txt == '·' ||
            txt == ',' ||
            txt == '&' ||
            txt == 'x') {
          continue;
        }

        final parsedDur = _tryParseDuration(txt);
        if (parsedDur != null) {
          duration ??= parsedDur;
          continue;
        }

        final low = txt.toLowerCase();
        if (low == 'song' ||
            low == 'video' ||
            low == 'single' ||
            low == 'album' ||
            low == 'ep' ||
            low == 'episode' ||
            low == 'podcast' ||
            low.endsWith('plays') ||
            low.endsWith('views') ||
            RegExp(r'^\d{4}$').hasMatch(low)) {
          continue;
        }

        final pageType = run['navigationEndpoint']?['browseEndpoint']
                ?['browseEndpointContextSupportedConfigs']
            ?['browseEndpointContextMusicConfig']?['pageType'] as String?;

        if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
          if (!artistParts.contains(txt)) artistParts.add(txt);
        } else if (pageType == null &&
            low != 'youtube music' &&
            fallbackRuns.length < 2) {
          fallbackRuns.add(txt);
        }
      }
    }

    String artist = artistParts.join(', ');
    if (artist.isEmpty && fallbackRuns.isNotEmpty) {
      artist = fallbackRuns.first;
    }
    if (artist.isEmpty || artist.toLowerCase() == 'youtube music') {
      artist = fallbackArtist;
    }
    if (artist.isEmpty) return null;

    var thumb = _extractBestThumbnail(item);
    if (thumb.isEmpty) {
      thumb = fallbackThumb.isNotEmpty
          ? fallbackThumb
          : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    }
    thumb = _upgradeThumb(thumb);

    return Track(
      id: videoId,
      title: title,
      artist: artist,
      duration: duration ?? const Duration(minutes: 3, seconds: 30),
      thumbnailUrl: thumb,
    );
  }

  static String _upgradeThumb(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    if (trimmed.contains('googleusercontent.com') || trimmed.contains('ggpht.com')) {
      final qIdx = trimmed.indexOf('?');
      final base = qIdx == -1 ? trimmed : trimmed.substring(0, qIdx);
      if (RegExp(r'=w\d+-h\d+').hasMatch(base)) {
        return base.replaceAll(RegExp(r'=w\d+-h\d+.*$'), '=w1200-h1200-l90-rj');
      }
      if (RegExp(r'=s\d+').hasMatch(base)) {
        return base.replaceAll(RegExp(r'=s\d+.*$'), '=s1200-c-k-c0x00ffffff-no-rj');
      }
      if (!base.contains('=')) {
        return '$base=w1200-h1200-l90-rj';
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

  static String _extractBestThumbnail(Map node) {
    final list = node['thumbnail']?['musicThumbnailRenderer']?['thumbnail']
            ?['thumbnails'] ??
        node['thumbnail']?['croppedSquareThumbnailRenderer']?['thumbnail']
            ?['thumbnails'];
    if (list is List && list.isNotEmpty) {
      final last = list.last;
      if (last is Map && last['url'] is String) {
        return last['url'] as String;
      }
    }
    return '';
  }

  static List _flexColumnRuns(Map item, int index) {
    final cols = item['flexColumns'];
    if (cols is! List || index >= cols.length) return const [];
    final col = cols[index];
    if (col is! Map) return const [];
    final runs =
        col['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs'];
    return runs is List ? runs.whereType().toList() : const [];
  }

  static String _flexColumnText(Map item, int index) {
    return _flexColumnRuns(item, index)
        .map((r) => r['text'] as String? ?? '')
        .join()
        .trim();
  }

  static String _runsText(dynamic runs) {
    if (runs is! List) return '';
    return runs
        .whereType()
        .map((r) => r['text'] as String? ?? '')
        .join()
        .trim();
  }

  static Duration? _tryParseDuration(String s) {
    final m = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{2})$').firstMatch(s.trim());
    if (m == null) return null;
    final h = int.tryParse(m.group(1) ?? '0') ?? 0;
    final min = int.tryParse(m.group(2) ?? '0') ?? 0;
    final sec = int.tryParse(m.group(3) ?? '0') ?? 0;
    return Duration(hours: h, minutes: min, seconds: sec);
  }

  static ({String token, bool isLegacyNext})? _findContinuation(Map data) {
    ({String token, bool isLegacyNext})? found;
    _walk(data, (map) {
      if (found != null) return;
      final nextCont = map['nextContinuationData'];
      if (nextCont is Map && nextCont['continuation'] is String) {
        found = (
          token: nextCont['continuation'] as String,
          isLegacyNext: true,
        );
        return;
      }
      final cmd = map['continuationEndpoint']?['continuationCommand'];
      if (cmd is Map && cmd['token'] is String) {
        found = (
          token: cmd['token'] as String,
          isLegacyNext: false,
        );
      }
    });
    return found;
  }

  static Future _postBrowse({
    required String browseId,
    String? params,
  }) async {
    final body = <String, dynamic>{
      'context': _context,
      'browseId': browseId,
    };
    if (params != null && params.isNotEmpty) {
      body['params'] = params;
    }
    return _postJson('browse', body);
  }

  static Future _postContinuation(
    String endpoint,
    ({String token, bool isLegacyNext}) cont,
  ) async {
    if (cont.isLegacyNext) {
      final enc = Uri.encodeQueryComponent(cont.token);
      final uri = Uri.parse(
        'https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false&ctoken=$enc&continuation=$enc&type=next',
      );
      try {
        final res = await _http
            .post(uri, headers: _headers, body: jsonEncode({'context': _context}))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) return null;
        final d = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        return d is Map ? d : null;
      } catch (_) {
        return null;
      }
    }
    return _postJson(endpoint, {
      'context': _context,
      'continuation': cont.token,
    });
  }

  static Future _postJson(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    try {
      final uri = Uri.parse(
        'https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false',
      );
      final res = await _http
          .post(uri, headers: _headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final d = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      return d is Map ? d : null;
    } catch (_) {
      return null;
    }
  }

  static void _walk(dynamic node, void Function(Map) visitor) {
    if (node is Map) {
      visitor(node);
      for (final v in node.values) {
        _walk(v, visitor);
      }
    } else if (node is List) {
      for (final item in node) {
        _walk(item, visitor);
      }
    }
  }
}
