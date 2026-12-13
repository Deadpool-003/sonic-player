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

  static const List<String> _hardInterviewKeywords = [
    'interview', 'conversation', 'in conversation', 'exclusive chat',
    'chat with', 'talk show', 'roundtable', 'podcast', 'press meet',
    'press conference', 'audio launch', 'trailer launch', 'teaser launch',
    'success meet', 'q&a', 'rapid fire', 'funny moments', 'speech',
    'unplugged special', 'special interview', 'full interview', 'exclusive',
    'behind the scenes', 'making of', 'vlog', 'review', 'explained',
    'reaction', 'trailer', 'teaser', 'promo', 'glimpse',
    'whatsapp status', 'status video', 'ringtone', 'caller tune',
    'callertune', 'bgm edit', 'fan made', 'editz', 'karaoke',
    'piano tutorial', 'guitar lesson', 'full movie', '#shorts', 'shorts',
    'jukebox', 'nonstop', 'non-stop', '1 hour', '1hour',
    'slowed', 'reverb', '8d audio', 'sped up', 'chipmunk', 'bass boosted',
    'concert', 'live performance', 'unplugged cover', 'cover by',
  ];

  static const List<String> _videoUploadKeywords = [
    'official video', 'video song', 'full video', 'music video',
    '4k video', 'hd video', 'lyrical video', 'lyric video',
    'full video song', 'video |', '| video',
  ];

  static const List<String> _blockedArtistsExact = [
    'episode', 'podcast', 'video', 'shorts', 'interview', 'unknown',
  ];

  static const List<String> _blockedChannels = [
    'behindwoods', 'galatta', 'indiaglitz', 'ss music', 'cinema vikatan',
    'valai pechu', 'film companion', 'baradwaj rangan', 'brut',
    'mashable', 'sun tv', 'vijay television', 'zee tamil', 'kalaignar',
    'puthiya thalaimurai', 'polimer', 'news', 'talkies', 'media',
    'flick', 'status', 'ringtone', 'editz', 'edits', 'bgm', 'clips',
    'shorts', 'troll', 'memes', 'fan club', 'fanclub', 'podcast', 'episode',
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
      if (RegExp(r'\b' + lang + r'\b').hasMatch(low)) found.add(lang);
    }
    return found;
  }

  static int? _detectScriptIndex(String text) {
    for (int i = 0; i < _scriptPatterns.length; i++) {
      if (_scriptPatterns[i].hasMatch(text)) return i;
    }
    return null;
  }

  static bool isOfficialAudioArt(String thumbUrl) {
    return thumbUrl.contains('lh3.googleusercontent.com') ||
        thumbUrl.contains('music.youtube.com');
  }

  static bool isVideoUpload(Track t) {
    final titleLow = t.title.toLowerCase();
    for (final kw in _videoUploadKeywords) {
      if (titleLow.contains(kw)) return true;
    }
    return false;
  }

  static bool isBlockedChannel(String artistOrChannel, {String query = ''}) {
    final ch = artistOrChannel.toLowerCase().trim();
    final q = query.toLowerCase();
    if (_blockedArtistsExact.contains(ch)) return true;
    if (ch.startsWith('episode') || ch.startsWith('podcast')) return true;
    if (ch.contains('- topic') || ch.contains('vevo')) return false;
    for (final bad in _blockedChannels) {
      if (!q.contains(bad) && ch.contains(bad)) return true;
    }
    if (RegExp(r'_[a-z0-9]*\d{2,}$').hasMatch(ch)) return true;
    return false;
  }

  static bool isInterviewOrJunk(Track t, {String query = ''}) {
    final titleLow = t.title.toLowerCase().trim();
    final artistLow = t.artist.toLowerCase().trim();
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

    if ((titleLow.startsWith('"') || titleLow.startsWith('“')) &&
        !isOfficialAudioArt(t.thumbnailUrl)) {
      return true;
    }

    for (final bad in _hardInterviewKeywords) {
      if (!qLow.contains(bad) &&
          (titleLow.contains(bad) || artistLow.contains(bad))) {
        return true;
      }
    }

    if (RegExp(
      r'\b(talks about|opens up|reacts to|reveals|shares|breaks silence|episode\s*\d*|ep\.?\s*\d+|part\s*\d+\s*interview|unplugged)\b',
      caseSensitive: false,
    ).hasMatch(titleLow)) {
      return true;
    }
    return false;
  }

  static List<Track> filterMusicOnly(List<Track> raw, {String query = ''}) {
    if (raw.isEmpty) return const [];
    final nonJunk = raw.where((t) => !isInterviewOrJunk(t, query: query)).toList();
    if (nonJunk.isEmpty) return const [];

    final pureAudio = nonJunk.where((t) => !isVideoUpload(t)).toList();
    return pureAudio.isNotEmpty ? pureAudio : nonJunk;
  }

  static List<Track> filterArtistTracks(String artistName, List<Track> raw) {
    if (raw.isEmpty) return const [];
    final clean = filterMusicOnly(raw, query: artistName);
    if (clean.isEmpty) return const [];

    final artistNorm = normalize(artistName);
    final artistTokens = _tokens(artistName);

    final matched = <Track>[];
    for (final t in clean) {
      final combinedTokens = _tokens('${t.title} ${t.artist}');
      final hasMatch = artistTokens.isEmpty ||
          artistTokens.any(combinedTokens.contains) ||
          normalize(t.artist).contains(artistNorm) ||
          isOfficialAudioArt(t.thumbnailUrl);
      if (hasMatch) matched.add(t);
    }

    return rankSearchResults(artistName, matched.isNotEmpty ? matched : clean);
  }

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
    if (raw.isEmpty) return const [];
    final qLow = query.toLowerCase().trim();
    final qNorm = normalize(query);
    final qTokens = _tokens(query);
    final wantsVideo = qLow.contains('video');

    final scored = <(Track, double)>[];

    for (final t in raw) {
      if (isInterviewOrJunk(t, query: query)) continue;

      final titleLow = t.title.toLowerCase();
      final artistLow = t.artist.toLowerCase();
      final titleNorm = normalize(t.title);
      final combinedTokens = _tokens('$titleLow $artistLow');
      final sec = t.duration.inSeconds;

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

      if (isOfficialAudioArt(t.thumbnailUrl)) score += 75;
      if (artistLow.contains('- topic')) score += 50;
      if (titleLow.contains('official audio')) score += 30;
      if (sec >= 110 && sec <= 420) score += 12;

      if (!wantsVideo && isVideoUpload(t)) score -= 95;
      if (!qLow.contains('cover') && RegExp(r'\bcover\b').hasMatch(titleLow)) {
        score -= 55;
      }
      if (!qLow.contains('remix') && RegExp(r'\bremix\b').hasMatch(titleLow)) {
        score -= 35;
      }
      if (!qLow.contains('live') && RegExp(r'\blive\b').hasMatch(titleLow)) {
        score -= 30;
      }
      if (t.title.length > 75) score -= 14;

      scored.add((t, score));
    }

    if (scored.isEmpty) return const [];
    scored.sort((a, b) => b.$2.compareTo(a.$2));

    final hasCleanAudio = scored.any(
      (e) => !isVideoUpload(e.$1) || isOfficialAudioArt(e.$1.thumbnailUrl),
    );

    final seenKeys = <String>{};
    final deduped = <Track>[];
    for (final entry in scored) {
      final t = entry.$1;
      if (!wantsVideo &&
          hasCleanAudio &&
          isVideoUpload(t) &&
          !isOfficialAudioArt(t.thumbnailUrl)) {
        continue;
      }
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
      if (isInterviewOrJunk(cand, query: srcCombined)) continue;

      final candTitleLow = cand.title.toLowerCase();
      final candArtistLow = cand.artist.toLowerCase();
      final candCombined = '${cand.title} ${cand.artist}';
      final candLow = candCombined.toLowerCase();

      if (!srcLow.contains('dubbed') && candLow.contains('dubbed')) continue;
      final verMatch = RegExp(
        r'\b(tamil|hindi|telugu|malayalam|kannada|punjabi|bengali|english|spanish|korean|japanese)\s+(version|dub|dubbed|cover)\b',
      ).firstMatch(candTitleLow);
      if (verMatch != null) {
        final verLang = verMatch.group(1)!;
        if (!srcLangs.contains(verLang) && !srcLow.contains('version')) continue;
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
      if (isOfficialAudioArt(cand.thumbnailUrl)) score += 60;
      if (candArtistLow.contains('- topic')) score += 35;
      if (candTitleLow.contains('official audio')) score += 25;
      if (isVideoUpload(cand)) score -= 60;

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
