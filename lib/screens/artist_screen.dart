import 'dart:async';
import '../services/artist_catalog_service.dart';
import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/follow_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';

class ArtistScreen extends StatefulWidget {
  final Artist artist;

  const ArtistScreen({super.key, required this.artist});

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  List<Track> _tracks = [];
  bool _loading = true;
  StreamSubscription<List<Track>>? _catalogSub;

  @override
  void initState() {
    super.initState();
    _loadArtistTracks();
  }

  @override
  void dispose() {
    _catalogSub?.cancel();
    super.dispose();
  }

  Future<void> _loadArtistTracks() async {
    _catalogSub?.cancel();
    bool receivedAny = false;
    _catalogSub = ArtistCatalogService.streamFullDiscography(
      widget.artist.name,
      channelIdHint: widget.artist.id,
    ).listen(
      (batch) {
        if (!mounted || batch.isEmpty) return;
        receivedAny = true;
        setState(() {
          _tracks = batch;
          _loading = false;
        });
      },
      onError: (_) async {
        if (!mounted) return;
        if (!receivedAny) {
          try {
            final fallback = await FollowManager.instance
                .fetchTracksForArtist(widget.artist);
            if (!mounted) return;
            setState(() {
              _tracks = fallback;
              _loading = false;
            });
          } catch (_) {
            if (mounted) setState(() => _loading = false);
          }
        }
      },
      onDone: () async {
        if (!mounted) return;
        if (!receivedAny) {
          try {
            final fallback = await FollowManager.instance
                .fetchTracksForArtist(widget.artist);
            if (!mounted) return;
            setState(() {
              _tracks = fallback;
              _loading = false;
            });
          } catch (_) {
            if (mounted) setState(() => _loading = false);
          }
        } else if (_loading) {
          setState(() => _loading = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;
    final follow = FollowManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge([audio, follow, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final isFollowing = follow.isFollowing(widget.artist);

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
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
                            padding: const EdgeInsets.fromLTRB(20, 96, 20, 20),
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
                                          shape: BoxShape.circle,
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
                                    url: widget.artist.thumbnailUrl,
                                    width: 156,
                                    height: 156,
                                    isCircle: !p.isRetro,
                                    borderRadius: 0,
                                    fallbackIcon: Icons.person_rounded,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  widget.artist.name,
                                  textAlign: TextAlign.center,
                                  style: p.heading(26),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  widget.artist.subtitle,
                                  style: p.body(13, color: p.textSecondary),
                                ),
                                const SizedBox(height: 18),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: isFollowing
                                            ? p.surface
                                            : p.accent,
                                        foregroundColor: isFollowing
                                            ? p.accent
                                            : Colors.black,
                                        side: isFollowing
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
                                      onPressed: () async {
                                        final added = await follow
                                            .toggleFollow(widget.artist);
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              added
                                                  ? 'Following ${widget.artist.name} — their tracks will appear on Home'
                                                  : 'Unfollowed ${widget.artist.name}',
                                            ),
                                            duration:
                                                const Duration(seconds: 2),
                                          ),
                                        );
                                      },
                                      icon: Icon(
                                        isFollowing
                                            ? Icons.check_rounded
                                            : Icons.person_add_alt_1_rounded,
                                        size: 18,
                                      ),
                                      label: Text(
                                        isFollowing ? 'Following' : 'Follow',
                                        style: p.label(
                                          12.5,
                                          color: isFollowing
                                              ? p.accent
                                              : Colors.black,
                                        ),
                                      ),
                                    ),
                                    if (_tracks.isNotEmpty) ...[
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
                                        onPressed: () => audio.playTrack(
                                          _tracks.first,
                                          queue: _tracks,
                                        ),
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                        ),
                                        label: Text(
                                          'Play',
                                          style:
                                              p.label(12.5, color: Colors.black),
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: p.textPrimary,
                                          side: BorderSide(
                                            color: p.isRetro
                                                ? p.border
                                                : Colors.white
                                                    .withValues(alpha: 0.2),
                                            width: p.isRetro ? 2 : 1,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 11,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 999,
                                            ),
                                          ),
                                        ),
                                        onPressed: () =>
                                            audio.playShuffled(_tracks),
                                        icon: Icon(
                                          Icons.shuffle_rounded,
                                          color: p.accent,
                                          size: 18,
                                        ),
                                        label: Text(
                                          'Shuffle',
                                          style: p.label(12.5),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                            child: Text('Top Tracks', style: p.heading(19)),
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
                          else if (_tracks.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 32),
                              child: Center(
                                child: Text(
                                  'No tracks found for ${widget.artist.name}.',
                                  style: p.body(13.5, color: p.textSecondary),
                                ),
                              ),
                            )
                          else
                            ...List.generate(
                              _tracks.length,
                              (idx) => SonicTrackTile(
                                track: _tracks[idx],
                                queue: _tracks,
                                trackNumber: idx + 1,
                              ),
                            ),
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
