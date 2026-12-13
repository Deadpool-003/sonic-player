import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/track.dart';

class ImportedTrackSeed {
  final String title;
  final String artist;
  final Duration? duration;

  const ImportedTrackSeed({
    required this.title,
    required this.artist,
    this.duration,
  });
}

class SearchPrecision {
  static const List<String> _languageKeywords = [
    'tamil', 'hindi', 'telugu', 'malayalam', 'kannada',
    'punjabi', 'bengali', 'marathi', 'gujarati', 'bhojpuri',
    'urdu', 'korean', 'japanese', 'spanish', 'french', 'english',
  ];

  static const List<String> _noiseKeywords = [
    'jukebox', 'nonstop', 'non-stop', 'mashup', '1 hour', '1hour',
    'interview', 'conversation', 'in conversation', 'exclusive chat',
    'chat with', 'talk show', 'roundtable', 'podcast', 'press meet',
    'press conference', 'audio launch', 'trailer launch', 'teaser launch',
    'success meet', 'q&a', 'rapid fire', 'funny moments', 'speech',
    'trailer', 'teaser', 'promo', 'glimpse', 'making of',
    'behind the scenes', 'bts', 'vlog', 'review', 'explained',
    'reaction', 'whatsapp status', 'status video', 'ringtone',
    'caller tune', 'callertune', 'bgm edit', 'fan made', 'editz',
    'karaoke', 'piano tutorial', 'guitar lesson', 'full movie',
    '#shorts', 'shorts', 'slowed', 'reverb', '8d audio', 'sped up',
    'chipmunk', 'bass boosted', 'lofi flip', 'concert',
    'live performance', 'unplugged cover', 'cover by',
  ];

  static const List<String> _blockedChannels = [
    'behindwoods', 'galatta', 'indiaglitz', 'ss music', 'cinema vikatan',
    'valai pechu', 'film companion', 'baradwaj rangan', 'brut',
    'mashable', 'sun tv', 'vijay television', 'zee tamil', 'kalaignar',
    'puthiya thalaimurai', 'polimer', 'news', 'talkies', 'media',
    'flick', 'status', 'ringtone', 'editz', 'edits', 'bgm', 'clips',
    'shorts', 'troll', 'memes', 'fan club', 'fanclub', 'fc',
  ];

  static final List<RegExp> _scriptPatterns = [
    RegExp(r'[\u0900-\u097F]'),
    RegExp(r'[\u0B80-\u0BFF]'),
    RegExp(r'[\u0C00-\u0C7F]'),
    RegExp(r'[\u0C80-\u0CFF]'),
    RegExp(r'[\u0D00-\u0D7F]'),
    RegExp(r'[\u0980-\u09FF]'),
    RegExp(r'[\u0A00-\u0A7F]'),
    RegExp(r'[\uAC00-\uD7AF]'),
    RegExp(r'[\u3040-\u30FF]'),
    RegExp(r'[\u0600-\u06FF]'),
  ];

  static String normalize(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(
          RegExp(
            r'[\(\[](official|lyric|lyrical|audio|video|music video|full video|full song|4k|hd|hq|visualizer|video song|song)[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b(ft\.?|feat\.?|featuring)\b', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'[^a-z0-9\u0900-\u0DFF\uAC00-\uD7AF\u3040-\u30FF\s]'),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static Set<String> _tokens(String text) {
    return normalize(text).split(' ').where((w) => w.length >= 2).toSet();
  }

  static Set<String> _extractLanguages(String text) {
    final low = text.toLowerCase();
    final found = <String>{};
    for (final lang in _languageKeywords) {
      if (RegExp(r'\b' + lang + r'\b').hasMatch(low)) {
        found.add(lang);
      }
    }
    return found;
  }

  static int? _detectScriptIndex(String text) {
    for (int i = 0; i < _scriptPatterns.length; i++) {
      if (_scriptPatterns[i].hasMatch(text)) return i;
    }
    return null;
  }

  static bool isBlockedChannel(String artistOrChannel, {String query = ''}) {
    final ch = artistOrChannel.toLowerCase().trim();
    final q = query.toLowerCase();
    if (ch.contains('- topic') || ch.contains('vevo')) return false;
    for (final bad in _blockedChannels) {
      if (!q.contains(bad) && ch.contains(bad)) {
        return true;
      }
    }
    // Reject obvious fan upload handles with underscores + trailing digits (e.g., South_Flick_07)
    if (RegExp(r'_[a-z0-9]*\d{2,}$').hasMatch(ch)) return true;
    return false;
  }

  static bool isInterviewOrJunk(Track t, {String query = ''}) {
    final titleLow = t.title.toLowerCase();
    final artistLow = t.artist.toLowerCase();
    final qLow = query.toLowerCase();
    final sec = t.duration.inSeconds;

    if (sec > 0 && sec < 45 && !qLow.contains('short')) return true;
    if (sec > 540 &&
        !qLow.contains('jukebox') &&
        !qLow.contains('mix') &&
        !qLow.contains('full album')) {
      return true;
    }
    if (isBlockedChannel(artistLow, query: qLow)) return true;

    for (final bad in _noiseKeywords) {
      if (!qLow.contains(bad) &&
          (titleLow.contains(bad) || artistLow.contains(bad))) {
        return true;
      }
    }

    // Reject YouTube conversation titles like "Artist talks about...", "Episode 12", "Full Interview"
    if (RegExp(
      r'\b(talks about|opens up|reacts to|reveals|shares|breaks silence|episode\s*\d+|ep\.?\s*\d+|part\s*\d+\s*interview)\b',
      caseSensitive: false,
    ).hasMatch(titleLow)) {
      return true;
    }
    return false;
  }

  /// Strictly filters an Artist page so ONLY real songs appear (zero interviews/conversations)
  static List<Track> filterArtistTracks(String artistName, List<Track> raw) {
    if (raw.isEmpty) return raw;
    final artistNorm = normalize(artistName);
    final artistTokens = _tokens(artistName);

    final filtered = <Track>[];
    for (final t in raw) {
      if (isInterviewOrJunk(t, query: artistName)) continue;

      final combinedTokens = _tokens('${t.title} ${t.artist}');
      final artistLow = t.artist.toLowerCase();
      final isOfficialTopic = artistLow.contains('- topic') ||
          artistLow.contains('vevo') ||
          artistLow.contains('music') ||
          artistLow.contains('records') ||
          artistLow.contains('sony') ||
          artistLow.contains('t-series') ||
          artistLow.contains('think music') ||
          artistLow.contains('saregama') ||
          artistLow.contains('aditya') ||
          artistLow.contains('lahari') ||
          artistLow.contains('tips') ||
          artistLow.contains('zee') ||
          artistLow.contains('yrf') ||
          artistLow.contains('junglee');

      final hasArtistMatch = artistTokens.isEmpty ||
          artistTokens.any(combinedTokens.contains) ||
          normalize(t.artist).contains(artistNorm);

      if (!hasArtistMatch && !isOfficialTopic) continue;
      filtered.add(t);
    }

    return rankSearchResults(artistName, filtered);
  }

  /// Finds a strictly verified alternate video ID for stream fallback (never fan ringtones)
  static Track? pickOfficialAudioAlternate(
    Track original,
    List<Track> candidates,
  ) {
    final valid = candidates.where((c) {
      if (c.id == original.id) return false;
      if (isInterviewOrJunk(c, query: original.title)) return false;
      return true;
    }).toList();

    return pickBestImportMatch(
      sourceTitle: original.title,
      sourceArtist: original.artist,
      candidates: valid,
      expectedDuration: original.duration,
    );
  }

  static List<Track> rankSearchResults(String query, List<Track> raw) {
    if (raw.isEmpty) return raw;
    final qLow = query.toLowerCase().trim();
    final qNorm = normalize(query);
    final qTokens = _tokens(query);
    final allowLong = qLow.contains('jukebox') ||
        qLow.contains('mix') ||
        qLow.contains('mashup') ||
        qLow.contains('medley') ||
        qLow.contains('full album');

    final scored = <(Track, double)>[];

    for (final t in raw) {
      final titleLow = t.title.toLowerCase();
      final artistLow = t.artist.toLowerCase();
      final titleNorm = normalize(t.title);
      final combinedTokens = _tokens('$titleLow $artistLow');

      final sec = t.duration.inSeconds;
      if (sec > 0 && sec < 40 && !qLow.contains('short')) continue;
      if (!allowLong && sec > 600) continue;
      if (isInterviewOrJunk(t, query: query)) continue;

      double score = 0;
      if (titleNorm == qNorm && qNorm.isNotEmpty) {
        score += 150;
      } else if (qNorm.isNotEmpty && titleNorm.startsWith(qNorm)) {
        score += 100;
      } else if (qNorm.isNotEmpty && titleNorm.contains(qNorm)) {
        score += 70;
      }

      if (qTokens.isNotEmpty) {
        final matched = qTokens.where(combinedTokens.contains).length;
        score += (matched / qTokens.length) * 80;
        if (matched == qTokens.length) score += 45;
      }

      if (artistLow.contains('- topic') || artistLow.contains('vevo')) {
        score += 42;
      }
      if (titleLow.contains('official audio') ||
          titleLow.contains('official music video') ||
          titleLow.contains('official lyric')) {
        score += 24;
      }
      if (sec >= 110 && sec <= 420) score += 12;

      if (!qLow.contains('cover') && RegExp(r'\bcover\b').hasMatch(titleLow)) {
        score -= 45;
      }
      if (!qLow.contains('remix') && RegExp(r'\bremix\b').hasMatch(titleLow)) {
        score -= 30;
      }
      if (!qLow.contains('live') && RegExp(r'\blive\b').hasMatch(titleLow)) {
        score -= 22;
      }
      if (t.title.length > 75) score -= 12;

      scored.add((t, score));
    }

    if (scored.isEmpty) return raw;
    scored.sort((a, b) => b.$2.compareTo(a.$2));

    final seenKeys = <String>{};
    final deduped = <Track>[];
    for (final entry in scored) {
      final t = entry.$1;
      final normTitle = normalize(t.title);
      final primaryArtist = normalize(
        t.artist
            .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
            .split(RegExp(r'[,&]'))
            .first,
      );
      final key = '$normTitle|$primaryArtist';
      if (normTitle.isNotEmpty && seenKeys.contains(key)) continue;
      if (normTitle.isNotEmpty) seenKeys.add(key);
      deduped.add(t);
    }

    return deduped;
  }

  static Track? pickBestImportMatch({
    required String sourceTitle,
    required String sourceArtist,
    required List<Track> candidates,
    Duration? expectedDuration,
  }) {
    if (candidates.isEmpty) return null;

    final srcCombined = '$sourceTitle $sourceArtist';
    final srcLow = srcCombined.toLowerCase();
    final srcTitleNorm = normalize(sourceTitle);
    final srcTitleTokens = _tokens(sourceTitle);
    final srcArtistTokens = _tokens(sourceArtist);
    final srcLangs = _extractLanguages(srcCombined);
    final srcScript = _detectScriptIndex(srcCombined);

    Track? bestTrack;
    double bestScore = -1e9;

    for (final cand in candidates) {
      final candTitleLow = cand.title.toLowerCase();
      final candArtistLow = cand.artist.toLowerCase();
      final candCombined = '${cand.title} ${cand.artist}';
      final candLow = candCombined.toLowerCase();

      if (isInterviewOrJunk(cand, query: srcCombined)) continue;

      if (!srcLow.contains('dubbed') && candLow.contains('dubbed')) continue;
      final verMatch = RegExp(
        r'\b(tamil|hindi|telugu|malayalam|kannada|punjabi|bengali|english|spanish|korean|japanese)\s+(version|dub|dubbed|cover)\b',
      ).firstMatch(candTitleLow);
      if (verMatch != null) {
        final verLang = verMatch.group(1)!;
        if (!srcLangs.contains(verLang) && !srcLow.contains('version')) {
          continue;
        }
      }

      final candLangs = _extractLanguages(candTitleLow);
      if (srcLangs.isNotEmpty && candLangs.isNotEmpty) {
        if (!srcLangs.any(candLangs.contains)) continue;
      }

      final candScript = _detectScriptIndex(cand.title);
      if (srcScript != null && candScript != null && srcScript != candScript) {
        continue;
      }

      final candTitleNorm = normalize(cand.title);
      final candTitleTokens = _tokens(cand.title);
      final candAllTokens = _tokens(candCombined);

      double titleRatio = 0.0;
      if (srcTitleTokens.isNotEmpty) {
        final hits = srcTitleTokens.where(candTitleTokens.contains).length;
        titleRatio = hits / srcTitleTokens.length;
      } else if (candTitleNorm.contains(srcTitleNorm)) {
        titleRatio = 1.0;
      }

      if (titleRatio < 0.45 &&
          !candTitleNorm.contains(srcTitleNorm) &&
          !srcTitleNorm.contains(candTitleNorm)) {
        continue;
      }

      double artistRatio = 0.0;
      if (srcArtistTokens.isNotEmpty) {
        final aHits = srcArtistTokens.where(candAllTokens.contains).length;
        artistRatio = aHits / srcArtistTokens.length;
      }

      if (candLangs.isNotEmpty &&
          srcLangs.isEmpty &&
          srcArtistTokens.isNotEmpty &&
          artistRatio < 0.34) {
        continue;
      }

      final sec = cand.duration.inSeconds;
      double score = titleRatio * 100 + artistRatio * 65;
      if (candTitleNorm == srcTitleNorm) score += 50;
      if (candArtistLow.contains('- topic') || candArtistLow.contains('vevo')) {
        score += 28;
      }
      if (candTitleLow.contains('official audio')) score += 20;

      if (expectedDuration != null &&
          expectedDuration.inSeconds > 30 &&
          sec > 30) {
        final diff = (sec - expectedDuration.inSeconds).abs();
        if (diff <= 5) {
          score += 35;
        } else if (diff <= 15) {
          score += 15;
        } else if (diff > 45) {
          score -= 35;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        bestTrack = cand;
      }
    }

    if (bestTrack == null || bestScore < 55) return null;
    return bestTrack;
  }

  /// Attempts Spotify paginated API if token available; note Spotify restricts anonymous
  /// web tokens in 2026 so playlists >100 songs should use the CSV File Import button.
  static Future<List<ImportedTrackSeed>> fetchAllSpotifyPlaylistTracks(
    String playlistUrlOrId,
  ) async {
    final idMatch = RegExp(r'playlist/([a-zA-Z0-9]+)').firstMatch(playlistUrlOrId);
    final playlistId = idMatch != null ? idMatch.group(1)! : playlistUrlOrId.trim();
    if (playlistId.isEmpty) return const [];

    final client = http.Client();
    final all = <ImportedTrackSeed>[];
    try {
      String? token;
      final pageRes = await client.get(
        Uri.parse('https://open.spotify.com/playlist/$playlistId'),
        headers: const {
          'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36',
        },
      ).timeout(const Duration(seconds: 8));
      if (pageRes.statusCode == 200) {
        final m = RegExp(r'"accessToken"\s*:\s*"([^"]+)"').firstMatch(pageRes.body);
        token = m?.group(1);
      }
      if (token == null || token.isEmpty) return all;

      int offset = 0;
      const int pageSize = 100;
      while (offset < 2000) {
        final uri = Uri.parse(
          'https://api.spotify.com/v1/playlists/$playlistId/tracks?limit=$pageSize&offset=$offset&fields=items(track(name,duration_ms,artists(name))),next',
        );
        final res = await client.get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        ).timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) break;

        final data = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        if (data is! Map) break;
        final items = (data['items'] as List?) ?? const [];
        if (items.isEmpty) break;

        for (final item in items) {
          if (item is! Map) continue;
          final tr = item['track'];
          if (tr is! Map) continue;
          final name = (tr['name'] as String? ?? '').trim();
          if (name.isEmpty) continue;
          final artists = (tr['artists'] as List?)
                  ?.whereType()
                  .map((a) => (a['name'] as String? ?? '').trim())
                  .where((a) => a.isNotEmpty)
                  .join(', ') ??
              '';
          final durMs = tr['duration_ms'] as int?;
          all.add(
            ImportedTrackSeed(
              title: name,
              artist: artists,
              duration: durMs != null ? Duration(milliseconds: durMs) : null,
            ),
          );
        }

        if (data['next'] == null) break;
        offset += pageSize;
      }
    } catch (_) {
    } finally {
      client.close();
    }
    return all;
  }
}
