import '../services/search_precision.dart';
import 'package:flutter/material.dart';
import '../models/podcast.dart';
import '../services/audio_manager.dart';
import '../services/podcast_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import 'podcast_deck_screen.dart';
import 'podcast_show_screen.dart';

class PodcastsScreen extends StatefulWidget {
  const PodcastsScreen({super.key});

  @override
  State<PodcastsScreen> createState() => _PodcastsScreenState();
}

class _PodcastsScreenState extends State<PodcastsScreen> {
  final PodcastManager _pod = PodcastManager.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  List<PodcastShow> _shows = [];
  List<PodcastEpisode> _episodes = [];
  bool _loading = true;
  bool _isSearching = false;
  int _resultTab = 0; // 0: Shows, 1: Episodes
  String _activeLabel = 'Trending Podcasts';

  static const List<({String label, String query, IconData icon})> _topics = [
    (label: 'Trending', query: '', icon: Icons.local_fire_department_rounded),
    (label: 'Tamil Podcasts', query: 'tamil podcast', icon: Icons.mic_rounded),
    (label: 'Tech & AI', query: 'technology artificial intelligence podcast', icon: Icons.memory_rounded),
    (label: 'Comedy & Talk', query: 'comedy talk show india podcast', icon: Icons.sentiment_very_satisfied_rounded),
    (label: 'Science', query: 'science neuroscience podcast', icon: Icons.science_rounded),
    (label: 'Business', query: 'startups finance business podcast', icon: Icons.trending_up_rounded),
    (label: 'Study & Growth', query: 'productivity study mindset podcast', icon: Icons.school_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _loadTrending();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTrending() async {
    setState(() {
      _loading = true;
      _isSearching = false;
      _episodes = [];
      _resultTab = 0;
      _activeLabel = 'Trending Podcasts';
    });
    final list = await _pod.service.fetchTrendingShows();
    if (!mounted) return;
    setState(() {
      _shows = list;
      _loading = false;
    });
  }

  Future<void> _search(String query, {String? heading}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      await _loadTrending();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _isSearching = true;
      _activeLabel = heading ?? 'Results for "$trimmed"';
    });
    final res = await _pod.service.searchAll(trimmed);
    if (!mounted) return;
    setState(() {
      _shows = res.shows;
      _episodes = res.episodes;
      _resultTab = res.shows.isEmpty && res.episodes.isNotEmpty ? 1 : 0;
      _loading = false;
    });
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${d.inMinutes} min';
  }

  Future<void> _showAddLinkDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final p = ThemeManager.instance.palette;
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(p.isRetro ? 0 : 18),
          side: BorderSide(
            color: p.isRetro ? p.accent : Colors.white.withValues(alpha: 0.14),
            width: p.isRetro ? 2 : 1,
          ),
        ),
        title: Text('Add Podcast by Link', style: p.heading(18)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Paste a Spotify show link, Pocket Casts (pca.st), Apple Podcasts, YouTube playlist, or RSS feed URL.',
              style: p.body(12, color: p.textSecondary),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              style: p.body(14),
              decoration: InputDecoration(
                hintText: 'https://open.spotify.com/show/... or pca.st/...',
                hintStyle:
                    p.body(12.5, color: p.textSecondary.withValues(alpha: 0.6)),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: p.accent, width: 2),
                ),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: p.label(12.5, color: p.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text('Open Show', style: p.label(12.5, color: Colors.black)),
          ),
        ],
      ),
    );

    if (url == null || url.trim().isEmpty || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Resolving podcast feed...'),
        duration: Duration(seconds: 2),
      ),
    );
    try {
      final bundle = await _pod.service.fetchShowFromAnyLink(url.trim());
      if (!context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PodcastShowScreen(
            show: bundle.show,
            preloadedEpisodes: bundle.episodes,
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge([_pod, audio, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final subs = _pod.subscriptions;
        final resumeList = _pod.continueListening;

        return SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                child: Row(
                  children: [
                    Text('Podcasts', style: p.heading(28)),
                    const Spacer(),
                    if (audio.isPodcastMode && audio.currentEpisode != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: Colors.black,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                p.isRetro ? 0 : 999,
                              ),
                            ),
                          ),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const PodcastDeckScreen(),
                            ),
                          ),
                          icon: const Icon(Icons.podcasts_rounded, size: 16),
                          label: Text(
                            'Deck',
                            style: p.label(11, color: Colors.black),
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.textPrimary,
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(
                          color: p.isRetro
                              ? p.border
                              : Colors.white.withValues(alpha: 0.2),
                          width: p.isRetro ? 2 : 1,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            p.isRetro ? 0 : 999,
                          ),
                        ),
                      ),
                      onPressed: () => _showAddLinkDialog(context),
                      icon: Icon(Icons.link_rounded, color: p.accent, size: 16),
                      label: Text('+ Link', style: p.label(11)),
                    ),
                  ],
                ),
              ),

              // Search Bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: p.box(
                    color: p.isVibrant ? p.card : p.surface,
                    radius: p.isRetro ? 0 : 14,
                    glass: true,
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    style: p.body(14.5, weight: FontWeight.w600),
                    cursorColor: p.accent,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (v) => _search(v),
                    decoration: InputDecoration(
                      hintText: 'SVK, WSR, Temple Monkeys, or any podcast...',
                      hintStyle: p.body(
                        13.5,
                        color: p.textSecondary.withValues(alpha: 0.7),
                      ),
                      prefixIcon: Icon(
                        Icons.podcasts_rounded,
                        color: p.accent,
                        size: 21,
                      ),
                      suffixIcon: _searchCtrl.text.isNotEmpty || _isSearching
                          ? IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                color: p.textSecondary,
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                _loadTrending();
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Topic Chips
              SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: _topics.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final topic = _topics[idx];
                    return GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        if (topic.query.isEmpty) {
                          _loadTrending();
                        } else {
                          _search(topic.query, heading: topic.label);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        decoration: p.box(
                          color: p.isVibrant ? p.card : p.surface,
                          radius: p.isRetro ? 0 : 999,
                          glass: true,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(topic.icon, color: p.accent, size: 15),
                            const SizedBox(width: 6),
                            Text(
                              topic.label,
                              style: p.body(12.5, weight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Continue Listening
              if (resumeList.isNotEmpty && !_isSearching) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                  child: Text('Continue Listening', style: p.heading(19)),
                ),
                SizedBox(
                  height: 108,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: resumeList.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, idx) {
                      final ep = resumeList[idx];
                      final progress = _pod.progressRatio(ep);
                      final saved = _pod.savedPosition(ep.id);
                      final leftMin = ((ep.duration.inSeconds - saved.inSeconds)
                                  .clamp(0, 1 << 24) /
                              60)
                          .ceil();

                      return GestureDetector(
                        onTap: () async {
                          await audio.playPodcastEpisode(
                            ep,
                            episodes: resumeList,
                          );
                          if (!context.mounted) return;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const PodcastDeckScreen(),
                            ),
                          );
                        },
                        child: Container(
                          width: 268,
                          padding: const EdgeInsets.all(10),
                          decoration: p.box(
                            color: p.isVibrant ? p.card : p.surface,
                            radius: 16,
                            glass: true,
                          ),
                          child: Row(
                            children: [
                              ArtworkImage(
                                url: ep.artworkUrl,
                                width: 84,
                                height: 84,
                                borderRadius: p.thumbRadius,
                                fallbackIcon: Icons.podcasts_rounded,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      ep.showTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.label(10, color: p.accent),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      ep.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(
                                        12.5,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '$leftMin min left',
                                      style: p.body(
                                        10.5,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        p.isRetro ? 0 : 4,
                                      ),
                                      child: LinearProgressIndicator(
                                        value: progress,
                                        minHeight: 3,
                                        backgroundColor:
                                            Colors.white.withValues(alpha: 0.14),
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                          p.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],

              // Subscribed Shows
              if (subs.isNotEmpty && !_isSearching) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                  child: Text('Your Shows (${subs.length})', style: p.heading(19)),
                ),
                SizedBox(
                  height: 158,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: subs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, idx) {
                      final show = subs[idx];
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PodcastShowScreen(show: show),
                          ),
                        ),
                        child: SizedBox(
                          width: 112,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArtworkImage(
                                url: show.artworkUrl,
                                width: 112,
                                height: 112,
                                borderRadius: p.isRetro ? 0 : 12,
                                fallbackIcon: Icons.podcasts_rounded,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                show.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(12, weight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],

              // Heading + Shows/Episodes Switcher
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                child: Text(_activeLabel, style: p.heading(19)),
              ),
              if (_isSearching && !_loading && _episodes.isNotEmpty)
                Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  padding: const EdgeInsets.all(4),
                  decoration: p.box(
                    color: p.isVibrant ? p.card : p.surface,
                    radius: p.isRetro ? 0 : 999,
                    glass: true,
                  ),
                  child: Row(
                    children: [
                      _PodSegTab(
                        label: 'Shows (${_shows.length})',
                        selected: _resultTab == 0,
                        p: p,
                        onTap: () => setState(() => _resultTab = 0),
                      ),
                      _PodSegTab(
                        label: 'Episodes (${_episodes.length})',
                        selected: _resultTab == 1,
                        p: p,
                        onTap: () => setState(() => _resultTab = 1),
                      ),
                    ],
                  ),
                ),

              if (_loading)
                Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Center(
                    child: CircularProgressIndicator(color: p.accent),
                  ),
                )
              else if (_resultTab == 1 && _episodes.isNotEmpty)
                ..._episodes.map((ep) {
                  final active = audio.currentEpisode?.id == ep.id;
                  return Container(
                    margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    decoration: p.box(
                      color: p.isVibrant ? p.card : p.surface,
                      radius: 14,
                      highlightBorder: active,
                      glass: true,
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
                      onTap: () async {
                        await audio.playPodcastEpisode(ep, episodes: _episodes);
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
                              width: 58,
                              height: 58,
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
                                  const SizedBox(height: 2),
                                  Text(
                                    ep.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(
                                      13.5,
                                      color: active ? p.accent : p.textPrimary,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatDuration(ep.duration),
                                    style: p.body(11, color: p.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: p.accent,
                                borderRadius:
                                    BorderRadius.circular(p.isRetro ? 0 : 18),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.black,
                                size: 22,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                })
              else if (_shows.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 36),
                  child: Center(
                    child: Text(
                      'No podcasts found. Try full show name or tap + Link.',
                      style: p.body(13.5, color: p.textSecondary),
                    ),
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: _shows.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    childAspectRatio: 0.76,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemBuilder: (context, index) {
                    final show = _shows[index];
                    return GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PodcastShowScreen(show: show),
                        ),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: p.box(
                          color: p.isVibrant ? p.card : p.surface,
                          radius: 16,
                          glass: true,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Center(
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: ArtworkImage(
                                    url: show.artworkUrl,
                                    borderRadius: p.isRetro ? 0 : 12,
                                    fallbackIcon: Icons.podcasts_rounded,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.body(13.5, weight: FontWeight.w800),
                            ),
                            Text(
                              '${show.author} • ${show.genre}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.body(11, color: p.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PodSegTab extends StatelessWidget {
  final String label;
  final bool selected;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const _PodSegTab({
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
            style: p.label(
              11.5,
              color: selected ? Colors.black : p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
