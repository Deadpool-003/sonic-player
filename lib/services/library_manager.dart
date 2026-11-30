import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';

class LibraryManager extends ChangeNotifier {
  static final LibraryManager instance = LibraryManager._internal();
  LibraryManager._internal();

  static const String _likesKey = 'sonic_likes_v2';
  static const String _recentKey = 'sonic_recent_v2';
  static const String _playlistsKey = 'sonic_playlists_v2';
  static const String _statsKey = 'sonic_stats_v2';
  static const String _searchesKey = 'sonic_searches_v2';

  final List<Track> _likedTracks = [];
  final List<Track> _recentlyPlayed = [];
  final List<SonicPlaylist> _playlists = [];
  final Map<String, TrackStat> _stats = {};
  final List<String> _searchHistory = [];

  List<Track> get likedTracks => List.unmodifiable(_likedTracks);
  List<Track> get recentlyPlayed => List.unmodifiable(_recentlyPlayed);
  List<SonicPlaylist> get playlists => List.unmodifiable(_playlists);
  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  int get totalPlays =>
      _stats.values.fold(0, (sum, entry) => sum + entry.playCount);

  /// Highest-affinity tracks for Heavy Rotation & Sonic DJ seeds
  List<Track> get topTracks {
    final entries = _stats.values.where((s) => s.playCount > 0).toList()
      ..sort((a, b) {
        final scoreCmp = b.affinityScore.compareTo(a.affinityScore);
        if (scoreCmp != 0) return scoreCmp;
        return b.lastPlayedAt.compareTo(a.lastPlayedAt);
      });
    return entries.take(12).map((e) => e.track).toList();
  }

  /// Most-listened artists ranked from listening history + likes
  List<String> get topArtists {
    final Map<String, double> scores = {};
    for (final stat in _stats.values) {
      final artist = stat.track.artist.trim();
      if (artist.isEmpty || artist == 'YouTube Music') continue;
      scores[artist] = (scores[artist] ?? 0) + stat.affinityScore.clamp(0, 100);
    }
    for (final liked in _likedTracks) {
      final artist = liked.artist.trim();
      if (artist.isEmpty || artist == 'YouTube Music') continue;
      scores[artist] = (scores[artist] ?? 0) + 3.0;
    }
    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ranked.take(6).map((e) => e.key).toList();
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();

    _decodeTrackList(prefs.getString(_likesKey), _likedTracks);
    _decodeTrackList(prefs.getString(_recentKey), _recentlyPlayed);

    final rawPlaylists = prefs.getString(_playlistsKey);
    if (rawPlaylists != null) {
      try {
        final List decoded = jsonDecode(rawPlaylists) as List;
        _playlists
          ..clear()
          ..addAll(
            decoded.whereType().map((m) => SonicPlaylist.fromJson(m)),
          );
      } catch (_) {}
    }

    final rawStats = prefs.getString(_statsKey);
    if (rawStats != null) {
      try {
        final List decoded = jsonDecode(rawStats) as List;
        _stats.clear();
        for (final item in decoded.whereType()) {
          final stat = TrackStat.fromJson(item);
          if (stat.track.id.isNotEmpty) {
            _stats[stat.track.id] = stat;
          }
        }
      } catch (_) {}
    }

    final savedSearches = prefs.getStringList(_searchesKey);
    if (savedSearches != null) {
      _searchHistory
        ..clear()
        ..addAll(savedSearches);
    }

    notifyListeners();
  }

  void _decodeTrackList(String? raw, List<Track> target) {
    if (raw == null) return;
    try {
      final List decoded = jsonDecode(raw) as List;
      target
        ..clear()
        ..addAll(decoded.whereType().map((m) => Track.fromJson(m)));
    } catch (_) {}
  }

  Future<void> _saveTracks(String key, List<Track> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(list.map((t) => t.toJson()).toList()));
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _playlistsKey,
      jsonEncode(_playlists.map((p) => p.toJson()).toList()),
    );
  }

  Future<void> _saveStats() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _statsKey,
      jsonEncode(_stats.values.map((s) => s.toJson()).toList()),
    );
  }

  bool isLiked(String trackId) => _likedTracks.any((t) => t.id == trackId);

  Future<void> toggleLike(Track track) async {
    final idx = _likedTracks.indexWhere((t) => t.id == track.id);
    if (idx != -1) {
      _likedTracks.removeAt(idx);
    } else {
      _likedTracks.insert(0, track);
    }
    notifyListeners();
    await _saveTracks(_likesKey, _likedTracks);
  }

  Future<void> recordPlay(Track track) async {
    _recentlyPlayed.removeWhere((t) => t.id == track.id);
    _recentlyPlayed.insert(0, track);
    if (_recentlyPlayed.length > 30) {
      _recentlyPlayed.removeRange(30, _recentlyPlayed.length);
    }

    final existing = _stats[track.id];
    if (existing != null) {
      existing.playCount++;
      existing.lastPlayedAt = DateTime.now();
    } else {
      _stats[track.id] = TrackStat(
        track: track,
        playCount: 1,
        skipCount: 0,
        lastPlayedAt: DateTime.now(),
      );
    }

    // Keep taste history bounded to most recent 150 unique tracks
    if (_stats.length > 150) {
      final ordered = _stats.values.toList()
        ..sort((a, b) => a.lastPlayedAt.compareTo(b.lastPlayedAt));
      for (final old in ordered.take(_stats.length - 150)) {
        _stats.remove(old.track.id);
      }
    }

    notifyListeners();
    await _saveTracks(_recentKey, _recentlyPlayed);
    await _saveStats();
  }

  Future<void> recordSkip(Track track) async {
    final existing = _stats[track.id];
    if (existing != null) {
      existing.skipCount++;
      notifyListeners();
      await _saveStats();
    }
  }

  Future<SonicPlaylist> createPlaylist(String name, {Track? initialTrack}) async {
    final cleanName = name.trim();
    final playlist = SonicPlaylist(
      id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
      name: cleanName.isEmpty ? 'Untitled Playlist' : cleanName,
      tracks: initialTrack != null ? [initialTrack] : [],
      createdAt: DateTime.now(),
    );
    _playlists.insert(0, playlist);
    notifyListeners();
    await _savePlaylists();
    return playlist;
  }

  Future<void> deletePlaylist(String playlistId) async {
    _playlists.removeWhere((p) => p.id == playlistId);
    notifyListeners();
    await _savePlaylists();
  }

  Future<bool> addTrackToPlaylist(String playlistId, Track track) async {
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return false;
    final pl = _playlists[idx];
    if (pl.tracks.any((t) => t.id == track.id)) return false;
    pl.tracks.add(track);
    notifyListeners();
    await _savePlaylists();
    return true;
  }

  Future<void> removeTrackFromPlaylist(String playlistId, String trackId) async {
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    _playlists[idx].tracks.removeWhere((t) => t.id == trackId);
    notifyListeners();
    await _savePlaylists();
  }

  SonicPlaylist? getPlaylistById(String playlistId) {
    for (final p in _playlists) {
      if (p.id == playlistId) return p;
    }
    return null;
  }

  Future<void> addSearchQuery(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    _searchHistory.removeWhere((q) => q.toLowerCase() == clean.toLowerCase());
    _searchHistory.insert(0, clean);
    if (_searchHistory.length > 10) {
      _searchHistory.removeRange(10, _searchHistory.length);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_searchesKey, _searchHistory);
  }

  Future<void> removeSearchQuery(String query) async {
    _searchHistory.remove(query);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_searchesKey, _searchHistory);
  }
}
