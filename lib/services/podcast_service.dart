import 'search_precision.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/podcast.dart';
import 'music_service.dart';

class PodcastSearchResults {
  final List<PodcastShow> shows;
  final List<PodcastEpisode> episodes;

  const PodcastSearchResults({
    required this.shows,
    required this.episodes,
  });
}

class PodcastService {
  final http.Client _http = http.Client();

  final Map<String, PodcastSearchResults> _searchCache = {};
  final Map<String, ({PodcastShow show, List<PodcastEpisode> episodes})>
      _feedCache = {};
  List<PodcastShow>? _trendingCache;

  static const Map<String, String> _headers = {
    'User-Agent': 'SonicPlayer/2.0 (Android; PodcastClient)',
    'Accept': 'application/json, application/xml, text/xml, */*',
  };

  /// Expands common short podcast acronyms so Apple/Pocket Casts/YouTube all hit immediately
  static const Map<String, List<String>> _aliasQueries = {
    'svk': ['Schumy Vanna Kaviyangal'],
    'svk podcast': ['Schumy Vanna Kaviyangal'],
    'wsr': ['Wild South Raiders'],
    'wsr podcast': ['Wild South Raiders'],
    'temple monkeys': ['Meta Monkeys Podcast', 'Vocal Oli', 'Temple Monkeys'],
    'sammy kannu': ['Sammy Kannu', 'Saami Kannu'],
    'sammy kanu': ['Sammy Kannu', 'Saami Kannu'],
    'jre': ['Joe Rogan Experience'],
  };

  /// Known direct public RSS feeds (Spotify for Creators / Anchor) for popular regional shows
  static const Map<String, List<PodcastShow>> _knownAliasShows = {
    'svk': [
      PodcastShow(
        id: 'anchor_svk',
        title: 'Schumy Vanna Kaviyangal Bodcast',
        author: 'Schumy Vanna Kaviyangal',
        feedUrl: 'https://anchor.fm/s/e337170/podcast/rss',
        artworkUrl: '',
        genre: 'Spotify / RSS',
      ),
    ],
    'schumy': [
      PodcastShow(
        id: 'anchor_svk',
        title: 'Schumy Vanna Kaviyangal Bodcast',
        author: 'Schumy Vanna Kaviyangal',
        feedUrl: 'https://anchor.fm/s/e337170/podcast/rss',
        artworkUrl: '',
        genre: 'Spotify / RSS',
      ),
    ],
    'wsr': [
      PodcastShow(
        id: 'anchor_wsr',
        title: 'Wild South Raiders Podcast',
        author: 'Wild South Raiders',
        feedUrl: 'https://anchor.fm/s/1082563c8/podcast/rss',
        artworkUrl: '',
        genre: 'Spotify / RSS',
      ),
    ],
    'wild south': [
      PodcastShow(
        id: 'anchor_wsr',
        title: 'Wild South Raiders Podcast',
        author: 'Wild South Raiders',
        feedUrl: 'https://anchor.fm/s/1082563c8/podcast/rss',
        artworkUrl: '',
        genre: 'Spotify / RSS',
      ),
    ],
  };

  /// Multi-engine search: Apple Podcasts (IN+US+Episodes), Pocket Casts, and YouTube Shows/Channels/Episodes
  Future<PodcastSearchResults> searchAll(
    String query, {
    String country = 'in',
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const PodcastSearchResults(shows: [], episodes: []);
    }

    final lower = trimmed.toLowerCase();
    final cacheKey = '${country}_$lower';
    final cached = _searchCache[cacheKey];
    if (cached != null) return cached;

    final expandedTerms = <String>[trimmed];
    _aliasQueries.forEach((key, expansions) {
      if (lower == key || lower.contains(key)) {
        for (final exp in expansions) {
          if (!expandedTerms.any((t) => t.toLowerCase() == exp.toLowerCase())) {
            expandedTerms.add(exp);
          }
        }
      }
    });

    final primaryTerm =
        expandedTerms.length > 1 ? expandedTerms[1] : expandedTerms.first;

    final futures = <Future<dynamic>>[
      _searchAppleShows(primaryTerm, country: country),
      _searchAppleShows(primaryTerm, country: 'us'),
      _searchAppleViaEpisodes(trimmed, country: country),
      _searchPocketCasts(primaryTerm),
      _searchYouTubePodcasts(trimmed),
    ];
    if (primaryTerm != trimmed) {
      futures.add(_searchYouTubePodcasts(primaryTerm));
    }

    final results = await Future.wait(futures);

    final mergedShows = <PodcastShow>[];
    final seenFeeds = <String>{};
    final seenTitles = <String>{};

    void addShow(PodcastShow s) {
      final feedKey = s.feedUrl.trim().toLowerCase();
      final titleKey = s.title.trim().toLowerCase();
      if (feedKey.isEmpty || titleKey.isEmpty) return;
      if (seenFeeds.add(feedKey) && seenTitles.add(titleKey)) {
        mergedShows.add(s);
      }
    }

    for (final s in (results[0] as List<PodcastShow>)) {
      addShow(s);
    }
    for (final s in (results[1] as List<PodcastShow>)) {
      addShow(s);
    }
    final appleEpBundle =
        results[2] as ({List<PodcastShow> shows, List<PodcastEpisode> episodes});
    for (final s in appleEpBundle.shows) {
      addShow(s);
    }
    for (final s in (results[3] as List<PodcastShow>)) {
      addShow(s);
    }
    final ytBundle1 =
        results[4] as ({List<PodcastShow> shows, List<PodcastEpisode> episodes});
    for (final s in ytBundle1.shows) {
      addShow(s);
    }
    if (results.length > 5) {
      final ytBundle2 = results[5]
          as ({List<PodcastShow> shows, List<PodcastEpisode> episodes});
      for (final s in ytBundle2.shows) {
        addShow(s);
      }
    }

    // Ensure direct Spotify-hosted RSS feeds appear if an alias matched and wasn't already added
    _knownAliasShows.forEach((key, shows) {
      if (lower == key || lower.contains(key)) {
        for (final s in shows) {
          addShow(s);
        }
      }
    });

    final mergedEpisodes = <PodcastEpisode>[];
    final seenEpIds = <String>{};

    void addEp(PodcastEpisode e) {
      if (e.audioUrl.isEmpty || e.title.isEmpty) return;
      if (seenEpIds.add(e.id)) {
        mergedEpisodes.add(e);
      }
    }

    for (final e in appleEpBundle.episodes) {
      addEp(e);
    }
    for (final e in ytBundle1.episodes) {
      addEp(e);
    }
    if (results.length > 5) {
      final ytBundle2 = results[5]
          as ({List<PodcastShow> shows, List<PodcastEpisode> episodes});
      for (final e in ytBundle2.episodes) {
        addEp(e);
      }
    }

    final combined = PodcastSearchResults(
      shows: mergedShows,
      episodes: mergedEpisodes,
    );
    _searchCache[cacheKey] = combined;
    return combined;
  }

  Future<List<PodcastShow>> _searchPocketCasts(String query) async {
    final endpoints = [
      'https://api.pocketcasts.com/discover/search',
      'https://refresh.pocketcasts.com/discover/search',
    ];
    for (final endpoint in endpoints) {
      try {
        final res = await _http
            .post(
              Uri.parse(endpoint),
              headers: const {
                'Content-Type': 'application/json',
                'Origin': 'https://pocketcasts.com',
                'User-Agent': 'SonicPlayer/2.0',
              },
              body: jsonEncode({'term': query}),
            )
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) continue;

        final decoded =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        final list = (decoded is Map ? decoded['podcasts'] : null) as List?;
        if (list == null || list.isEmpty) continue;

        final shows = <PodcastShow>[];
        for (final item in list) {
          if (item is! Map) continue;
          final uuid = (item['uuid'] as String? ?? '').trim();
          final title = (item['title'] as String? ?? '').trim();
          if (uuid.isEmpty || title.isEmpty) continue;
          shows.add(
            PodcastShow(
              id: 'pc_$uuid',
              title: title,
              author: (item['author'] as String? ?? 'Podcast').trim(),
              feedUrl: 'pcast://$uuid',
              artworkUrl:
                  'https://static.pocketcasts.com/discover/images/400/$uuid.jpg',
              genre: 'Pocket Casts',
              description: (item['description'] as String? ?? '').trim(),
            ),
          );
        }
        if (shows.isNotEmpty) return shows;
      } catch (_) {}
    }
    return const [];
  }

  Future<List<PodcastShow>> _searchAppleShows(
    String query, {
    String country = 'in',
  }) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'country': country,
        'media': 'podcast',
        'entity': 'podcast',
        'explicit': 'Yes',
        'limit': '25',
      });

      final res = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];

      final decoded =
          jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      final rawResults = (decoded is Map ? decoded['results'] : null) as List?;
      if (rawResults == null) return const [];

      final shows = <PodcastShow>[];
      for (final item in rawResults) {
        if (item is! Map) continue;
        final feedUrl = (item['feedUrl'] as String? ?? '').trim();
        final title = (item['collectionName'] as String? ??
                item['trackName'] as String? ??
                '')
            .trim();
        if (feedUrl.isEmpty || title.isEmpty) continue;

        shows.add(
          PodcastShow(
            id: '${item['collectionId'] ?? feedUrl.hashCode}',
            title: title,
            author: (item['artistName'] as String? ?? 'Podcast').trim(),
            feedUrl: feedUrl,
            artworkUrl: (item['artworkUrl600'] as String?) ??
                (item['artworkUrl100'] as String?) ??
                '',
            genre: (item['primaryGenreName'] as String? ?? 'Podcast').trim(),
          ),
        );
      }
      return shows;
    } catch (_) {
      return const [];
    }
  }

  Future<({List<PodcastShow> shows, List<PodcastEpisode> episodes})>
      _searchAppleViaEpisodes(
    String query, {
    String country = 'in',
  }) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'country': country,
        'media': 'podcast',
        'entity': 'podcastEpisode',
        'explicit': 'Yes',
        'limit': '25',
      });

      final res = await _http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        return (
          shows: const <PodcastShow>[],
          episodes: const <PodcastEpisode>[],
        );
      }

      final decoded =
          jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      final rawResults = (decoded is Map ? decoded['results'] : null) as List?;
      if (rawResults == null) {
        return (
          shows: const <PodcastShow>[],
          episodes: const <PodcastEpisode>[],
        );
      }

      final collectionIds = <String>{};
      final episodes = <PodcastEpisode>[];

      for (final item in rawResults) {
        if (item is! Map) continue;
        final colId = item['collectionId'];
        if (colId != null) collectionIds.add('$colId');

        final audioUrl = (item['episodeUrl'] as String? ?? '').trim();
        final epTitle = (item['trackName'] as String? ?? '').trim();
        if (audioUrl.isEmpty || epTitle.isEmpty) continue;

        final durMs = (item['trackTimeMillis'] as int?) ?? 1800000;
        episodes.add(
          PodcastEpisode(
            id: 'apple_${item['trackId'] ?? audioUrl.hashCode}',
            showId: '${colId ?? ''}',
            showTitle: (item['collectionName'] as String? ?? 'Podcast').trim(),
            author: (item['artistName'] as String? ??
                    item['collectionName'] as String? ??
                    'Podcast')
                .trim(),
            title: epTitle,
            description: (item['description'] as String? ?? '').trim(),
            audioUrl: audioUrl,
            artworkUrl: (item['artworkUrl600'] as String?) ??
                (item['artworkUrl160'] as String?) ??
                '',
            duration: Duration(milliseconds: durMs > 0 ? durMs : 1800000),
            pubDate: DateTime.tryParse((item['releaseDate'] as String?) ?? ''),
          ),
        );
      }

      final shows = <PodcastShow>[];
      if (collectionIds.isNotEmpty) {
        final lookupUri = Uri.https('itunes.apple.com', '/lookup', {
          'id': collectionIds.take(15).join(','),
          'country': country,
        });
        final lookupRes = await _http
            .get(lookupUri, headers: _headers)
            .timeout(const Duration(seconds: 8));

        if (lookupRes.statusCode == 200) {
          final lookupJson = jsonDecode(
            utf8.decode(lookupRes.bodyBytes, allowMalformed: true),
          );
          final items =
              (lookupJson is Map ? lookupJson['results'] : null) as List?;
          if (items != null) {
            for (final item in items) {
              if (item is! Map) continue;
              final feedUrl = (item['feedUrl'] as String? ?? '').trim();
              final title = (item['collectionName'] as String? ?? '').trim();
              if (feedUrl.isEmpty || title.isEmpty) continue;
              shows.add(
                PodcastShow(
                  id: '${item['collectionId'] ?? feedUrl.hashCode}',
                  title: title,
                  author: (item['artistName'] as String? ?? 'Podcast').trim(),
                  feedUrl: feedUrl,
                  artworkUrl: (item['artworkUrl600'] as String?) ??
                      (item['artworkUrl100'] as String?) ??
                      '',
                  genre:
                      (item['primaryGenreName'] as String? ?? 'Podcast').trim(),
                ),
              );
            }
          }
        }
      }

      return (shows: shows, episodes: episodes);
    } catch (_) {
      return (
        shows: const <PodcastShow>[],
        episodes: const <PodcastEpisode>[],
      );
    }
  }

  /// Searches YouTube for Podcast Playlists (ytpl://), Podcast Channels (ytch://), and Episodes (yt://)
  Future<({List<PodcastShow> shows, List<PodcastEpisode> episodes})>
      _searchYouTubePodcasts(String query) async {
    final shows = <PodcastShow>[];
    final episodes = <PodcastEpisode>[];
    final seenShowIds = <String>{};
    final seenEpIds = <String>{};

    final podQuery =
        query.toLowerCase().contains('podcast') ? query : '$query podcast';

    try {
      final uri = Uri.parse(
        'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
      );
      final res = await _http
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20260101.00.00',
                  'hl': 'en',
                  'gl': 'IN',
                },
              },
              'query': podQuery,
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final decoded =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        _walkYouTubeSearch(decoded, shows, episodes, seenShowIds, seenEpIds);
      }
    } catch (_) {}

    if (episodes.isEmpty) {
      final yt = YoutubeExplode();
      try {
        final list =
            await yt.search.search(podQuery).timeout(const Duration(seconds: 8));
        for (final video in list.take(15)) {
          final vid = video.id.value;
          if (vid.isEmpty || !seenEpIds.add('yt_$vid')) continue;
          episodes.add(
            PodcastEpisode(
              id: 'yt_$vid',
              showId: video.channelId.value,
              showTitle: video.author,
              author: video.author,
              title: video.title,
              description: video.description,
              audioUrl: 'yt://$vid',
              artworkUrl:
                  MusicService.upgradeArtworkUrl(video.thumbnails.highResUrl),
              duration: video.duration ?? const Duration(minutes: 30),
              pubDate: video.uploadDate,
            ),
          );
        }
      } catch (_) {
      } finally {
        yt.close();
      }
    }

    return (shows: shows, episodes: episodes);
  }

  void _walkYouTubeSearch(
    dynamic node,
    List<PodcastShow> shows,
    List<PodcastEpisode> episodes,
    Set<String> seenShowIds,
    Set<String> seenEpIds,
  ) {
    if (shows.length >= 16 && episodes.length >= 24) return;

    if (node is List) {
      for (final child in node) {
        _walkYouTubeSearch(child, shows, episodes, seenShowIds, seenEpIds);
      }
      return;
    }
    if (node is! Map) return;

    // 1. YouTube Podcast Channel (e.g. Temple Monkeys, Meta Monkeys, SVK, WSR)
    final ch = node['channelRenderer'];
    if (ch is Map && shows.length < 16) {
      final chId = (ch['channelId'] as String? ?? '').trim();
      final title = _extractYtText(ch['title']).trim();
      if (chId.isNotEmpty && title.isNotEmpty && seenShowIds.add('ch_$chId')) {
        var thumb = _extractYtThumb(ch['thumbnail']) ?? '';
        if (thumb.startsWith('//')) thumb = 'https:$thumb';
        shows.add(
          PodcastShow(
            id: 'ytch_$chId',
            title: title,
            author: _extractYtText(ch['subscriberCountText']).trim().isNotEmpty
                ? _extractYtText(ch['subscriberCountText']).trim()
                : 'YouTube Channel',
            feedUrl: 'ytch://$chId',
            artworkUrl: thumb,
            genre: 'Podcast Channel',
            description: _extractYtText(ch['descriptionSnippet']).trim(),
          ),
        );
      }
      return;
    }

    // 2. YouTube Podcast Playlist
    final pl = node['playlistRenderer'];
    if (pl is Map && shows.length < 16) {
      final plId = (pl['playlistId'] as String? ?? '').trim();
      final title = _extractYtText(pl['title']).trim();
      if (plId.isNotEmpty && title.isNotEmpty && seenShowIds.add('pl_$plId')) {
        final author = _extractYtText(pl['shortBylineText']).trim();
        final thumb = _extractYtThumb(pl['thumbnails']) ??
            _extractYtThumb(pl['thumbnailRenderer']);
        shows.add(
          PodcastShow(
            id: 'ytpl_$plId',
            title: title,
            author: author.isNotEmpty ? author : 'YouTube Podcast',
            feedUrl: 'ytpl://$plId',
            artworkUrl: thumb ?? '',
            genre: 'YouTube Podcast',
          ),
        );
      }
      return;
    }

    // 3. YouTube LockupViewModel (newer YouTube Podcast format)
    final lockup = node['lockupViewModel'];
    if (lockup is Map && shows.length < 16) {
      final contentType = (lockup['contentType'] as String? ?? '');
      final contentId = (lockup['contentId'] as String? ?? '').trim();
      if ((contentType.contains('PODCAST') ||
              contentType.contains('PLAYLIST')) &&
          contentId.isNotEmpty &&
          seenShowIds.add('pl_$contentId')) {
        final meta = lockup['metadata'];
        final lockupMeta = meta is Map ? meta['lockupMetadataViewModel'] : null;
        final title = _extractYtText(
          lockupMeta is Map ? lockupMeta['title'] : null,
        ).trim();
        if (title.isNotEmpty) {
          final thumb = _extractYtThumb(lockup['contentImage']);
          shows.add(
            PodcastShow(
              id: 'ytpl_$contentId',
              title: title,
              author: 'YouTube Podcast',
              feedUrl: 'ytpl://$contentId',
              artworkUrl: thumb ?? '',
              genre: 'YouTube Podcast',
            ),
          );
        }
      }
      return;
    }

    // 4. Direct YouTube Podcast Episode (also captures parent channel as a followable show!)
    final vid = node['videoRenderer'];
    if (vid is Map && episodes.length < 24) {
      final videoId = (vid['videoId'] as String? ?? '').trim();
      final title = _extractYtText(vid['title']).trim();
      if (videoId.isNotEmpty &&
          title.isNotEmpty &&
          seenEpIds.add('yt_$videoId')) {
        final author = _extractYtText(vid['ownerText']).trim();
        final lenText = _extractYtText(vid['lengthText']).trim();
        final duration = _parseDuration(lenText);

        // Extract channelId from ownerText navigationEndpoint so users can follow the channel too
        final ownerRuns = (vid['ownerText'] is Map)
            ? (vid['ownerText'] as Map)['runs'] as List?
            : null;
        final firstRun = ownerRuns != null && ownerRuns.isNotEmpty
            ? ownerRuns.first as Map?
            : null;
        final browseId =
            ((firstRun?['navigationEndpoint'] as Map?)?['browseEndpoint']
                as Map?)?['browseId'] as String?;

        final thumb = _extractYtThumb(vid['thumbnail']) ??
            'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

        if (browseId != null &&
            browseId.startsWith('UC') &&
            author.isNotEmpty &&
            shows.length < 16 &&
            seenShowIds.add('ch_$browseId')) {
          final avatar = _extractYtThumb(
            vid['channelThumbnailSupportedRenderers'],
          );
          shows.add(
            PodcastShow(
              id: 'ytch_$browseId',
              title: author,
              author: 'YouTube Podcast Channel',
              feedUrl: 'ytch://$browseId',
              artworkUrl: avatar ?? MusicService.upgradeArtworkUrl(thumb),
              genre: 'Podcast Channel',
            ),
          );
        }

        if (lenText.isEmpty || duration.inSeconds >= 120) {
          episodes.add(
            PodcastEpisode(
              id: 'yt_$videoId',
              showId: browseId ?? author,
              showTitle: author.isNotEmpty ? author : 'YouTube Podcast',
              author: author.isNotEmpty ? author : 'YouTube',
              title: title,
              description: _extractYtText(vid['detailedMetadataSnippets']).trim(),
              audioUrl: 'yt://$videoId',
              artworkUrl: MusicService.upgradeArtworkUrl(thumb),
              duration: duration,
            ),
          );
        }
      }
      return;
    }

    for (final v in node.values) {
      _walkYouTubeSearch(v, shows, episodes, seenShowIds, seenEpIds);
    }
  }

  String _extractYtText(dynamic node) {
    if (node == null) return '';
    if (node is String) return node;
    if (node is Map) {
      if (node['simpleText'] is String) return node['simpleText'] as String;
      if (node['content'] is String) return node['content'] as String;
      final runs = node['runs'];
      if (runs is List) {
        return runs
            .whereType()
            .map((r) => (r['text'] as String?) ?? '')
            .join();
      }
      if (node['snippetText'] != null) {
        return _extractYtText(node['snippetText']);
      }
    }
    if (node is List && node.isNotEmpty) {
      return _extractYtText(node.first);
    }
    return '';
  }

  String? _extractYtThumb(dynamic node) {
    if (node is List) {
      for (final item in node.reversed) {
        final found = _extractYtThumb(item);
        if (found != null) return found;
      }
      return null;
    }
    if (node is! Map) return null;
    final url = node['url'];
    if (url is String && (url.startsWith('http') || url.startsWith('//'))) {
      final full = url.startsWith('//') ? 'https:$url' : url;
      return MusicService.upgradeArtworkUrl(full);
    }
    for (final key in const [
      'thumbnails',
      'sources',
      'image',
      'primaryThumbnail',
      'thumbnailViewModel',
      'collectionThumbnailViewModel',
      'playlistCustomThumbnailRenderer',
      'channelThumbnailWithLinkRenderer',
      'thumbnail',
    ]) {
      if (node[key] != null) {
        final found = _extractYtThumb(node[key]);
        if (found != null) return found;
      }
    }
    return null;
  }

  Future<List<PodcastShow>> fetchTrendingShows({String country = 'in'}) async {
    if (_trendingCache != null && _trendingCache!.isNotEmpty) {
      return _trendingCache!;
    }

    try {
      final chartUri = Uri.parse(
        'https://itunes.apple.com/$country/rss/toppodcasts/limit=18/json',
      );
      final chartRes = await _http
          .get(chartUri, headers: _headers)
          .timeout(const Duration(seconds: 8));

      if (chartRes.statusCode == 200) {
        final chartJson =
            jsonDecode(utf8.decode(chartRes.bodyBytes, allowMalformed: true));
        final entries =
            ((chartJson is Map ? chartJson['feed'] : null) as Map?)?['entry']
                as List?;
        if (entries != null && entries.isNotEmpty) {
          final ids = <String>[];
          for (final entry in entries) {
            if (entry is! Map) continue;
            final id = ((entry['id'] as Map?)?['attributes'] as Map?)?['im:id'];
            if (id is String && id.isNotEmpty) ids.add(id);
          }

          if (ids.isNotEmpty) {
            final lookupUri = Uri.https('itunes.apple.com', '/lookup', {
              'id': ids.join(','),
              'country': country,
            });
            final lookupRes = await _http
                .get(lookupUri, headers: _headers)
                .timeout(const Duration(seconds: 10));

            if (lookupRes.statusCode == 200) {
              final lookupJson = jsonDecode(
                utf8.decode(lookupRes.bodyBytes, allowMalformed: true),
              );
              final results =
                  (lookupJson is Map ? lookupJson['results'] : null) as List?;
              if (results != null) {
                final shows = <PodcastShow>[];
                for (final item in results) {
                  if (item is! Map) continue;
                  final feedUrl = (item['feedUrl'] as String? ?? '').trim();
                  final title =
                      (item['collectionName'] as String? ?? '').trim();
                  if (feedUrl.isEmpty || title.isEmpty) continue;
                  shows.add(
                    PodcastShow(
                      id: '${item['collectionId'] ?? feedUrl.hashCode}',
                      title: title,
                      author:
                          (item['artistName'] as String? ?? 'Podcast').trim(),
                      feedUrl: feedUrl,
                      artworkUrl: (item['artworkUrl600'] as String?) ??
                          (item['artworkUrl100'] as String?) ??
                          '',
                      genre:
                          (item['primaryGenreName'] as String? ?? 'Trending')
                              .trim(),
                    ),
                  );
                }
                if (shows.isNotEmpty) {
                  _trendingCache = shows;
                  return shows;
                }
              }
            }
          }
        }
      }
    } catch (_) {}

    final fallback = (await searchAll('india podcast')).shows;
    _trendingCache = fallback;
    return fallback;
  }

  /// Loads episodes for Pocket Casts (pcast://), YouTube Channels (ytch://), YouTube Playlists (ytpl://), or RSS
  Future<({PodcastShow show, List<PodcastEpisode> episodes})> fetchFeed(
    PodcastShow baseShow, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _feedCache.containsKey(baseShow.feedUrl)) {
      return _feedCache[baseShow.feedUrl]!;
    }

    if (baseShow.feedUrl.startsWith('pcast://')) {
      final uuid = baseShow.feedUrl.substring(8);
      final bundle = await _fetchPocketCastsFeed(baseShow, uuid);
      _feedCache[baseShow.feedUrl] = bundle;
      return bundle;
    }

    if (baseShow.feedUrl.startsWith('ytch://')) {
      final channelId = baseShow.feedUrl.substring(7);
      final bundle = await _fetchYouTubeChannelFeed(baseShow, channelId);
      _feedCache[baseShow.feedUrl] = bundle;
      return bundle;
    }

    if (baseShow.feedUrl.startsWith('ytpl://')) {
      final plId = baseShow.feedUrl.substring(7);
      final bundle = await _fetchYouTubePlaylistFeed(baseShow, plId);
      _feedCache[baseShow.feedUrl] = bundle;
      return bundle;
    }

    final bundle = await _fetchRssXmlFeed(baseShow);
    _feedCache[baseShow.feedUrl] = bundle;
    return bundle;
  }

  /// Fetches uploads from any YouTube Podcast Channel via YouTube's public Atom XML feed (fast & zero-auth)
  Future<({PodcastShow show, List<PodcastEpisode> episodes})>
      _fetchYouTubeChannelFeed(PodcastShow baseShow, String channelId) async {
    final uri = Uri.parse(
      'https://www.youtube.com/feeds/videos.xml?channel_id=$channelId',
    );
    final res = await _http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw Exception('YouTube channel feed returned HTTP ${res.statusCode}.');
    }

    final doc =
        XmlDocument.parse(utf8.decode(res.bodyBytes, allowMalformed: true));
    final feed = doc.rootElement;
    final chTitle = _childText(feed, 'title') ?? baseShow.title;

    final episodes = <PodcastEpisode>[];
    for (final entry in feed.findElements('entry')) {
      final videoId = _childText(entry, 'yt:videoId') ?? '';
      final title = _childText(entry, 'title') ?? '';
      if (videoId.isEmpty || title.isEmpty) continue;

      final published = DateTime.tryParse(_childText(entry, 'published') ?? '');
      final mediaGroup = _firstChild(entry, 'media:group');
      final desc = mediaGroup != null
          ? (_childText(mediaGroup, 'media:description') ?? '')
          : '';

      episodes.add(
        PodcastEpisode(
          id: 'yt_$videoId',
          showId: 'ytch_$channelId',
          showTitle: chTitle,
          author: chTitle,
          title: title,
          description: desc,
          audioUrl: 'yt://$videoId',
          artworkUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
          duration: const Duration(minutes: 30),
          pubDate: published,
        ),
      );
    }

    final resolvedShow = PodcastShow(
      id: 'ytch_$channelId',
      title: chTitle,
      author: baseShow.author.isNotEmpty ? baseShow.author : 'YouTube Channel',
      feedUrl: 'ytch://$channelId',
      artworkUrl: baseShow.artworkUrl.isNotEmpty
          ? baseShow.artworkUrl
          : (episodes.isNotEmpty ? episodes.first.artworkUrl : ''),
      genre: 'Podcast Channel',
      description: baseShow.description,
    );
    return (show: resolvedShow, episodes: episodes);
  }

  Future<({PodcastShow show, List<PodcastEpisode> episodes})>
      _fetchPocketCastsFeed(PodcastShow baseShow, String uuid) async {
    final uri = Uri.parse(
      'https://podcast-api.pocketcasts.com/podcast/full/$uuid',
    );
    final res = await _http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('Pocket Casts returned HTTP ${res.statusCode}.');
    }

    final decoded =
        jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    final pod = (decoded is Map ? decoded['podcast'] : null) as Map?;
    if (pod == null) {
      throw Exception('Could not read Pocket Casts show metadata.');
    }

    final title = (pod['title'] as String? ?? baseShow.title).trim();
    final author = (pod['author'] as String? ?? baseShow.author).trim();
    final desc = _stripHtml((pod['description'] as String? ?? '').trim());
    final art = baseShow.artworkUrl.isNotEmpty
        ? baseShow.artworkUrl
        : 'https://static.pocketcasts.com/discover/images/400/$uuid.jpg';

    final resolvedShow = PodcastShow(
      id: 'pc_$uuid',
      title: title.isNotEmpty ? title : 'Podcast',
      author: author.isNotEmpty ? author : 'Podcast',
      feedUrl: 'pcast://$uuid',
      artworkUrl: art,
      genre: 'Pocket Casts',
      description: desc,
    );

    final rawEps = (pod['episodes'] as List?) ?? [];
    final episodes = <PodcastEpisode>[];
    for (final item in rawEps) {
      if (item is! Map) continue;
      final audioUrl = (item['url'] as String? ?? '').trim();
      final epTitle = (item['title'] as String? ?? '').trim();
      if (audioUrl.isEmpty || epTitle.isEmpty) continue;
      final durSec = (item['duration'] as num?)?.round() ?? 1800;
      episodes.add(
        PodcastEpisode(
          id: 'pc_${item['uuid'] ?? audioUrl.hashCode}',
          showId: resolvedShow.id,
          showTitle: resolvedShow.title,
          author: resolvedShow.author,
          title: epTitle,
          description: '',
          audioUrl: audioUrl,
          artworkUrl: resolvedShow.artworkUrl,
          duration: Duration(seconds: durSec > 0 ? durSec : 1800),
          pubDate: DateTime.tryParse((item['published'] as String?) ?? ''),
        ),
      );
      if (episodes.length >= 150) break;
    }

    return (show: resolvedShow, episodes: episodes);
  }

  Future<({PodcastShow show, List<PodcastEpisode> episodes})>
      _fetchYouTubePlaylistFeed(PodcastShow baseShow, String plId) async {
    final yt = YoutubeExplode();
    try {
      final pl =
          await yt.playlists.get(plId).timeout(const Duration(seconds: 10));
      final episodes = <PodcastEpisode>[];
      await for (final video in yt.playlists.getVideos(pl.id).take(120)) {
        final vid = video.id.value;
        if (vid.isEmpty) continue;
        episodes.add(
          PodcastEpisode(
            id: 'yt_$vid',
            showId: 'ytpl_$plId',
            showTitle: pl.title.isNotEmpty ? pl.title : baseShow.title,
            author: video.author,
            title: video.title,
            description: video.description,
            audioUrl: 'yt://$vid',
            artworkUrl:
                MusicService.upgradeArtworkUrl(video.thumbnails.highResUrl),
            duration: video.duration ?? const Duration(minutes: 30),
            pubDate: video.uploadDate,
          ),
        );
      }

      final art = baseShow.artworkUrl.isNotEmpty
          ? baseShow.artworkUrl
          : (episodes.isNotEmpty ? episodes.first.artworkUrl : '');
      final resolvedShow = PodcastShow(
        id: 'ytpl_$plId',
        title: pl.title.isNotEmpty ? pl.title : baseShow.title,
        author: pl.author.isNotEmpty ? pl.author : baseShow.author,
        feedUrl: 'ytpl://$plId',
        artworkUrl: art,
        genre: 'YouTube Podcast',
        description: pl.description,
      );
      return (show: resolvedShow, episodes: episodes);
    } finally {
      yt.close();
    }
  }

  Future<({PodcastShow show, List<PodcastEpisode> episodes})> _fetchRssXmlFeed(
    PodcastShow baseShow,
  ) async {
    final uri = Uri.tryParse(baseShow.feedUrl);
    if (uri == null) throw Exception('Invalid podcast RSS feed URL.');

    final res = await _http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 14));
    if (res.statusCode != 200) {
      throw Exception('Feed returned HTTP ${res.statusCode}.');
    }

    final xmlStr = utf8.decode(res.bodyBytes, allowMalformed: true);
    final doc = XmlDocument.parse(xmlStr);
    final channels = doc.findAllElements('channel');
    if (channels.isEmpty) throw Exception('No RSS channel found in feed.');

    final channel = channels.first;
    final feedTitle = _childText(channel, 'title');
    final feedAuthor = _childText(channel, 'itunes:author') ??
        _childText(channel, 'author') ??
        baseShow.author;
    final feedDesc = _stripHtml(
      _childText(channel, 'description') ??
          _childText(channel, 'itunes:summary') ??
          baseShow.description,
    );
    final feedArt = _extractArtwork(channel) ?? baseShow.artworkUrl;

    final resolvedShow = PodcastShow(
      id: baseShow.id.isNotEmpty ? baseShow.id : '${baseShow.feedUrl.hashCode}',
      title: baseShow.title.isNotEmpty
          ? baseShow.title
          : (feedTitle?.trim().isNotEmpty == true
              ? feedTitle!.trim()
              : 'Podcast'),
      author: feedAuthor.trim().isEmpty ? 'Podcast' : feedAuthor.trim(),
      feedUrl: baseShow.feedUrl,
      artworkUrl: feedArt,
      genre: baseShow.genre,
      description: feedDesc,
    );

    final episodes = <PodcastEpisode>[];
    final seenIds = <String>{};

    for (final item in channel.findElements('item')) {
      final enclosure = _firstChild(item, 'enclosure');
      final audioUrl = enclosure?.getAttribute('url')?.trim() ?? '';
      if (audioUrl.isEmpty) continue;

      final epTitle = _childText(item, 'title')?.trim();
      if (epTitle == null || epTitle.isEmpty) continue;

      final rawGuid = _childText(item, 'guid')?.trim();
      final epId = (rawGuid != null && rawGuid.isNotEmpty)
          ? '${resolvedShow.id}_$rawGuid'
          : '${resolvedShow.id}_${audioUrl.hashCode}';
      if (!seenIds.add(epId)) continue;

      final epDesc = _stripHtml(
        _childText(item, 'content:encoded') ??
            _childText(item, 'description') ??
            _childText(item, 'itunes:summary') ??
            '',
      );
      final epArt = _extractArtwork(item) ?? resolvedShow.artworkUrl;
      final duration = _parseDuration(_childText(item, 'itunes:duration'));
      final pubDate = _parseRssDate(_childText(item, 'pubDate'));

      episodes.add(
        PodcastEpisode(
          id: epId,
          showId: resolvedShow.id,
          showTitle: resolvedShow.title,
          author: resolvedShow.author,
          title: epTitle,
          description: epDesc,
          audioUrl: audioUrl,
          artworkUrl: epArt,
          duration: duration,
          pubDate: pubDate,
        ),
      );
      if (episodes.length >= 150) break;
    }

    return (show: resolvedShow, episodes: episodes);
  }

  /// Universal resolver: Spotify show link, Pocket Casts (pca.st), Apple Podcasts, YouTube playlist/channel, or RSS
  Future<({PodcastShow show, List<PodcastEpisode> episodes})>
      fetchShowFromAnyLink(String rawUrl) async {
    final url = rawUrl.trim();
    final lower = url.toLowerCase();

    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      final listMatch = RegExp(r'[?&]list=([a-zA-Z0-9_-]+)').firstMatch(url);
      if (listMatch != null) {
        final plId = listMatch.group(1)!;
        return fetchFeed(
          PodcastShow(
            id: 'ytpl_$plId',
            title: 'YouTube Podcast',
            author: 'YouTube',
            feedUrl: 'ytpl://$plId',
            artworkUrl: '',
            genre: 'YouTube Podcast',
          ),
          forceRefresh: true,
        );
      }
      final chMatch = RegExp(r'/channel/(UC[a-zA-Z0-9_-]+)').firstMatch(url);
      if (chMatch != null) {
        final chId = chMatch.group(1)!;
        return fetchFeed(
          PodcastShow(
            id: 'ytch_$chId',
            title: 'YouTube Channel',
            author: 'YouTube',
            feedUrl: 'ytch://$chId',
            artworkUrl: '',
            genre: 'Podcast Channel',
          ),
          forceRefresh: true,
        );
      }
    }

    if (lower.contains('podcasts.apple.com')) {
      final idMatch = RegExp(r'/id(\d+)').firstMatch(url);
      if (idMatch != null) {
        final lookupUri = Uri.https('itunes.apple.com', '/lookup', {
          'id': idMatch.group(1)!,
          'country': 'in',
        });
        final res = await _http
            .get(lookupUri, headers: _headers)
            .timeout(const Duration(seconds: 9));
        if (res.statusCode == 200) {
          final json = jsonDecode(res.body);
          final list = (json is Map ? json['results'] : null) as List?;
          if (list != null && list.isNotEmpty && list.first is Map) {
            final item = list.first as Map;
            final feedUrl = (item['feedUrl'] as String? ?? '').trim();
            if (feedUrl.isNotEmpty) {
              return fetchFeed(
                PodcastShow(
                  id: '${item['collectionId']}',
                  title: (item['collectionName'] as String? ?? '').trim(),
                  author: (item['artistName'] as String? ?? '').trim(),
                  feedUrl: feedUrl,
                  artworkUrl: (item['artworkUrl600'] as String?) ?? '',
                ),
                forceRefresh: true,
              );
            }
          }
        }
      }
    }

    if (lower.contains('spotify.com') || lower.contains('spotify.link')) {
      final oembedUri = Uri.https('open.spotify.com', '/oembed', {'url': url});
      final res = await _http
          .get(oembedUri, headers: _headers)
          .timeout(const Duration(seconds: 9));
      if (res.statusCode == 200) {
        final json =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        final showTitle =
            (json is Map ? json['title'] as String? : null)?.trim();
        if (showTitle != null && showTitle.isNotEmpty) {
          final search = await searchAll(showTitle);
          if (search.shows.isNotEmpty) {
            return fetchFeed(search.shows.first, forceRefresh: true);
          }
          if (search.episodes.isNotEmpty) {
            final art = (json['thumbnail_url'] as String?) ??
                search.episodes.first.artworkUrl;
            return (
              show: PodcastShow(
                id: 'sp_${showTitle.hashCode}',
                title: showTitle,
                author: search.episodes.first.author,
                feedUrl: 'yt://search/${Uri.encodeComponent(showTitle)}',
                artworkUrl: art,
                genre: 'Podcast',
              ),
              episodes: search.episodes,
            );
          }
          throw Exception(
            '"$showTitle" appears to be Spotify-exclusive without a public RSS or YouTube feed.',
          );
        }
      }
      throw Exception('Could not read that Spotify podcast link.');
    }

    if (lower.contains('pca.st') || lower.contains('pocketcasts.com')) {
      final uuidMatch = RegExp(
        r'([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})',
        caseSensitive: false,
      ).firstMatch(url);
      if (uuidMatch != null) {
        final uuid = uuidMatch.group(1)!;
        return fetchFeed(
          PodcastShow(
            id: 'pc_$uuid',
            title: '',
            author: '',
            feedUrl: 'pcast://$uuid',
            artworkUrl: '',
            genre: 'Pocket Casts',
          ),
          forceRefresh: true,
        );
      }

      final pageRes = await _http
          .get(Uri.parse(url), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (pageRes.statusCode == 200) {
        final bodyUuid = RegExp(
          r'([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})',
          caseSensitive: false,
        ).firstMatch(pageRes.body);
        if (bodyUuid != null) {
          final uuid = bodyUuid.group(1)!;
          return fetchFeed(
            PodcastShow(
              id: 'pc_$uuid',
              title: '',
              author: '',
              feedUrl: 'pcast://$uuid',
              artworkUrl: '',
              genre: 'Pocket Casts',
            ),
            forceRefresh: true,
          );
        }
        final ogTitle = RegExp(
          r'<meta[^>]*property="og:title"[^>]*content="([^"]+)"',
          caseSensitive: false,
        ).firstMatch(pageRes.body);
        if (ogTitle != null) {
          final search = await searchAll(ogTitle.group(1)!);
          if (search.shows.isNotEmpty) {
            return fetchFeed(search.shows.first, forceRefresh: true);
          }
        }
      }
      throw Exception('Could not resolve that Pocket Casts link.');
    }

    return fetchFeed(
      PodcastShow(
        id: 'rss_${url.hashCode}',
        title: '',
        author: '',
        feedUrl: url,
        artworkUrl: '',
        genre: 'RSS Feed',
      ),
      forceRefresh: true,
    );
  }

  XmlElement? _firstChild(XmlElement parent, String qualifiedOrLocal) {
    final target = qualifiedOrLocal.toLowerCase();
    for (final child in parent.children) {
      if (child is XmlElement) {
        if (child.name.qualified.toLowerCase() == target ||
            child.name.local.toLowerCase() == target) {
          return child;
        }
      }
    }
    return null;
  }

  String? _childText(XmlElement parent, String name) {
    final el = _firstChild(parent, name);
    final text = el?.innerText.trim();
    return (text != null && text.isNotEmpty) ? text : null;
  }

  String? _extractArtwork(XmlElement parent) {
    final itunesImg = _firstChild(parent, 'itunes:image');
    final href = itunesImg?.getAttribute('href')?.trim();
    if (href != null && href.startsWith('http')) return href;

    final imageEl = _firstChild(parent, 'image');
    if (imageEl != null) {
      final urlText = _childText(imageEl, 'url');
      if (urlText != null && urlText.startsWith('http')) return urlText;
    }
    return null;
  }

  Duration _parseDuration(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const Duration(minutes: 30);
    final cleaned = raw.trim();
    final pureSec = int.tryParse(cleaned);
    if (pureSec != null && pureSec > 0) return Duration(seconds: pureSec);
    final parts = cleaned.split(':').map((e) => int.tryParse(e.trim())).toList();
    if (parts.length == 3 &&
        parts[0] != null &&
        parts[1] != null &&
        parts[2] != null) {
      return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
    }
    if (parts.length == 2 && parts[0] != null && parts[1] != null) {
      return Duration(minutes: parts[0]!, seconds: parts[1]!);
    }
    return const Duration(minutes: 30);
  }

  DateTime? _parseRssDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final iso = DateTime.tryParse(raw.trim());
    if (iso != null) return iso;
    final match = RegExp(
      r'(\d{1,2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{4})',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return null;
    const months = {
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };
    return DateTime(
      int.tryParse(match.group(3)!) ?? 2026,
      months[match.group(2)!.toLowerCase()] ?? 1,
      int.tryParse(match.group(1)!) ?? 1,
    );
  }

  String _stripHtml(String input) {
    return input
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
