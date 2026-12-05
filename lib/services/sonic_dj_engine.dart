import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import 'library_manager.dart';
import 'search_precision.dart';

class DjMoodProfile {
  final String id;
  final String title;
  final String subtitle;
  final List<String> seedQueries;

  const DjMoodProfile({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.seedQueries,
  });
}

class SonicDjEngine extends ChangeNotifier {
  static final SonicDjEngine instance = SonicDjEngine._internal();
  SonicDjEngine._internal();

  static const String _affinityKey = 'sonic_dj_artist_affinity_v3';
  static const String _recentIdsKey = 'sonic_dj_recent_ids_v3';
  static const String _moodKey = 'sonic_dj_active_mood_v3';
  static const String _tasteTagsKey = 'sonic_user_taste_tags_v31';

  static const List<DjMoodProfile> moods = [
    DjMoodProfile(
      id: 'personal',
      title: 'My Taste Mix',
      subtitle: 'Adapts live to your likes, languages, listens & skips',
      seedQueries: ['top melodic hits official audio', 'trending official audio'],
    ),
    DjMoodProfile(
      id: 'gaming',
      title: 'Gaming & Hype',
      subtitle: 'High-BPM bass, phonk, electronic & clutch energy',
      seedQueries: [
        'drift phonk gaming hype official audio',
        'high energy electronic bass gaming music',
        'hype rap trap workout official audio',
      ],
    ),
    DjMoodProfile(
      id: 'chill',
      title: 'Late Night Chill',
      subtitle: 'Smooth R&B, atmospheric synth & mellow melodies',
      seedQueries: [
        'late night chill rnb vibes official audio',
        'mellow acoustic indie chill official audio',
        'smooth midnight lo-fi synth chill',
      ],
    ),
    DjMoodProfile(
      id: 'focus',
      title: 'Deep Focus Flow',
      subtitle: 'Clean rhythmic instrumentals & study grooves',
      seedQueries: [
        'deep focus instrumental beats',
        'ambient electronic study flow music',
        'chillhop instrumental groove',
      ],
    ),
    DjMoodProfile(
      id: 'drive',
      title: 'Golden Hour Drive',
      subtitle: 'Feel-good anthems & crisp cruising tracks',
      seedQueries: [
        'night drive synth pop melodic hits',
        'feel good road trip anthems official audio',
      ],
    ),
    DjMoodProfile(
      id: 'discovery',
      title: 'Fresh Discovery',
      subtitle: 'New artists & underrated gems outside your loop',
      seedQueries: [
        'underrated indie pop gems official audio',
        'new rising artists melodic hits 2026',
      ],
    ),
  ];

  final Map<String, double> _artistAffinity = {};
  final List<String> _recentTrackIds = [];
  final List<String> _tasteTags = [];
  String _activeMoodId = 'personal';
  String _currentReason = 'Tuned to your live listening taste';
  bool _initialized = false;

  String get activeMoodId => _activeMoodId;
  String get currentReason => _currentReason;
  List<String> get tasteTags => List.unmodifiable(_tasteTags);

  DjMoodProfile get activeMood => moods.firstWhere(
        (m) => m.id == _activeMoodId,
        orElse: () => moods.first,
      );

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    _activeMoodId = prefs.getString(_moodKey) ?? 'personal';
    final savedTags = prefs.getStringList(_tasteTagsKey);
    if (savedTags != null) {
      _tasteTags
        ..clear()
        ..addAll(savedTags);
    }
    final rawAff = prefs.getString(_affinityKey);
    if (rawAff != null) {
      try {
        final decoded = jsonDecode(rawAff);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v is num) _artistAffinity['$k'] = v.toDouble();
          });
        }
      } catch (_) {}
    }
    final recent = prefs.getStringList(_recentIdsKey);
    if (recent != null) {
      _recentTrackIds
        ..clear()
        ..addAll(recent.take(60));
    }
    notifyListeners();
  }

  Future<void> setTasteTags(List<String> tags) async {
    await init();
    _tasteTags
      ..clear()
      ..addAll(tags.map((e) => e.trim()).where((e) => e.isNotEmpty));
    if (_tasteTags.isNotEmpty) {
      _currentReason = 'Tuned for ${_tasteTags.take(3).join(' • ')}';
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_tasteTagsKey, _tasteTags);
  }

  String _cleanArtistKey(String raw) {
    return raw
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bVEVO\b', caseSensitive: false), '')
        .split(RegExp(r'[,&]'))
        .first
        .trim()
        .toLowerCase();
  }

  Future<void> setMood(String moodId) async {
    _activeMoodId = moodId;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_moodKey, moodId);
  }

  Future<void> recordSignal({
    required Track track,
    required double delta,
    String? reasonHint,
  }) async {
    await init();
    final key = _cleanArtistKey(track.artist);
    if (key.isNotEmpty) {
      _artistAffinity[key] =
          ((_artistAffinity[key] ?? 0.0) + delta).clamp(-6.0, 15.0);
    }
    _recentTrackIds.remove(track.id);
    _recentTrackIds.insert(0, track.id);
    if (_recentTrackIds.length > 60) {
      _recentTrackIds.removeRange(60, _recentTrackIds.length);
    }
    if (reasonHint != null) {
      _currentReason = reasonHint;
    }
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(_affinityKey, jsonEncode(_artistAffinity)),
      prefs.setStringList(_recentIdsKey, _recentTrackIds),
    ]);
  }

  List<String> _topPersonalArtists({int maxCount = 4}) {
    final combined = <String, double>{..._artistAffinity};
    for (final liked in LibraryManager.instance.likedTracks) {
      final k = _cleanArtistKey(liked.artist);
      if (k.isNotEmpty) {
        combined[k] = (combined[k] ?? 0.0) + 2.5;
      }
    }
    final entries = combined.entries.where((e) => e.value > 0.2).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(maxCount).map((e) => e.key).toList();
  }

  String _timeOfDayCue() {
    final h = DateTime.now().hour;
    if (h >= 5 && h < 11) return 'fresh morning';
    if (h >= 11 && h < 17) return 'melodic groove';
    if (h >= 17 && h < 22) return 'evening drive';
    return 'late night chill';
  }

  Future<({List<Track> tracks, String vibeLabel, String reason})>
      buildPersonalizedQueue({
    required Future<List<Track>> Function(String query) searchFn,
    Track? seedTrack,
    String? moodOverride,
  }) async {
    await init();
    final rng = Random();
    final mood = moodOverride != null
        ? moods.firstWhere((m) => m.id == moodOverride, orElse: () => activeMood)
        : activeMood;

    final topArtists = _topPersonalArtists(maxCount: 5);
    final seedArtist = seedTrack != null ? _cleanArtistKey(seedTrack.artist) : '';
    final timeCue = _timeOfDayCue();
    final shuffledTags = List<String>.from(_tasteTags)..shuffle(rng);

    final queries = <String>[];

    if (mood.id == 'personal') {
      if (seedTrack != null && seedArtist.isNotEmpty) {
        queries.add('$seedArtist ${seedTrack.title} similar songs official audio');
        queries.add('$seedArtist best hits official audio');
      }
      for (final artist in topArtists.take(2)) {
        if (artist != seedArtist) {
          queries.add('$artist $timeCue hits official audio');
        }
      }
      for (final tag in shuffledTags.take(2)) {
        queries.add('$tag $timeCue hit songs official audio');
      }
      if (queries.length < 3) {
        queries.add('$timeCue melodic hits official audio');
      }
    } else if (mood.id == 'discovery') {
      if (seedArtist.isNotEmpty) {
        queries.add('artists like $seedArtist underrated songs official audio');
      }
      if (shuffledTags.isNotEmpty) {
        queries.add('${shuffledTags.first} underrated indie gems official audio');
      }
      queries.addAll(mood.seedQueries.take(2));
    } else {
      queries.addAll(mood.seedQueries.take(2));
      if (shuffledTags.isNotEmpty) {
        queries.add('${shuffledTags.first} ${mood.title} songs official audio');
      } else if (topArtists.isNotEmpty) {
        final pick = topArtists[rng.nextInt(topArtists.length)];
        queries.add('$pick ${mood.title} songs official audio');
      }
    }

    final batches = await Future.wait(
      queries.take(4).map((q) async {
        try {
          final raw = await searchFn(q);
          return SearchPrecision.rankSearchResults(q, raw);
        } catch (_) {
          return const <Track>[];
        }
      }),
    );

    final recentSet = _recentTrackIds.toSet();
    if (seedTrack != null) recentSet.add(seedTrack.id);

    final pool = <String, Track>{};
    for (final batch in batches) {
      for (final t in batch) {
        if (recentSet.contains(t.id)) continue;
        pool[t.id] = t;
      }
    }

    final scored = pool.values.map((t) {
      final artistKey = _cleanArtistKey(t.artist);
      double score = 10.0 + rng.nextDouble() * 4.0;
      final aff = _artistAffinity[artistKey] ?? 0.0;

      if (mood.id == 'discovery') {
        score += aff < 0 ? aff * 3.0 : (aff == 0 ? 12.0 : 2.0);
      } else {
        score += aff * 2.4;
      }

      if (LibraryManager.instance.isLiked(t.id)) {
        score += mood.id == 'discovery' ? -6.0 : 5.0;
      }
      if (seedArtist.isNotEmpty && artistKey == seedArtist) {
        score += 4.0;
      }
      return (t, score);
    }).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));

    final artistCounts = <String, int>{};
    final curated = <Track>[];
    String lastArtist = seedArtist;

    for (final item in scored) {
      final t = item.$1;
      final aKey = _cleanArtistKey(t.artist);
      final count = artistCounts[aKey] ?? 0;
      if (count >= 2) continue;
      if (aKey.isNotEmpty && aKey == lastArtist && scored.length > 8) continue;

      curated.add(t);
      artistCounts[aKey] = count + 1;
      lastArtist = aKey;
      if (curated.length >= 16) break;
    }

    if (curated.length < 8) {
      for (final item in scored) {
        if (!curated.any((c) => c.id == item.$1.id)) {
          curated.add(item.$1);
          if (curated.length >= 14) break;
        }
      }
    }

    final tagSummary =
        _tasteTags.isNotEmpty ? _tasteTags.take(2).join(' & ') : timeCue;
    final reason = mood.id == 'personal'
        ? (seedTrack != null
            ? 'Blended from "${seedTrack.title}" & your taste'
            : 'Personal mix tuned for $tagSummary')
        : '${mood.title} • Curated for $tagSummary';

    _currentReason = reason;
    notifyListeners();

    return (tracks: curated, vibeLabel: mood.title, reason: reason);
  }
}
