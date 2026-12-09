import 'search_precision.dart';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/track.dart';
import 'library_manager.dart';
import 'music_service.dart';

class ExternalPlaylistData {
  final String name;
  final String source;
  final List<({String title, String artist})> entries;
  final List<Track>? directTracks;

  const ExternalPlaylistData({
    required this.name,
    required this.source,
    this.entries = const [],
    this.directTracks,
  });
}

class ImportResult {
  final String playlistName;
  final int matchedCount;
  final int totalRequested;

  const ImportResult({
    required this.playlistName,
    required this.matchedCount,
    required this.totalRequested,
  });
}

class PlaylistTransferService {

  List<String> _splitCsvLine(String line) {
    final fields = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        fields.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    fields.add(buf.toString().trim());
    return fields;
  }

  List<({String title, String artist})>? _tryParseCsvPlaylist(String rawText) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.length < 2) return null;

    final header = _splitCsvLine(lines.first).map((h) => h.toLowerCase()).toList();
    final titleIdx = header.indexWhere(
      (h) => h == 'track name' || h == 'song' || h == 'title' || h == 'name',
    );
    if (titleIdx == -1) return null;

    final artistIdx = header.indexWhere(
      (h) =>
          h.contains('artist') ||
          h == 'singer' ||
          h == 'composer' ||
          h == 'creator',
    );

    final out = <({String title, String artist})>[];
    for (int i = 1; i < lines.length && out.length < 2000; i++) {
      final cols = _splitCsvLine(lines[i]);
      if (titleIdx >= cols.length) continue;
      final title = cols[titleIdx].trim();
      if (title.isEmpty) continue;
      final artist = (artistIdx != -1 && artistIdx < cols.length)
          ? cols[artistIdx].replaceAll(';', ', ').trim()
          : '';
      out.add((title: title, artist: artist));
    }
    return out.isEmpty ? null : out;
  }

  final http.Client _http = http.Client();

  static const Map<String, String> _browserHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  /// Parses public YouTube Music, YouTube, Spotify, or Apple Music playlist links
  Future<ExternalPlaylistData> fetchFromUrl(String rawUrl) async {
    final url = rawUrl.trim();
    final lower = url.toLowerCase();

    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      return _parseYouTubeUrl(url);
    }
    if (lower.contains('spotify.com')) {
      return _parseSpotifyUrl(url);
    }
    if (lower.contains('music.apple.com')) {
      return _parseAppleMusicUrl(url);
    }
    throw Exception(
      'Unsupported link. Paste a public YouTube Music, YouTube, Spotify, or Apple Music playlist URL.',
    );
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

  String _cleanTitle(String raw) {
    return raw
        .replaceAll(RegExp(r'\(Official Music Video\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'[Official Music Video]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Official Video\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'[Official Video]', caseSensitive: false), '')
        .trim();
  }

  String? _extractYouTubePlaylistId(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      final listParam = uri.queryParameters['list'];
      if (listParam != null && listParam.trim().isNotEmpty) {
        return listParam.trim();
      }
      final browseIdx = uri.pathSegments.indexOf('browse');
      if (browseIdx != -1 && browseIdx + 1 < uri.pathSegments.length) {
        final seg = uri.pathSegments[browseIdx + 1].trim();
        if (seg.isNotEmpty) return seg;
      }
    }
    final match = RegExp(r'[?&]list=([a-zA-Z0-9_-]+)').firstMatch(url);
    return match?.group(1);
  }

  String? _extractYtmPlaylistTitle(Map data) {
    final header = _asMap(data['header']);
    final editableHeader = _asMap(
      _asMap(header?['musicEditablePlaylistDetailHeaderRenderer'])?['header'],
    );
    final candidates = [
      _asMap(header?['musicResponsiveHeaderRenderer']),
      _asMap(header?['musicDetailHeaderRenderer']),
      _asMap(editableHeader?['musicResponsiveHeaderRenderer']),
      _asMap(editableHeader?['musicDetailHeaderRenderer']),
    ];

    for (final c in candidates) {
      final runs = _asList(_asMap(c?['title'])?['runs']);
      final text =
          _asMap(runs != null && runs.isNotEmpty ? runs.first : null)?['text'];
      if (text is String && text.trim().isNotEmpty) {
        return text.trim();
      }
    }

    final microTitle =
        _asMap(_asMap(data['microformat'])?['microformatDataRenderer'])?['title'];
    if (microTitle is String && microTitle.trim().isNotEmpty) {
      return microTitle
          .replaceAll(RegExp(r'\s*-\s*YouTube Music$', caseSensitive: false), '')
          .trim();
    }
    return null;
  }

  void _collectYtmPlaylistTracks(
    dynamic node,
    List<Track> out,
    Set<String> seen,
  ) {
    if (out.length >= 300) return;

    if (node is List) {
      for (final child in node) {
        if (out.length >= 300) return;
        _collectYtmPlaylistTracks(child, out, seen);
      }
      return;
    }
    if (node is! Map) return;

    final item = _asMap(node['musicResponsiveListItemRenderer']);
    if (item != null) {
      final flexCols = _asList(item['flexColumns']);
      if (flexCols == null || flexCols.isEmpty) return;

      final col0 = _asMap(
        _asMap(flexCols[0])?['musicResponsiveListItemFlexColumnRenderer'],
      );
      final col0Runs = _asList(_asMap(col0?['text'])?['runs']);
      final firstRun =
          col0Runs != null && col0Runs.isNotEmpty ? _asMap(col0Runs.first) : null;
      final rawTitle = firstRun?['text'];
      if (rawTitle is! String || rawTitle.trim().isEmpty) return;

      String? videoId = _asMap(item['playlistItemData'])?['videoId'] as String?;
      videoId ??= _asMap(
        _asMap(
          _asMap(
            _asMap(
              _asMap(item['overlay'])?['musicItemThumbnailOverlayRenderer'],
            )?['content'],
          )?['musicPlayButtonRenderer'],
        )?['playNavigationEndpoint'],
      )?['watchEndpoint']?['videoId'] as String?;
      videoId ??= _asMap(
        _asMap(firstRun?['navigationEndpoint'])?['watchEndpoint'],
      )?['videoId'] as String?;

      if (videoId == null || videoId.isEmpty || !seen.add(videoId)) return;

      String? artist;
      Duration? duration;

      if (flexCols.length > 1) {
        final col1 = _asMap(
          _asMap(flexCols[1])?['musicResponsiveListItemFlexColumnRenderer'],
        );
        final col1Runs = _asList(_asMap(col1?['text'])?['runs']) ?? [];
        for (final run in col1Runs) {
          final text = (_asMap(run)?['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•' || text == '&' || text == ',') {
            continue;
          }
          final parsed = _parseDuration(text);
          if (parsed != null) {
            duration = parsed;
            continue;
          }
          final low = text.toLowerCase();
          if (low == 'song' ||
              low == 'video' ||
              low.contains('views') ||
              low.contains('plays')) {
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

      String thumbUrl = 'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg';
      final thumbs = _asList(
        _asMap(
          _asMap(_asMap(item['thumbnail'])?['musicThumbnailRenderer'])?['thumbnail'],
        )?['thumbnails'],
      );
      if (thumbs != null && thumbs.isNotEmpty) {
        final lastUrl = _asMap(thumbs.last)?['url'];
        if (lastUrl is String && lastUrl.startsWith('http')) {
          thumbUrl = MusicService.upgradeArtworkUrl(lastUrl);
        }
      }

      out.add(
        Track(
          id: videoId,
          title: _cleanTitle(rawTitle),
          artist: (artist ?? 'YouTube Music').replaceAll(' - Topic', '').trim(),
          duration: duration ?? const Duration(minutes: 3),
          thumbnailUrl: thumbUrl,
        ),
      );
      return;
    }

    for (final value in node.values) {
      if (out.length >= 300) return;
      _collectYtmPlaylistTracks(value, out, seen);
    }
  }

  String? _findContinuationToken(dynamic node) {
    if (node is List) {
      for (final child in node) {
        final token = _findContinuationToken(child);
        if (token != null) return token;
      }
      return null;
    }
    if (node is! Map) return null;

    final nextData = _asMap(node['nextContinuationData']);
    if (nextData?['continuation'] is String) {
      return nextData!['continuation'] as String;
    }

    final contCmd = _asMap(
      _asMap(
        _asMap(node['continuationItemRenderer'])?['continuationEndpoint'],
      )?['continuationCommand'],
    );
    if (contCmd?['token'] is String) {
      return contCmd!['token'] as String;
    }

    for (final value in node.values) {
      final token = _findContinuationToken(value);
      if (token != null) return token;
    }
    return null;
  }

  Future<ExternalPlaylistData> _parseYouTubeUrl(String url) async {
    final listId = _extractYouTubePlaylistId(url);
    if (listId == null || listId.isEmpty) {
      throw Exception(
        'Could not find a YouTube playlist ID. Copy the full playlist share link (containing ?list=...).',
      );
    }

    if (listId == 'LM' || listId == 'WL' || listId == 'LL') {
      throw Exception(
        'Private playlists (Liked Music / Watch Later) require sign-in. Create an Unlisted or Public playlist in YouTube Music and share its link instead.',
      );
    }

    String playlistName = 'YouTube Music Import';
    final List<Track> directTracks = [];
    final Set<String> seen = {};

    // 1. Primary: YouTube Music InnerTube browse API (VL<playlistId>)
    try {
      final browseId = (listId.startsWith('VL') || listId.startsWith('MPRE'))
          ? listId
          : 'VL$listId';
      final browseUri = Uri.parse(
        'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false',
      );
      final headers = {
        'Content-Type': 'application/json',
        'Origin': 'https://music.youtube.com',
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
      };
      final clientCtx = {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': '1.20260101.01.00',
          'hl': 'en',
        },
      };

      final res = await _http
          .post(
            browseUri,
            headers: headers,
            body: jsonEncode({
              'context': clientCtx,
              'browseId': browseId,
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map;
        final extractedTitle = _extractYtmPlaylistTitle(data);
        if (extractedTitle != null && extractedTitle.isNotEmpty) {
          playlistName = extractedTitle;
        }
        _collectYtmPlaylistTracks(data, directTracks, seen);

        // Fetch additional pages if playlist has > 100 songs
        final Set<String> usedTokens = {};
        String? token = _findContinuationToken(data);
        int pages = 0;
        while (token != null &&
            pages < 25 &&
            directTracks.length < 2000 &&
            usedTokens.add(token)) {
          pages++;
          final nextRes = await _http
              .post(
                browseUri,
                headers: headers,
                body: jsonEncode({
                  'context': clientCtx,
                  'continuation': token,
                }),
              )
              .timeout(const Duration(seconds: 8));
          if (nextRes.statusCode != 200) break;
          final nextData = jsonDecode(nextRes.body) as Map;
          _collectYtmPlaylistTracks(nextData, directTracks, seen);
          token = _findContinuationToken(nextData);
        }
      }
    } catch (_) {}

    // 2. Automatic Fallback: youtube_explode_dart (covers standard YouTube playlists too)
    if (directTracks.isEmpty) {
      final yt = YoutubeExplode();
      try {
        final normalizedId =
            listId.startsWith('VL') ? listId.substring(2) : listId;
        final pl = await yt.playlists
            .get(normalizedId)
            .timeout(const Duration(seconds: 10));
        if (pl.title.trim().isNotEmpty) {
          playlistName = pl.title.trim();
        }
        await for (final video
            in yt.playlists.getVideos(pl.id).take(2000)) {
          final id = video.id.value;
          if (id.isNotEmpty && seen.add(id)) {
            directTracks.add(
              Track(
                id: id,
                title: _cleanTitle(video.title),
                artist: video.author.replaceAll(' - Topic', '').trim(),
                duration: video.duration ?? const Duration(minutes: 3),
                thumbnailUrl:
                    MusicService.upgradeArtworkUrl(video.thumbnails.highResUrl),
              ),
            );
          }
        }
      } catch (_) {
      } finally {
        yt.close();
      }
    }

    if (directTracks.isEmpty) {
      throw Exception(
        'Could not load tracks from that YouTube Music playlist. Make sure its privacy is set to Public or Unlisted.',
      );
    }

    return ExternalPlaylistData(
      name: playlistName,
      source: 'YouTube Music',
      directTracks: directTracks,
    );
  }

  Future<ExternalPlaylistData> _parseSpotifyUrl(String url) async {
    final match = RegExp(r'playlist/([a-zA-Z0-9]+)').firstMatch(url);
    if (match == null) {
      throw Exception('Could not find a Spotify playlist ID in that link.');
    }
    final playlistId = match.group(1)!;
    final embedUri = Uri.parse(
      'https://open.spotify.com/embed/playlist/$playlistId',
    );

    final res = await _http
        .get(embedUri, headers: _browserHeaders)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw Exception(
        'Spotify returned HTTP ${res.statusCode}. Make sure the playlist is Public.',
      );
    }

    final scriptMatch = RegExp(
      r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>',
      dotAll: true,
    ).firstMatch(res.body);
    if (scriptMatch == null) {
      throw Exception(
        'Could not read tracks from Spotify embed. Try pasting tracks in the Text List tab.',
      );
    }

    final decoded = jsonDecode(scriptMatch.group(1)!) as Map;
    final entity = (((decoded['props'] as Map?)?['pageProps'] as Map?)?['state']
            as Map?)?['data']?['entity'] as Map?;
    if (entity == null) {
      throw Exception('Playlist appears private or empty.');
    }

    final name = (entity['name'] as String?)?.trim();
    final rawList = (entity['trackList'] as List?) ?? [];
    final entries = <({String title, String artist})>[];

    for (final item in rawList.whereType()) {
      final title = (item['title'] as String? ?? '').trim();
      final artist = (item['subtitle'] as String? ?? '')
          .replaceAll('\u00A0', ' ')
          .trim();
      if (title.isNotEmpty) {
        entries.add((title: title, artist: artist));
      }
    }

    // Try paginated Spotify Web API to pull up to 2,000 tracks (bypasses 100-track embed cap)
    final paginated =
        await SearchPrecision.fetchAllSpotifyPlaylistTracks(playlistId);
    if (paginated.length > entries.length) {
      entries
        ..clear()
        ..addAll(
          paginated.map((s) => (title: s.title, artist: s.artist)),
        );
    }

    if (entries.isEmpty) {
      throw Exception('No tracks found in that Spotify playlist.');
    }

    return ExternalPlaylistData(
      name: (name != null && name.isNotEmpty) ? name : 'Spotify Import',
      source: 'Spotify',
      entries: entries,
    );
  }

  Future<ExternalPlaylistData> _parseAppleMusicUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw Exception('Invalid Apple Music link.');
    }

    final res = await _http
        .get(uri, headers: _browserHeaders)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw Exception(
        'Apple Music returned HTTP ${res.statusCode}. Make sure the playlist is Public.',
      );
    }

    String playlistName = 'Apple Music Import';
    final entries = <({String title, String artist})>[];
    final seen = <String>{};

    final ldMatches = RegExp(
      r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>',
      dotAll: true,
    ).allMatches(res.body);

    for (final m in ldMatches) {
      try {
        final obj = jsonDecode(m.group(1)!);
        if (obj is Map) {
          if (obj['name'] is String && (obj['name'] as String).isNotEmpty) {
            playlistName = (obj['name'] as String).trim();
          }
          final tracks = obj['track'];
          if (tracks is List) {
            for (final t in tracks.whereType()) {
              final title = (t['name'] as String? ?? '').trim();
              String artist = '';
              final by = t['byArtist'];
              if (by is List && by.isNotEmpty && by.first is Map) {
                artist = (by.first['name'] as String? ?? '').trim();
              } else if (by is Map) {
                artist = (by['name'] as String? ?? '').trim();
              }
              final key = '${title.toLowerCase()}\vert{}${artist.toLowerCase()}';
              if (title.isNotEmpty && seen.add(key)) {
                entries.add((title: title, artist: artist));
              }
            }
          }
        }
      } catch (_) {}
    }

    if (entries.isEmpty) {
      final serverMatch = RegExp(
        r'<script[^>]*id="serialized-server-data"[^>]*>(.*?)</script>',
        dotAll: true,
      ).firstMatch(res.body);
      if (serverMatch != null) {
        try {
          final data = jsonDecode(serverMatch.group(1)!);
          _walkAppleJson(data, entries, seen);
        } catch (_) {}
      }
    }

    if (entries.isEmpty) {
      throw Exception(
        'Could not extract tracks from that Apple Music link. Ensure the playlist is public, or paste track names in the Text List tab.',
      );
    }

    return ExternalPlaylistData(
      name: playlistName,
      source: 'Apple Music',
      entries: entries,
    );
  }

  void _walkAppleJson(
    dynamic node,
    List<({String title, String artist})> out,
    Set<String> seen,
  ) {
    if (out.length >= 120) return;
    if (node is List) {
      for (final child in node) {
        _walkAppleJson(child, out, seen);
      }
      return;
    }
    if (node is! Map) return;

    final title = node['title'];
    final artistName = node['artistName'];
    if (title is String &&
        artistName is String &&
        title.trim().isNotEmpty &&
        artistName.trim().isNotEmpty &&
        node.containsKey('duration')) {
      final key = '${title.toLowerCase()}\vert{}${artistName.toLowerCase()}';
      if (seen.add(key)) {
        out.add((title: title.trim(), artist: artistName.trim()));
      }
      return;
    }

    for (final v in node.values) {
      _walkAppleJson(v, out, seen);
    }
  }

  ExternalPlaylistData parseTextList(String name, String rawText) {
    final csvEntries = _tryParseCsvPlaylist(rawText);
    if (csvEntries != null && csvEntries.isNotEmpty) {
      return ExternalPlaylistData(
        name: name.trim().isEmpty ? 'Imported Playlist' : name.trim(),
        source: 'CSV Import',
        entries: csvEntries,
      );
    }

    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final entries = <({String title, String artist})>[];
    for (final line in lines) {
      final cleaned = line.replaceFirst(RegExp(r'^\d+[\.\)]\s*'), '');
      if (cleaned.contains(' - ')) {
        final parts = cleaned.split(' - ');
        entries.add((
          title: parts.first.trim(),
          artist: parts.sublist(1).join(' - ').trim(),
        ));
      } else if (cleaned.contains(',')) {
        final parts = cleaned.split(',');
        entries.add((
          title: parts.first.replaceAll('"', '').trim(),
          artist: parts.length > 1
              ? parts[1].replaceAll('"', '').trim()
              : '',
        ));
      } else {
        entries.add((title: cleaned, artist: ''));
      }
    }

    if (entries.isEmpty) {
      throw Exception(
        'Paste at least one song (e.g. "Blinding Lights - The Weeknd").',
      );
    }

    return ExternalPlaylistData(
      name: name.trim().isEmpty ? 'Imported Playlist' : name.trim(),
      source: 'Text List',
      entries: entries,
    );
  }

  /// Saves YouTube Music tracks directly (instant, 100% exact) or searches Spotify/Apple tracks
  Future<ImportResult> importIntoSonic(
    ExternalPlaylistData data,
    MusicService musicService, {
    required void Function(int processed, int total, String currentTitle)
        onProgress,
  }) async {
    final lib = LibraryManager.instance;
    final created = await lib.createPlaylist(data.name);

    // Direct fast-path for YouTube / YouTube Music playlists
    final direct = data.directTracks;
    if (direct != null && direct.isNotEmpty) {
      final total = direct.length;
      int added = 0;
      for (int i = 0; i < total; i++) {
        final track = direct[i];
        onProgress(i + 1, total, track.title);
        if (await lib.addTrackToPlaylist(created.id, track)) {
          added++;
        }
      }
      return ImportResult(
        playlistName: created.name,
        matchedCount: added,
        totalRequested: total,
      );
    }

    // Search-match path for Spotify, Apple Music & Text Lists
    final total = data.entries.length;
    int matched = 0;

    for (int i = 0; i < total; i++) {
      final entry = data.entries[i];
      onProgress(i + 1, total, entry.title);

      final query = entry.artist.isNotEmpty
          ? '${entry.title}${entry.artist}'
          : entry.title;
      try {
        final found = await musicService.searchTracks(query);
        if (found.isNotEmpty) {
          await lib.addTrackToPlaylist(created.id, found.first);
          matched++;
        }
      } catch (_) {}
    }

    return ImportResult(
      playlistName: created.name,
      matchedCount: matched,
      totalRequested: total,
    );
  }

  String buildBackupJson() {
    final lib = LibraryManager.instance;
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'Sonic',
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'likedTracks': lib.likedTracks.map((t) => t.toJson()).toList(),
      'playlists': lib.playlists.map((p) => p.toJson()).toList(),
    });
  }

  Future<String> saveBackupFile() async {
    final docs = await getApplicationDocumentsDirectory();
    final file = File('${docs.path}/sonic_playlist_backup.json');
    await file.writeAsString(buildBackupJson());
    return file.path;
  }

  Future<String?> readSavedBackupFile() async {
    final docs = await getApplicationDocumentsDirectory();
    final file = File('${docs.path}/sonic_playlist_backup.json');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<({int playlistsRestored, int tracksRestored})> restoreFromBackupJson(
    String rawJson,
  ) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw Exception('Invalid Sonic backup JSON.');
    }

    final lib = LibraryManager.instance;
    int tracksRestored = 0;
    int playlistsRestored = 0;

    final rawLiked = (decoded['likedTracks'] as List?) ?? [];
    for (final item in rawLiked.whereType()) {
      final track = Track.fromJson(item);
      if (track.id.isNotEmpty && !lib.isLiked(track.id)) {
        await lib.toggleLike(track);
        tracksRestored++;
      }
    }

    final rawPlaylists = (decoded['playlists'] as List?) ?? [];
    for (final item in rawPlaylists.whereType()) {
      final pl = SonicPlaylist.fromJson(item);
      if (pl.name.isEmpty) continue;
      final existing = lib.playlists
          .where((p) => p.name.toLowerCase() == pl.name.toLowerCase())
          .toList();
      final target = existing.isNotEmpty
          ? existing.first
          : await lib.createPlaylist(pl.name);
      if (existing.isEmpty) playlistsRestored++;

      for (final t in pl.tracks) {
        if (t.id.isNotEmpty) {
          final added = await lib.addTrackToPlaylist(target.id, t);
          if (added) tracksRestored++;
        }
      }
    }

    return (
      playlistsRestored: playlistsRestored,
      tracksRestored: tracksRestored,
    );
  }
}
