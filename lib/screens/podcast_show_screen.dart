import 'package:flutter/material.dart';
import '../models/podcast.dart';
import '../services/audio_manager.dart';
import '../services/podcast_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';
import 'podcast_deck_screen.dart';

class PodcastShowScreen extends StatefulWidget {
  final PodcastShow show;
  final List<PodcastEpisode>? preloadedEpisodes;

  const PodcastShowScreen({
    super.key,
    required this.show,
    this.preloadedEpisodes,
  });

  @override
  State<PodcastShowScreen> createState() => _PodcastShowScreenState();
}

class _PodcastShowScreenState extends State<PodcastShowScreen> {
  late PodcastShow _show;
  List<PodcastEpisode> _episodes = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _show = widget.show;
    if (widget.preloadedEpisodes != null) {
      _episodes = widget.preloadedEpisodes!;
      _loading = false;
    } else {
      _loadEpisodes();
    }
  }

  Future<void> _loadEpisodes({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bundle = await PodcastManager.instance.service.fetchFeed(
        _show,
        forceRefresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        _show = bundle.show;
        _episodes = bundle.episodes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${d.inMinutes} min';
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}';
  }

  Future<void> _openAndPlay(PodcastEpisode ep) async {
    await AudioManager.instance.playPodcastEpisode(ep, episodes: _episodes);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PodcastDeckScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pod = PodcastManager.instance;
    final audio = AudioManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge([pod, audio, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final subscribed = pod.isSubscribed(_show);

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: [
              IconButton(
                tooltip: 'Refresh episodes',
                icon: Icon(Icons.refresh_rounded, color: p.textSecondary),
                onPressed: _loading ? null : () => _loadEpisodes(refresh: true),
              ),
            ],
          ),
          extendBodyBehindAppBar: true,
          body: SonicThemeBackdrop(
            background: p.background,
            primaryGlow: p.dynamicSurface,
            secondaryGlow: p.dynamicSecondary,
            isVibrant: p.isVibrant,
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 18),
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 96, 20, 18),
                            child: Column(
                              children: [
                                Container(
                                  decoration: p.isRetro
                                      ? BoxDecoration(
                                          border: Border.all(
                                            color: p.accent,
                                            width: 2.5,
                                          ),
                                          boxShadow: p.pixelShadow,
                                        )
                                      : BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withValues(alpha: 0.45),
                                              blurRadius: 28,
                                              offset: const Offset(0, 12),
                                            ),
                                          ],
                                        ),
                                  child: ArtworkImage(
                                    url: _show.artworkUrl,
                                    width: 176,
                                    height: 176,
                                    borderRadius: p.isRetro ? 0 : 18,
                                    fallbackIcon: Icons.podcasts_rounded,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  _show.title,
                                  textAlign: TextAlign.center,
                                  style: p.heading(22),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_show.author} • ${_show.genre}',
                                  textAlign: TextAlign.center,
                                  style: p.body(13, color: p.textSecondary),
                                ),
                                const SizedBox(height: 16),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: subscribed
                                            ? p.surface
                                            : p.accent,
                                        foregroundColor: subscribed
                                            ? p.accent
                                            : Colors.black,
                                        side: subscribed
                                            ? BorderSide(
                                                color: p.accent,
                                                width: p.isRetro ? 2 : 1.3,
                                              )
                                            : null,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 11,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            p.isRetro ? 0 : 999,
                                          ),
                                        ),
                                      ),
                                      onPressed: () =>
                                          pod.toggleSubscribe(_show),
                                      icon: Icon(
                                        subscribed
                                            ? Icons.check_rounded
                                            : Icons.add_rounded,
                                        size: 18,
                                      ),
                                      label: Text(
                                        subscribed ? 'Following' : 'Follow',
                                        style: p.label(
                                          12.5,
                                          color: subscribed
                                              ? p.accent
                                              : Colors.black,
                                        ),
                                      ),
                                    ),
                                    if (_episodes.isNotEmpty)
                                      FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: p.accent,
                                          foregroundColor: Colors.black,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 11,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 999,
                                            ),
                                          ),
                                        ),
                                        onPressed: () =>
                                            _openAndPlay(_episodes.first),
                                        icon:
                                            const Icon(Icons.play_arrow_rounded),
                                        label: Text(
                                          'Latest Ep',
                                          style: p.label(
                                            12.5,
                                            color: Colors.black,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (_show.description.isNotEmpty) ...[
                                  const SizedBox(height: 16),
                                  Text(
                                    _show.description,
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: p.body(
                                      12.5,
                                      color: p.textSecondary,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                            child: Text(
                              'Episodes (${_episodes.length})',
                              style: p.heading(19),
                            ),
                          ),
                          if (_loading)
                            Padding(
                              padding: const EdgeInsets.only(top: 36),
                              child: Center(
                                child: CircularProgressIndicator(
                                  color: p.accent,
                                ),
                              ),
                            )
                          else if (_error != null)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'Could not load feed: $_error',
                                textAlign: TextAlign.center,
                                style: p.body(13, color: Colors.redAccent),
                              ),
                            )
                          else
                            ..._episodes.map((ep) {
                              final isCurrent =
                                  audio.currentEpisode?.id == ep.id;
                              final progress = pod.progressRatio(ep);
                              final done = pod.isCompleted(ep.id);

                              return Container(
                                margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                                decoration: p.box(
                                  color: p.surface,
                                  radius: 14,
                                  highlightBorder: isCurrent,
                                  glass: true,
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(
                                    p.isRetro ? 0 : 14,
                                  ),
                                  onTap: () => _openAndPlay(ep),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    '${_formatDate(ep.pubDate)}${ep.pubDate != null ? ' • ' : ''}${_formatDuration(ep.duration)}',
                                                    style: p.label(
                                                      10.5,
                                                      color: isCurrent
                                                          ? p.accent
                                                          : p.textSecondary,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    ep.title,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: p.body(
                                                      14,
                                                      color: isCurrent
                                                          ? p.accent
                                                          : p.textPrimary,
                                                      weight: FontWeight.w700,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Container(
                                              width: 38,
                                              height: 38,
                                              decoration: BoxDecoration(
                                                color: done
                                                    ? p.card
                                                    : p.accent,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                  p.isRetro ? 0 : 19,
                                                ),
                                              ),
                                              child: Icon(
                                                done
                                                    ? Icons.check_rounded
                                                    : Icons.play_arrow_rounded,
                                                color: done
                                                    ? p.accent
                                                    : Colors.black,
                                                size: 22,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (ep.description.isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text(
                                            ep.description,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: p.body(
                                              12,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                        if (progress > 0 && !done) ...[
                                          const SizedBox(height: 8),
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 4,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: progress,
                                              minHeight: 3,
                                              backgroundColor: Colors.white
                                                  .withValues(alpha: 0.14),
                                              valueColor:
                                                  AlwaysStoppedAnimation<Color>(
                                                p.accent,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                    const SafeArea(top: false, child: MiniPlayerBar()),
                  ],
                ),
                if (p.isRetro) const RetroScanlinesOverlay(opacity: 0.08),
              ],
            ),
          ),
        );
      },
    );
  }
}
