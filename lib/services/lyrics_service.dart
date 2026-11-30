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
    'User-Agent': 'SonicPlayer/2.0 (Android)',
    'Accept': 'application/json',
  };

  String _cleanTitle(String raw) {
    var s = raw
        .replaceAll(
          RegExp(
            r'[\(\[](official\vert{}lyric\vert{}lyrical\vert{}audio\vert{}video\vert{}music video\vert{}full video\vert{}full song\vert{}4k\vert{}hd\vert{}hq\vert{}visualizer\vert{}slowed\vert{}reverb\vert{}sped up\vert{}from\s+"?[^"\)\]]*"?)[^\)\]]*[\)\]]',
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

    final cacheKey = '${title.toLowerCase()}|${artist.toLowerCase()}\vert{}$durSec';
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey]!;

    List<LyricLine> lines = [];

    // 1. Direct LRCLIB /api/get with exact duration matching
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

    // 2. Duration-scored /api/search fallback (handles regional songs & label channels)
    if (lines.isEmpty && title.isNotEmpty) {
      final queries = [
        if (artist.isNotEmpty) {'track_name': title, 'artist_name': artist},
        {'q': artist.isNotEmpty ? '$title$artist' : title},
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

          // Score candidates: prefer closest duration match + matching artist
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
      score += 50;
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
      if (diff <= 3) {
        score += 60;
      } else if (diff <= 8) {
        score += 35;
      } else if (diff <= 20) {
        score += 10;
      } else {
        score -= diff * 0.6;
      }
    }
    return score;
  }

  List<LyricLine> _parseLrc(String lrc) {
    final lines = <LyricLine>[];
    final tagRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]');

    for (final rawLine in lrc.split(RegExp(r'\r?\n'))) {
      final matches = tagRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;

      final text = rawLine.replaceAll(tagRegex, '').trim();
      if (text.isEmpty) continue;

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

        lines.add(
          LyricLine(
            timestamp: Duration(minutes: min, seconds: sec, milliseconds: ms),
            text: text,
          ),
        );
      }
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }
}
