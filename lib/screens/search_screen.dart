import 'dart:async';
import 'package:flutter/material.dart';
import '../models/podcast.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/follow_manager.dart';
import '../services/library_manager.dart';
import '../services/podcast_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/sonic_sheets.dart';
import 'artist_screen.dart';
import 'podcast_deck_screen.dart';
import 'podcast_show_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final AudioManager _audio = AudioManager.instance;
  final LibraryManager _lib = LibraryManager.instance;
  final FollowManager _follow = FollowManager.instance;
  final PodcastManager _pod = PodcastManager.instance;
  final TextEditingController _searchController = TextEditingController();

  StreamSubscription<SearchResults>? _searchSub;
  Timer? _suggestDebounce;

  List<String> _suggestions = [];
  List<Artist> _artists = [];
  List<Track> _tracks = [];
  List<PodcastShow> _podcastShows = [];
  List<PodcastEpisode> _podcastEpisodes = [];
  bool _isSearching = false;
  bool _isSearchingPodcasts = false;
  bool _hasSearched = false;
  int _segment = 0; // 0: Songs, 1: Artists, 2: Podcasts

  static const List<({String label, String query, IconData icon})> _moodChips = [
    (label: 'Trending', query: 'top global hits 2026', icon: Icons.bolt_rounded),
    (label: 'Tamil & Desi', query: 'latest tamil hits', icon: Icons.music_note_rounded),
    (label: 'Late Night', query: 'late night drive rnb synth', icon: Icons.nightlight_round),
    (label: 'Hip-Hop', query: 'hip hop rap hits', icon: Icons.mic_rounded),
    (label: 'Workout', query: 'gym workout phonk hype', icon: Icons.fitness_center_rounded),
    (label: 'Lo-Fi', query: 'lofi chill beats', icon: Icons.headphones_rounded),
    (label: 'Acoustic', query: 'unplugged acoustic songs', icon: Icons.piano_rounded),
  ];

  @override
  void dispose() {
    _searchSub?.cancel();
    _suggestDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final trimmed = value.trim();
    _suggestDebounce?.cancel();

    if (trimmed.isEmpty) {
      _searchSub?.cancel();
      setState(() {
        _suggestions = [];
        _artists = [];
        _tracks = [];
        _podcastShows = [];
        _podcastEpisodes = [];
        _hasSearched = false;
        _isSearching = false;
        _isSearchingPodcasts = false;
      });
      return;
    }

    setState(() => _hasSearched = false);

    _suggestDebounce = Timer(const Duration(milliseconds: 160), () async {
      final list = await _audio.musicService.getSuggestions(trimmed);
      if (!mounted || _searchController.text.trim() != trimmed) return;
      setState(() => _suggestions = list);
    });
  }

  void _performSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    _suggestDebounce?.cancel();
    _searchSub?.cancel();
    FocusScope.of(context).unfocus();

    _searchController.text = trimmed;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: trimmed.length),
    );
    _lib.addSearchQuery(trimmed);

    final cached = _audio.musicService.getCachedSearch(trimmed);
    setState(() {
      _suggestions = [];
      _hasSearched = true;
      _segment = 0;
      _podcastShows = [];
      _podcastEpisodes = [];
      _isSearchingPodcasts = true;
      if (cached != null) {
        _artists = cached.artists;
        _tracks = cached.tracks;
        _isSearching = false;
      } else {
        _isSearching = true;
      }
    });

    // Search Podcasts in parallel with Songs & Artists
    _pod.service.searchAll(trimmed).then((podRes) {
      if (!mounted || _searchController.text.trim() != trimmed) return;
      setState(() {
        _podcastShows = podRes.shows;
        _podcastEpisodes = podRes.episodes;
        _isSearchingPodcasts = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _isSearchingPodcasts = false);
    });

    _searchSub = _audio.musicService.searchAllStream(trimmed).listen(
      (results) {
        if (!mounted) return;
        setState(() {
          _artists = results.artists;
          _tracks = results.tracks;
          _isSearching = false;
        });
      },
      onDone: () {
        if (mounted && _isSearching) {
          setState(() => _isSearching = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable:
          Listenable.merge([_audio, _lib, _follow, _pod, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final typing = _searchController.text.trim().isNotEmpty && !_hasSearched;

        return SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Text('Search', style: p.heading(28)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: p.box(
                    color: p.isVibrant ? p.card : p.surface,
                    radius: p.isRetro ? 0 : 14,
                    glass: true,
                  ),
                  child: TextField(
                    controller: _searchController,
                    style: p.body(
                      15,
                      color: p.textPrimary,
                      weight: FontWeight.w600,
                    ),
                    cursorColor: p.accent,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _performSearch,
                    onChanged: _onQueryChanged,
                    decoration: InputDecoration(
                      hintText: 'Songs, artists, podcasts (SVK, WSR...)...',
                      hintStyle: p.body(
                        14,
                        color: p.textSecondary.withValues(alpha: 0.7),
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: p.accent,
                        size: 22,
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                color: p.textSecondary,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                _onQueryChanged('');
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _isSearching && _isSearchingPodcasts
                    ? Center(
                        child: CircularProgressIndicator(color: p.accent),
                      )
                    : typing
                        ? _buildLiveSuggestions(p)
                        : !_hasSearched
                            ? _buildIdleSearch(p)
                            : _buildResults(p),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLiveSuggestions(SonicThemePalette p) {
    final currentText = _searchController.text.trim();
    final items = [
      currentText,
      ..._suggestions.where((s) => s.toLowerCase() != currentText.toLowerCase()),
    ];

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final suggestion = items[index];
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            index == 0 ? Icons.search_rounded : Icons.north_west_rounded,
            color: index == 0 ? p.accent : p.textSecondary,
            size: 20,
          ),
          title: Text(
            suggestion,
            style: p.body(
              15,
              color: index == 0 ? p.accent : p.textPrimary,
              weight: index == 0 ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          onTap: () => _performSearch(suggestion),
        );
      },
    );
  }

  Widget _buildIdleSearch(SonicThemePalette p) {
    final history = _lib.searchHistory;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        Text('Explore Moods', style: p.heading(16)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _moodChips.map((chip) {
            return GestureDetector(
              onTap: () => _performSearch(chip.query),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: p.box(
                  color: p.isVibrant ? p.card : p.surface,
                  radius: p.isRetro ? 0 : 999,
                  glass: true,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(chip.icon, color: p.accent, size: 16),
                    const SizedBox(width: 7),
                    Text(
                      chip.label,
                      style: p.body(13, weight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        if (history.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('Recent Searches', style: p.heading(16)),
          const SizedBox(height: 8),
          ...history.take(6).map((term) {
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.history_rounded,
                color: p.textSecondary,
                size: 19,
              ),
              title: Text(term, style: p.body(14.5)),
              trailing: IconButton(
                icon: Icon(
                  Icons.close_rounded,
                  color: p.textSecondary,
                  size: 17,
                ),
                onPressed: () => _lib.removeSearchQuery(term),
              ),
              onTap: () => _performSearch(term),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildResults(SonicThemePalette p) {
    final topArtist = _artists.isNotEmpty ? _artists.first : null;
    final podTotal = _podcastShows.length + _podcastEpisodes.length;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (_segment == 0 && topArtist != null)
          GestureDetector(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => ArtistScreen(artist: topArtist)),
            ),
            child: Container(
              margin: const EdgeInsets.fromLTRB(20, 2, 20, 12),
              padding: const EdgeInsets.all(12),
              decoration: p.box(
                color: p.isVibrant ? p.card : p.surface,
                radius: 16,
                glass: true,
              ),
              child: Row(
                children: [
                  ArtworkImage(
                    url: topArtist.thumbnailUrl,
                    width: 58,
                    height: 58,
                    isCircle: !p.isRetro,
                    borderRadius: 0,
                    fallbackIcon: Icons.person_rounded,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ARTIST', style: p.label(10, color: p.accent)),
                        Text(
                          topArtist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.heading(17),
                        ),
                        Text(
                          topArtist.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.body(12, color: p.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _FollowChipButton(
                    p: p,
                    following: _follow.isFollowing(topArtist),
                    onTap: () => _follow.toggleFollow(topArtist),
                  ),
                ],
              ),
            ),
          ),

        // 3-Way Segment Switcher: Songs | Artists | Podcasts
        Container(
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          padding: const EdgeInsets.all(4),
          decoration: p.box(
            color: p.isVibrant ? p.card : p.surface,
            radius: p.isRetro ? 0 : 999,
            glass: true,
          ),
          child: Row(
            children: [
              _SegmentTab(
                label: 'Songs (${_tracks.length})',
                selected: _segment == 0,
                p: p,
                onTap: () => setState(() => _segment = 0),
              ),
              _SegmentTab(
                label: 'Artists (${_artists.length})',
                selected: _segment == 1,
                p: p,
                onTap: () => setState(() => _segment = 1),
              ),
              _SegmentTab(
                label: _isSearchingPodcasts
                    ? 'Podcasts...'
                    : 'Podcasts ($podTotal)',
                selected: _segment == 2,
                p: p,
                onTap: () => setState(() => _segment = 2),
              ),
            ],
          ),
        ),

        if (_segment == 0) ...[
          if (_tracks.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text(
                  'No songs found.',
                  style: p.body(14, color: p.textSecondary),
                ),
              ),
            )
          else
            ..._tracks.map(
              (track) => SonicTrackTile(track: track, queue: _tracks),
            ),
        ] else if (_segment == 1) ...[
          if (_artists.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text(
                  'No artists found.',
                  style: p.body(14, color: p.textSecondary),
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              itemCount: _artists.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 0.78,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemBuilder: (context, index) {
                final artist = _artists[index];
                final following = _follow.isFollowing(artist);
                return GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ArtistScreen(artist: artist),
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: p.box(
                      color: p.isVibrant ? p.card : p.surface,
                      radius: 16,
                      glass: true,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ArtworkImage(
                          url: artist.thumbnailUrl,
                          width: 82,
                          height: 82,
                          isCircle: !p.isRetro,
                          borderRadius: 0,
                          fallbackIcon: Icons.person_rounded,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: p.body(13.5, weight: FontWeight.w700),
                        ),
                        Text(
                          artist.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: p.body(11, color: p.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        _FollowChipButton(
                          p: p,
                          following: following,
                          onTap: () => _follow.toggleFollow(artist),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ] else ...[
          if (_isSearchingPodcasts)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(child: CircularProgressIndicator(color: p.accent)),
            )
          else if (_podcastShows.isEmpty && _podcastEpisodes.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text(
                  'No podcasts found. Try the Podcasts tab + Link button.',
                  style: p.body(13.5, color: p.textSecondary),
                ),
              ),
            )
          else ...[
            if (_podcastShows.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text('Podcast Shows & Channels', style: p.heading(16)),
              ),
              ..._podcastShows.map((show) {
                final following = _pod.isFollowing(show);
                return Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  decoration: p.box(
                    color: p.isVibrant ? p.card : p.surface,
                    radius: 14,
                    glass: true,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PodcastShowScreen(show: show),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          ArtworkImage(
                            url: show.artworkUrl,
                            width: 56,
                            height: 56,
                            borderRadius: p.thumbRadius,
                            fallbackIcon: Icons.podcasts_rounded,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  show.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(14, weight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${show.author} • ${show.genre}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(11.5, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          _FollowChipButton(
                            p: p,
                            following: following,
                            onTap: () => _pod.toggleFollow(show),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
            if (_podcastEpisodes.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: Text('Episodes', style: p.heading(16)),
              ),
              ..._podcastEpisodes.map((ep) {
                return Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  decoration: p.box(
                    color: p.isVibrant ? p.card : p.surface,
                    radius: 14,
                    glass: true,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
                    onTap: () async {
                      await _audio.playPodcastEpisode(
                        ep,
                        episodes: _podcastEpisodes,
                      );
                      if (!context.mounted) return;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PodcastDeckScreen(),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          ArtworkImage(
                            url: ep.artworkUrl,
                            width: 52,
                            height: 52,
                            borderRadius: p.thumbRadius,
                            fallbackIcon: Icons.podcasts_rounded,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ep.showTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.label(10, color: p.accent),
                                ),
                                Text(
                                  ep.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(13.5, weight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.play_circle_fill_rounded,
                            color: p.accent,
                            size: 32,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ],
        ],
      ],
    );
  }
}

class _FollowChipButton extends StatelessWidget {
  final SonicThemePalette p;
  final bool following;
  final VoidCallback onTap;

  const _FollowChipButton({
    required this.p,
    required this.following,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: following ? Colors.transparent : p.accent,
          borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
          border: Border.all(
            color: p.accent,
            width: p.isRetro ? 1.8 : 1.2,
          ),
        ),
        child: Text(
          following ? 'Following' : 'Follow',
          style: p.label(
            10.5,
            color: following ? p.accent : Colors.black,
          ),
        ),
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  final String label;
  final bool selected;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const _SegmentTab({
    required this.label,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: p.label(
              11,
              color: selected ? Colors.black : p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
