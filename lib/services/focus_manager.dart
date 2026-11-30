import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import 'audio_manager.dart';

class FocusPreset {
  final String name;
  final int focusMinutes;
  final int breakMinutes;

  const FocusPreset({
    required this.name,
    required this.focusMinutes,
    required this.breakMinutes,
  });
}

class FocusSoundscape {
  final String title;
  final String subtitle;
  final String query;

  const FocusSoundscape({
    required this.title,
    required this.subtitle,
    required this.query,
  });
}

class SonicFocusManager extends ChangeNotifier {
  static final SonicFocusManager instance = SonicFocusManager._internal();
  SonicFocusManager._internal();

  static const String _pinnedPrefsKey = 'sonic_focus_pinned_playlists_v1';
  static const String likedKey = '__liked__';
  static const String downloadsKey = '__downloads__';

  static const List<FocusPreset> presets = [
    FocusPreset(name: 'Pomodoro', focusMinutes: 25, breakMinutes: 5),
    FocusPreset(name: 'Deep Work', focusMinutes: 50, breakMinutes: 10),
    FocusPreset(name: 'Exam Sprint', focusMinutes: 90, breakMinutes: 15),
  ];

  static const List<FocusSoundscape> soundscapes = [
    FocusSoundscape(
      title: 'Lo-Fi Study Beats',
      subtitle: 'Warm mellow instrumentals',
      query: 'lofi hip hop study beats instrumental',
    ),
    FocusSoundscape(
      title: 'Rain & Brown Noise',
      subtitle: 'Blocks dorm & traffic noise',
      query: 'heavy rain brown noise study focus 1 hour',
    ),
    FocusSoundscape(
      title: '40Hz Binaural Focus',
      subtitle: 'Gamma waves for retention',
      query: '40hz gamma binaural beats deep study focus',
    ),
    FocusSoundscape(
      title: 'Soft Study Piano',
      subtitle: 'Calm acoustic concentration',
      query: 'calm instrumental study piano music',
    ),
  ];

  FocusPreset _preset = presets.first;
  bool _isBreak = false;
  bool _isRunning = false;
  bool pauseMusicOnBreak = true;
  int _remainingSeconds = 25 * 60;
  int completedSessions = 0;
  String? loadingSoundscape;
  String? activeFocusPlaylistKey;
  Timer? _timer;

  bool _initialized = false;
  final List<String> _pinnedPlaylistIds = [];

  FocusPreset get preset => _preset;
  bool get isBreak => _isBreak;
  bool get isRunning => _isRunning;
  int get remainingSeconds => _remainingSeconds;
  List<String> get pinnedPlaylistIds => List.unmodifiable(_pinnedPlaylistIds);

  int get totalPhaseSeconds =>
      (_isBreak ? _preset.breakMinutes : _preset.focusMinutes) * 60;

  double get progress {
    final total = totalPhaseSeconds;
    if (total <= 0) return 0;
    return (1.0 - (_remainingSeconds / total)).clamp(0.0, 1.0);
  }

  String get formattedTime {
    final m = (_remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_remainingSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_pinnedPrefsKey);
    if (saved != null) {
      _pinnedPlaylistIds
        ..clear()
        ..addAll(saved);
      notifyListeners();
    }
  }

  Future<void> _persistPinned() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_pinnedPrefsKey, _pinnedPlaylistIds);
  }

  bool isPinned(String key) => _pinnedPlaylistIds.contains(key);

  Future<void> pinPlaylist(String key) async {
    if (_pinnedPlaylistIds.contains(key)) return;
    _pinnedPlaylistIds.add(key);
    notifyListeners();
    await _persistPinned();
  }

  Future<void> removePinnedPlaylist(String key) async {
    if (!_pinnedPlaylistIds.remove(key)) return;
    if (activeFocusPlaylistKey == key) {
      activeFocusPlaylistKey = null;
    }
    notifyListeners();
    await _persistPinned();
  }

  Future<void> togglePinnedPlaylist(String key) async {
    if (isPinned(key)) {
      await removePinnedPlaylist(key);
    } else {
      await pinPlaylist(key);
    }
  }

  void selectPreset(FocusPreset next) {
    _timer?.cancel();
    _preset = next;
    _isBreak = false;
    _isRunning = false;
    _remainingSeconds = next.focusMinutes * 60;
    notifyListeners();
  }

  void togglePauseMusicOnBreak() {
    pauseMusicOnBreak = !pauseMusicOnBreak;
    notifyListeners();
  }

  void toggleStartPause() {
    if (_isRunning) {
      _timer?.cancel();
      _isRunning = false;
      notifyListeners();
      return;
    }

    _isRunning = true;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_remainingSeconds > 1) {
        _remainingSeconds--;
        notifyListeners();
      } else {
        _finishCurrentPhase();
      }
    });
    notifyListeners();
  }

  void _finishCurrentPhase() {
    _timer?.cancel();
    _isRunning = false;

    if (!_isBreak) {
      completedSessions++;
      _isBreak = true;
      _remainingSeconds = _preset.breakMinutes * 60;
      if (pauseMusicOnBreak && AudioManager.instance.player.playing) {
        AudioManager.instance.player.pause();
      }
    } else {
      _isBreak = false;
      _remainingSeconds = _preset.focusMinutes * 60;
    }
    notifyListeners();
  }

  void reset() {
    _timer?.cancel();
    _isRunning = false;
    _isBreak = false;
    _remainingSeconds = _preset.focusMinutes * 60;
    notifyListeners();
  }

  void skipPhase() {
    _finishCurrentPhase();
  }

  Future<bool> playSoundscape(FocusSoundscape scape) async {
    if (loadingSoundscape != null) return false;
    loadingSoundscape = scape.title;
    activeFocusPlaylistKey = null;
    notifyListeners();
    try {
      final audio = AudioManager.instance;
      final tracks = await audio.musicService.searchTracks(scape.query);
      if (tracks.isEmpty) return false;
      await audio.playTrack(tracks.first, queue: tracks);
      return true;
    } catch (_) {
      return false;
    } finally {
      loadingSoundscape = null;
      notifyListeners();
    }
  }

  Future<bool> playCustomPlaylist(
    String key,
    List<Track> tracks, {
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) return false;
    activeFocusPlaylistKey = key;
    notifyListeners();
    final audio = AudioManager.instance;
    if (shuffle) {
      await audio.playShuffled(tracks);
    } else {
      await audio.playTrack(tracks.first, queue: tracks);
    }
    return true;
  }
}
