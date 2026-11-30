import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import 'audio_manager.dart';

class FollowManager extends ChangeNotifier {
  static final FollowManager instance = FollowManager._internal();
  FollowManager._internal();

  static const String _artistsKey = 'sonic_followed_artists_v1';
  static const String _feedKey = 'sonic_followed_feed_v1';

  final List<Artist> _followedArtists = [];
  final List<Track> _feedTracks = [];
  final Map<String, List<Track>> _artistTracksCache = {};

  bool _initialized = false;
  bool _isRefreshingFeed = false;
  DateTime? _lastFeedFetch;

  List<Artist> get followedArtists => List.unmodifiable(_followedArtists);
  List<Track> get feedTracks => List.unmodifiable(_feedTracks);
  bool get isRefreshingFeed => _isRefreshingFeed;

  String _norm(String name) => name.trim().toLowerCase();

  bool isFollowing(Artist artist) {
    final targetName = _norm(artist.name);
    return _followedArtists.any(
      (a) =>
          (artist.id.isNotEmpty && a.id == artist.id) ||
          _norm(a.name) == targetName,
    );
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    final prefs = await SharedPreferences.getInstance();
    final rawArtists = prefs.getString(_artistsKey);
    if (rawArtists != null) {
      try {
        final decoded = jsonDecode(rawArtists) as List;
        _followedArtists
          ..clear()
          ..addAll(
            decoded
                .whereType()
                .map((item) => Artist.fromJson(item))
                .where((a) => a.name.isNotEmpty),
          );
      } catch (_) {}
    }

    final rawFeed = prefs.getString(_feedKey);
    if (rawFeed != null) {
      try {
        final decoded = jsonDecode(rawFeed) as List;
        _feedTracks
          ..clear()
          ..addAll(
            decoded
                .whereType()
                .map((item) => Track.fromJson(item))
                .where((t) => t.id.isNotEmpty),
          );
      } catch (_) {}
    }

    notifyListeners();
  }

  Future<void> _persistArtists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _artistsKey,
      jsonEncode(_followedArtists.map((a) => a.toJson()).toList()),
    );
  }

  Future<void> _persistFeed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _feedKey,
      jsonEncode(_feedTracks.map((t) => t.toJson()).toList()),
    );
  }

  Future<bool> toggleFollow(Artist artist) async {
    final targetName = _norm(artist.name);
    final idx = _followedArtists.indexWhere(
      (a) =>
          (artist.id.isNotEmpty && a.id == artist.id) ||
          _norm(a.name) == targetName,
    );

    final bool nowFollowing;
    if (idx != -1) {
      _followedArtists.removeAt(idx);
      nowFollowing = false;
    } else {
      _followedArtists.insert(0, artist);
      nowFollowing = true;
    }

    notifyListeners();
    await _persistArtists();

    if (_followedArtists.isEmpty) {
      _feedTracks.clear();
      notifyListeners();
      await _persistFeed();
    } else {
      refreshFeed(force: true);
    }
    return nowFollowing;
  }

  Future<List<Track>> fetchTracksForArtist(
    Artist artist, {
    bool force = false,
  }) async {
    final cacheKey = _norm(artist.name);
    if (!force && _artistTracksCache.containsKey(cacheKey)) {
      return _artistTracksCache[cacheKey]!;
    }

    final music = AudioManager.instance.musicService;
    final raw = await music.searchTracks('${artist.name} songs');
    final lowerName = cacheKey;

    // Prefer tracks whose artist or title actually matches the followed artist
    final exact = <Track>[];
    final others = <Track>[];
    for (final t in raw) {
      if (t.artist.toLowerCase().contains(lowerName) ||
          t.title.toLowerCase().contains(lowerName)) {
        exact.add(t);
      } else {
        others.add(t);
      }
    }

    final ordered = [...exact, ...others];
    if (ordered.isNotEmpty) {
      _artistTracksCache[cacheKey] = ordered;
    }
    return ordered;
  }

  /// Refreshes the homepage showcase by interleaving top/latest tracks across followed artists
  Future<void> refreshFeed({bool force = false}) async {
    if (_followedArtists.isEmpty || _isRefreshingFeed) return;
    if (!force &&
        _feedTracks.isNotEmpty &&
        _lastFeedFetch != null &&
        DateTime.now().difference(_lastFeedFetch!).inMinutes < 15) {
      return;
    }

    _isRefreshingFeed = true;
    notifyListeners();

    try {
      final targets = _followedArtists.take(6).toList();
      final results = await Future.wait(
        targets.map((artist) async {
          try {
            return await fetchTracksForArtist(artist, force: force);
          } catch (_) {
            return const <Track>[];
          }
        }),
      );

      // Interleave tracks round-robin so every followed artist appears on Home
      final List<Track> blended = [];
      final Set<String> seenIds = {};
      for (int slot = 0; slot < 4; slot++) {
        for (final list in results) {
          if (slot < list.length) {
            final t = list[slot];
            if (seenIds.add(t.id)) {
              blended.add(t);
            }
          }
          if (blended.length >= 18) break;
        }
        if (blended.length >= 18) break;
      }

      if (blended.isNotEmpty) {
        _feedTracks
          ..clear()
          ..addAll(blended);
        _lastFeedFetch = DateTime.now();
        await _persistFeed();
      }
    } finally {
      _isRefreshingFeed = false;
      notifyListeners();
    }
  }
}
