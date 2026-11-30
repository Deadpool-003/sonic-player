import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/podcast.dart';
import 'podcast_service.dart';

class PodcastManager extends ChangeNotifier {
  static final PodcastManager instance = PodcastManager._internal();
  PodcastManager._internal();

  static const String _subsKey = 'sonic_podcast_subs_v1';
  static const String _recentKey = 'sonic_podcast_recent_v1';
  static const String _posKey = 'sonic_podcast_positions_v1';
  static const String _doneKey = 'sonic_podcast_completed_v1';
  static const String _speedKey = 'sonic_podcast_speed_v1';
  static const String _feedKey = 'sonic_podcast_followed_feed_v1';

  final PodcastService service = PodcastService();

  final List<PodcastShow> _subscriptions = [];
  final List<PodcastEpisode> _continueListening = [];
  final List<PodcastEpisode> _followedFeed = [];
  final Map<String, int> _positionsMs = {};
  final Set<String> _completedIds = {};
  double _preferredSpeed = 1.0;
  bool _initialized = false;
  bool _isRefreshingFeed = false;
  DateTime? _lastFeedFetch;

  List<PodcastShow> get subscriptions => List.unmodifiable(_subscriptions);
  List<PodcastShow> get followedShows => subscriptions;
  List<PodcastEpisode> get continueListening =>
      List.unmodifiable(_continueListening);
  List<PodcastEpisode> get followedFeedEpisodes =>
      List.unmodifiable(_followedFeed);
  double get preferredSpeed => _preferredSpeed;
  bool get isRefreshingFeed => _isRefreshingFeed;

  bool isSubscribed(PodcastShow show) => _subscriptions.any(
        (s) =>
            s.feedUrl == show.feedUrl ||
            (show.id.isNotEmpty && s.id == show.id),
      );
  bool isFollowing(PodcastShow show) => isSubscribed(show);

  bool isCompleted(String episodeId) => _completedIds.contains(episodeId);

  Duration savedPosition(String episodeId) {
    final ms = _positionsMs[episodeId] ?? 0;
    return Duration(milliseconds: ms);
  }

  double progressRatio(PodcastEpisode ep) {
    if (_completedIds.contains(ep.id)) return 1.0;
    final posMs = _positionsMs[ep.id] ?? 0;
    final totalMs = ep.duration.inMilliseconds;
    if (posMs <= 0 || totalMs <= 0) return 0.0;
    return (posMs / totalMs).clamp(0.0, 1.0);
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();

    _preferredSpeed = prefs.getDouble(_speedKey) ?? 1.0;

    final rawSubs = prefs.getString(_subsKey);
    if (rawSubs != null) {
      try {
        final list = jsonDecode(rawSubs) as List;
        _subscriptions.clear();
        for (final item in list) {
          if (item is Map) _subscriptions.add(PodcastShow.fromJson(item));
        }
      } catch (_) {}
    }

    final rawRecent = prefs.getString(_recentKey);
    if (rawRecent != null) {
      try {
        final list = jsonDecode(rawRecent) as List;
        _continueListening.clear();
        for (final item in list) {
          if (item is Map) _continueListening.add(PodcastEpisode.fromJson(item));
        }
      } catch (_) {}
    }

    final rawFeed = prefs.getString(_feedKey);
    if (rawFeed != null) {
      try {
        final list = jsonDecode(rawFeed) as List;
        _followedFeed.clear();
        for (final item in list) {
          if (item is Map) _followedFeed.add(PodcastEpisode.fromJson(item));
        }
      } catch (_) {}
    }

    final rawPos = prefs.getString(_posKey);
    if (rawPos != null) {
      try {
        final map = jsonDecode(rawPos) as Map;
        map.forEach((k, v) {
          if (k is String && v is int) _positionsMs[k] = v;
        });
      } catch (_) {}
    }

    final rawDone = prefs.getStringList(_doneKey);
    if (rawDone != null) {
      _completedIds
        ..clear()
        ..addAll(rawDone);
    }

    notifyListeners();
  }

  Future<bool> toggleFollow(PodcastShow show) => toggleSubscribe(show);

  Future<bool> toggleSubscribe(PodcastShow show) async {
    final idx = _subscriptions.indexWhere(
      (s) =>
          s.feedUrl == show.feedUrl || (show.id.isNotEmpty && s.id == show.id),
    );
    final bool added;
    if (idx != -1) {
      _subscriptions.removeAt(idx);
      added = false;
    } else {
      _subscriptions.insert(0, show);
      added = true;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _subsKey,
      jsonEncode(_subscriptions.map((s) => s.toJson()).toList()),
    );

    if (_subscriptions.isEmpty) {
      _followedFeed.clear();
      notifyListeners();
      await prefs.remove(_feedKey);
    } else {
      refreshFollowedFeed(force: true);
    }
    return added;
  }

  /// Pulls latest episodes from every podcast you follow so they appear on Home
  Future<void> refreshFollowedFeed({bool force = false}) async {
    if (_subscriptions.isEmpty || _isRefreshingFeed) return;
    if (!force &&
        _followedFeed.isNotEmpty &&
        _lastFeedFetch != null &&
        DateTime.now().difference(_lastFeedFetch!).inMinutes < 15) {
      return;
    }

    _isRefreshingFeed = true;
    notifyListeners();

    try {
      final targets = _subscriptions.take(6).toList();
      final results = await Future.wait(
        targets.map((show) async {
          try {
            final bundle =
                await service.fetchFeed(show, forceRefresh: force);
            return bundle.episodes.take(4).toList();
          } catch (_) {
            return const <PodcastEpisode>[];
          }
        }),
      );

      final blended = <PodcastEpisode>[];
      final seen = <String>{};
      for (int slot = 0; slot < 4; slot++) {
        for (final eps in results) {
          if (slot < eps.length) {
            final ep = eps[slot];
            if (seen.add(ep.id)) blended.add(ep);
          }
          if (blended.length >= 16) break;
        }
        if (blended.length >= 16) break;
      }

      if (blended.isNotEmpty) {
        _followedFeed
          ..clear()
          ..addAll(blended);
        _lastFeedFetch = DateTime.now();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _feedKey,
          jsonEncode(_followedFeed.map((e) => e.toJson()).toList()),
        );
      }
    } finally {
      _isRefreshingFeed = false;
      notifyListeners();
    }
  }

  Future<void> setPreferredSpeed(double speed) async {
    _preferredSpeed = speed;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_speedKey, speed);
  }

  Future<void> saveEpisodeProgress(
    PodcastEpisode episode,
    Duration position,
    Duration? totalDuration,
  ) async {
    final total = (totalDuration != null && totalDuration > Duration.zero)
        ? totalDuration
        : episode.duration;
    final posMs = position.inMilliseconds;

    if (total.inMilliseconds > 0 &&
        posMs >= (total.inMilliseconds * 0.96).round()) {
      await markCompleted(episode);
      return;
    }

    _completedIds.remove(episode.id);
    _positionsMs[episode.id] = posMs;

    _continueListening.removeWhere((e) => e.id == episode.id);
    _continueListening.insert(
      0,
      PodcastEpisode(
        id: episode.id,
        showId: episode.showId,
        showTitle: episode.showTitle,
        author: episode.author,
        title: episode.title,
        description: episode.description,
        audioUrl: episode.audioUrl,
        artworkUrl: episode.artworkUrl,
        duration: total,
        pubDate: episode.pubDate,
      ),
    );
    if (_continueListening.length > 20) {
      _continueListening.removeRange(20, _continueListening.length);
    }

    notifyListeners();
    await _persistProgress();
  }

  Future<void> markCompleted(PodcastEpisode episode) async {
    _completedIds.add(episode.id);
    _positionsMs.remove(episode.id);
    _continueListening.removeWhere((e) => e.id == episode.id);
    notifyListeners();
    await _persistProgress();
  }

  Future<void> _persistProgress() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(
        _recentKey,
        jsonEncode(_continueListening.map((e) => e.toJson()).toList()),
      ),
      prefs.setString(_posKey, jsonEncode(_positionsMs)),
      prefs.setStringList(_doneKey, _completedIds.toList()),
    ]);
  }
}
