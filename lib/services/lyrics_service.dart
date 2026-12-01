import 'dart:convert';
import 'package:http/http.dart' as http;

class LyricLine {
  final Duration timestamp;
  final String text;

  const LyricLine({required this.timestamp, required this.text});
}

class LyricsService {
  final http.Client _http = http.Client();
  final Map<String, List<LyricLine>> _cache = {};

  static const Map<String, String> _headers = {
    'User-Agent': 'SonicPlayer/3.0 (Android)',
    'Accept': 'application/json',
  };

  String _cleanTitle(String raw) {
    var s = raw
        .replaceAll(
          RegExp(
            r'[\(\[](official|lyric|lyrical|audio|video|music video|full video|full song|4k|hd|hq|visualizer|slowed|reverb|sped up|from\s+"?[^"\)\]]*"?)[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(r'\b(ft\.?|feat\.?|featuring)\b.*$', caseSensitive: false),
          '',
        );
    if (s.contains('|')) s = s.split('|').first;
    if (s.contains(' - ') && s.split(' - ').first.trim().length >= 3) {
      s = s.split(' - ').first;
    }
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _cleanArtist(String raw) {
    var s = raw
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bVEVO\b', caseSensitive: false), '')
        .replaceAll(
          RegExp(
            r'\b(Sony Music South|T-Series|Think Music India|Saregama|Aditya Music|Tips Official|Zee Music Company)\b',
            caseSensitive: false,
          ),
          '',
        );
    if (s.contains(',')) s = s.split(',').first;
    if (s.contains('&')) s = s.split('&').first;
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  Future<List<LyricLine>> fetchSyncedLyrics(
    String rawTitle,
    String rawArtist, {
    Duration? duration,
  }) async {
    final title = _cleanTitle(rawTitle);
    final artist = _cleanArtist(rawArtist);
    final durSec = duration?.inSeconds ?? 0;

    final cacheKey = '${title.toLowerCase()}|${artist.toLowerCase()}|$durSec';
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey]!;

    List<LyricLine> lines = [];

    if (title.isNotEmpty && artist.isNotEmpty) {
      try {
        final params = <String, String>{
          'track_name': title,
          'artist_name': artist,
          if (durSec > 20) 'duration': '$durSec',
        };
        final uri = Uri.https('lrclib.net', '/api/get', params);
        final res = await _http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final data =
              jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
          if (data is Map && data['syncedLyrics'] is String) {
            lines = _parseLrc(data['syncedLyrics'] as String);
          }
        }
      } catch (_) {}
    }

    if (lines.isEmpty && title.isNotEmpty) {
      final queries = <Map<String, String>>[
        if (artist.isNotEmpty) {'track_name': title, 'artist_name': artist},
        {'q': artist.isNotEmpty ? '$title $artist' : title},
        {'q': title},
      ];

      for (final params in queries) {
        try {
          final uri = Uri.https('lrclib.net', '/api/search', params);
          final res = await _http
              .get(uri, headers: _headers)
              .timeout(const Duration(seconds: 6));
          if (res.statusCode != 200) continue;

          final decoded =
              jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
          if (decoded is! List || decoded.isEmpty) continue;

          final syncedCandidates = decoded
              .whereType()
              .where(
                (m) =>
                    m['syncedLyrics'] is String &&
                    (m['syncedLyrics'] as String).trim().isNotEmpty,
              )
              .toList();
          if (syncedCandidates.isEmpty) continue;

          syncedCandidates.sort((a, b) {
            final scoreA = _scoreCandidate(a, title, artist, durSec);
            final scoreB = _scoreCandidate(b, title, artist, durSec);
            return scoreB.compareTo(scoreA);
          });

          lines = _parseLrc(syncedCandidates.first['syncedLyrics'] as String);
          if (lines.isNotEmpty) break;
        } catch (_) {}
      }
    }

    _cache[cacheKey] = lines;
    return lines;
  }

  double _scoreCandidate(
    Map item,
    String title,
    String artist,
    int targetDurSec,
  ) {
    double score = 0;
    final candTitle = (item['trackName'] as String? ?? '').toLowerCase();
    final candArtist = (item['artistName'] as String? ?? '').toLowerCase();
    final candDur = (item['duration'] as num?)?.toDouble() ?? 0;

    if (candTitle == title.toLowerCase()) {
      score += 55;
    } else if (candTitle.contains(title.toLowerCase())) {
      score += 25;
    }

    if (artist.isNotEmpty) {
      final lowArtist = artist.toLowerCase();
      if (candArtist.contains(lowArtist) || lowArtist.contains(candArtist)) {
        score += 35;
      }
    }

    if (targetDurSec > 20 && candDur > 20) {
      final diff = (candDur - targetDurSec).abs();
      if (diff <= 2) {
        score += 75;
      } else if (diff <= 5) {
        score += 45;
      } else if (diff <= 12) {
        score += 15;
      } else {
        score -= diff * 1.2;
      }
    }
    return score;
  }

  List<LyricLine> _parseLrc(String lrc) {
    final rawEntries = <LyricLine>[];
    final tagRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]');
    final metaRegex = RegExp(r'^\[(ar|ti|al|au|length|by|re|ve):.*\]$', caseSensitive: false);
    final offsetMatch = RegExp(r'\[offset:\s*([+-]?\d+)\]', caseSensitive: false).firstMatch(lrc);
    final globalOffsetMs = int.tryParse(offsetMatch?.group(1) ?? '0') ?? 0;

    for (final rawLine in lrc.split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || metaRegex.hasMatch(trimmed)) continue;

      final matches = tagRegex.allMatches(trimmed).toList();
      if (matches.isEmpty) continue;

      // Strip all timestamp tags + inline word-level <mm:ss.xx> tags so words never replicate
      final text = trimmed
          .replaceAll(tagRegex, '')
          .replaceAll(RegExp(r'<\d{1,2}:\d{2}(?:[\.:]\d{1,3})?>'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (text.isEmpty || text == '♪' || text == '...') continue;

      for (final m in matches) {
        final min = int.tryParse(m.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
        final frac = m.group(3) ?? '0';
        int ms = 0;
        if (frac.length == 1) {
          ms = (int.tryParse(frac) ?? 0) * 100;
        } else if (frac.length == 2) {
          ms = (int.tryParse(frac) ?? 0) * 10;
        } else if (frac.length >= 3) {
          ms = int.tryParse(frac.substring(0, 3)) ?? 0;
        }

        final totalMs =
            (min * 60000 + sec * 1000 + ms - globalOffsetMs).clamp(0, 1 << 30);
        rawEntries.add(
          LyricLine(
            timestamp: Duration(milliseconds: totalMs),
            text: text,
          ),
        );
      }
    }

    rawEntries.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    // Deduplicate identical timestamps or echoed duplicate lines within 1.8s
    final cleaned = <LyricLine>[];
    for (final line in rawEntries) {
      if (cleaned.isNotEmpty) {
        final prev = cleaned.last;
        final gapMs = (line.timestamp - prev.timestamp).inMilliseconds.abs();
        final sameText =
            line.text.toLowerCase() == prev.text.toLowerCase();
        if (gapMs < 200 || (sameText && gapMs < 1800)) {
          continue;
        }
      }
      cleaned.add(line);
    }

    return cleaned;
  }
}
