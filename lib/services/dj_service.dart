import 'dart:math';
import '../models/track.dart';
import 'library_manager.dart';
import 'music_service.dart';

class DjSetResult {
  final String title;
  final String subtitle;
  final List<Track> tracks;

  const DjSetResult({
    required this.title,
    required this.subtitle,
    required this.tracks,
  });
}

class SonicDjService {
  final MusicService _music;
  final Random _rng = Random();
  final Set<String> _sessionPlayedIds = {};
  int _vibeCursor = 0;

  SonicDjService(this._music);

  static const List<({String title, String subtitle, String query})>
      _starterVibes = [
    (
      title: 'Fresh Hits & Rising Tracks',
      subtitle: 'Curated starter mix for your session',
      query: 'trending pop and hip hop hits 2026',
    ),
    (
      title: 'Late Night Drive',
      subtitle: 'Moody synths & smooth midnight grooves',
      query: 'late night drive synthwave rnb songs',
    ),
    (
      title: 'Desi & Indie Beats',
      subtitle: 'High-energy regional & indie crossovers',
      query: 'latest tamil hindi indie hits',
    ),
    (
      title: 'Focus & Lo-Fi Flow',
      subtitle: 'Chill instrumentals and mellow vocals',
      query: 'chill lofi vocal beats mix',
    ),
  ];

  void markPlayed(String trackId) {
    _sessionPlayedIds.add(trackId);
    if (_sessionPlayedIds.length > 60) {
      _sessionPlayedIds.remove(_sessionPlayedIds.first);
    }
  }

  /// Builds the next personalized DJ set (called on Launch DJ & Switch Vibe)
  Future<DjSetResult> buildNextSet({Track? anchorTrack}) async {
    final lib = LibraryManager.instance;
    final List<Track> personalSeeds = [];
    final Set<String> seenSeedIds = {};

    void addSeeds(List<Track> source) {
      for (final t in source) {
        if (seenSeedIds.add(t.id)) personalSeeds.add(t);
      }
    }

    if (anchorTrack != null) addSeeds([anchorTrack]);
    addSeeds(lib.topTracks);
    addSeeds(lib.likedTracks);
    addSeeds(lib.recentlyPlayed);

    final topArtists = lib.topArtists;

    // Fresh user fallback: use curated starter vibes
    if (personalSeeds.isEmpty) {
      final starter = _starterVibes[_vibeCursor % _starterVibes.length];
      _vibeCursor++;

      final res = await _music.searchAll(starter.query);
      final tracks = List<Track>.from(res.tracks)..shuffle(_rng);
      _music.prebufferTracks(tracks.take(3));

      return DjSetResult(
        title: starter.title,
        subtitle: starter.subtitle,
        tracks: tracks,
      );
    }

    // Rotate cleanly through 3 distinct set styles so Switch Vibe always feels fresh
    final mode = _vibeCursor % 3;
    final seedIndex = (_vibeCursor ~/ 2) % personalSeeds.length;
    final seed = personalSeeds[seedIndex];
    _vibeCursor++;

    // Style 0: Deep-Cut Discovery Radio around a top/liked track (~70% fresh + ~30% familiar)
    if (mode == 0 || topArtists.isEmpty) {
      final radio = await _music.getRadioTracks(
        seed.id,
        fallbackQuery: '${seed.artist} similar songs',
        limit: 16,
      );

      final fresh = radio
          .where((t) => !_sessionPlayedIds.contains(t.id))
          .toList();
      final familiar = personalSeeds
          .where((t) => t.id != seed.id && !_sessionPlayedIds.contains(t.id))
          .toList()
        ..shuffle(_rng);

      final mixed = _interleave(
        fresh.isNotEmpty ? fresh : radio,
        familiar.take(4).toList(),
      );

      if (mixed.isEmpty) {
        return DjSetResult(
          title: 'Back In Heavy Rotation',
          subtitle: 'Your most-played tracks on deck',
          tracks: personalSeeds,
        );
      }

      _music.prebufferTracks(mixed.take(3));
      return DjSetResult(
        title: 'Fresh Finds Around ${seed.artist}',
        subtitle: 'Inspired by "${seed.title}"',
        tracks: mixed,
      );
    }

    // Style 1: Artist Spotlight & Adjacent Discovery
    if (mode == 1) {
      final artistName = topArtists[_vibeCursor % topArtists.length];
      final results = await _music.searchAll('$artistName best songs mix');
      final fresh = results.tracks
          .where((t) => !_sessionPlayedIds.contains(t.id))
          .toList();
      final picks = (fresh.isNotEmpty ? fresh : results.tracks).take(14).toList()
        ..shuffle(_rng);

      _music.prebufferTracks(picks.take(3));
      return DjSetResult(
        title: '$artistName Radio',
        subtitle: 'Deep cuts & similar vibes from your rotation',
        tracks: picks,
      );
    }

    // Style 2: Discovery Pivot (different seed radio + fresh starter blend)
    final altSeed = personalSeeds[(seedIndex + 1) % personalSeeds.length];
    final radio = await _music.getRadioTracks(
      altSeed.id,
      fallbackQuery: '${altSeed.artist} chill vibe',
      limit: 16,
    );
    final picks = radio
        .where((t) => !_sessionPlayedIds.contains(t.id))
        .toList()
      ..shuffle(_rng);
    final finalList = picks.isNotEmpty ? picks : radio;
    _music.prebufferTracks(finalList.take(3));

    return DjSetResult(
      title: 'Switching Up The Vibe',
      subtitle: 'New tracks spun off "${altSeed.title}"',
      tracks: finalList,
    );
  }

  /// Interleaves ~70% fresh discoveries with ~30% familiar favorites
  List<Track> _interleave(List<Track> fresh, List<Track> familiar) {
    final List<Track> out = [];
    final Set<String> seen = {};
    int fIdx = 0;
    int famIdx = 0;

    while (fIdx < fresh.length || famIdx < familiar.length) {
      for (int i = 0; i < 2 && fIdx < fresh.length; i++) {
        final t = fresh[fIdx++];
        if (seen.add(t.id)) out.add(t);
      }
      if (famIdx < familiar.length) {
        final t = familiar[famIdx++];
        if (seen.add(t.id)) out.add(t);
      }
      if (out.length >= 18) break;
    }
    return out;
  }
}
