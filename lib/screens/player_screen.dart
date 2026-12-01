import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_gestures.dart';
import '../widgets/sonic_sheets.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  final AudioManager _audio = AudioManager.instance;
  final LibraryManager _lib = LibraryManager.instance;
  final DownloadManager _dl = DownloadManager.instance;
  final ScrollController _lyricsScroll = ScrollController();

  late final AnimationController _artSnapCtrl;

  bool _showLyrics = false;
  int _lastActiveLyric = -1;
  final GlobalKey _activeLyricKey = GlobalKey();
  double? _draggingMs;
  double _artDragDx = 0.0;
  bool _artArmed = false;

  bool _heartBurst = false;
  String? _seekFlashLabel;
  Offset? _lastTapLocal;

  @override
  void initState() {
    super.initState();
    _artSnapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        setState(() => _artDragDx = _artSnapCtrl.value);
      });
  }

  @override
  void dispose() {
    _artSnapCtrl.dispose();
    _lyricsScroll.dispose();
    super.dispose();
  }

  void _springArtBack([double velocity = 0.0]) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 360.0, damping: 28.0),
      _artDragDx,
      0.0,
      velocity.clamp(-1400.0, 1400.0),
    );
    _artSnapCtrl.animateWith(sim);
    _artArmed = false;
  }

  int _findActiveLyricIndex(Duration pos) {
    final lyrics = _audio.currentLyrics;
    final adjustedMs = pos.inMilliseconds + _audio.lyricsOffsetMs;
    int active = -1;
    for (int i = 0; i < lyrics.length; i++) {
      if (adjustedMs >= lyrics[i].timestamp.inMilliseconds) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  void _handleArtworkDoubleTap(double width) {
    final track = _audio.currentTrack;
    if (track == null) return;
    final dx = _lastTapLocal?.dx ?? (width / 2);

    if (dx < width * 0.28) {
      HapticFeedback.lightImpact();
      _audio.seekRelative(const Duration(seconds: -10));
      _flashSeek('-10s');
    } else if (dx > width * 0.72) {
      HapticFeedback.lightImpact();
      _audio.seekRelative(const Duration(seconds: 10));
      _flashSeek('+10s');
    } else {
      HapticFeedback.mediumImpact();
      _lib.toggleLike(track);
      setState(() => _heartBurst = true);
      Future.delayed(const Duration(milliseconds: 650), () {
        if (mounted) setState(() => _heartBurst = false);
      });
    }
  }

  void _flashSeek(String label) {
    setState(() => _seekFlashLabel = label);
    Future.delayed(const Duration(milliseconds: 650), () {
      if (mounted && _seekFlashLabel == label) {
        setState(() => _seekFlashLabel = null);
      }
    });
  }

  IconData _repeatIcon(SonicRepeatMode mode) {
    switch (mode) {
      case SonicRepeatMode.one:
        return Icons.repeat_one_rounded;
      case SonicRepeatMode.all:
      case SonicRepeatMode.off:
        return Icons.repeat_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_audio, _lib, _dl, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final track = _audio.currentTrack;

        if (track == null) {
          return Scaffold(
            backgroundColor: p.background,
            body: Center(
              child: Text(
                'No track playing',
                style: p.body(14, color: p.textSecondary),
              ),
            ),
          );
        }

        final liked = _lib.isLiked(track.id);
        final downloaded = _dl.isDownloaded(track.id);
        final downloading = _dl.isDownloading(track.id);
        final dlProgress = _dl.progressFor(track.id) ?? 0.0;

        return SonicDismissiblePlayer(
          onSwipeUp: () {
            if (!_showLyrics) {
              setState(() {
                _showLyrics = true;
                _lastActiveLyric = -1;
              });
            }
          },
          child: Scaffold(
            backgroundColor: p.background,
            body: SonicThemeBackdrop(
              background: p.background,
              primaryGlow: p.dynamicSurface,
              secondaryGlow: p.dynamicSecondary,
              isVibrant: p.isVibrant,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                icon: Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: p.textPrimary,
                                  size: 32,
                                ),
                                onPressed: () => Navigator.pop(context),
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    Text(
                                      _audio.isDjMode
                                          ? 'SONIC DJ • LIVE'
                                          : (downloaded
                                              ? (p.isRetro
                                                  ? 'OFFLINE TAPE // A'
                                                  : 'PLAYING OFFLINE')
                                              : (p.isRetro
                                                  ? 'HI-FI DECK // SIDE A'
                                                  : 'NOW PLAYING')),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.label(
                                        10.5,
                                        color: (_audio.isDjMode ||
                                                p.isRetro ||
                                                downloaded)
                                            ? p.accent
                                            : p.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _audio.isDjMode
                                          ? (_audio.djVibeTitle ?? track.artist)
                                          : track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(
                                        12,
                                        color: p.textPrimary,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: p.textPrimary,
                                  size: 26,
                                ),
                                onPressed: () =>
                                    showTrackOptionsSheet(context, track),
                              ),
                            ],
                          ),

                          const SizedBox(height: 12),

                          // Interactive Artwork Stage
                          Expanded(
                            child: _showLyrics
                                ? _buildLyricsView(p)
                                : LayoutBuilder(
                                    builder: (context, constraints) {
                                      final artWidth = constraints.maxWidth;
                                      final tilt = (_artDragDx / 420.0)
                                          .clamp(-0.085, 0.085);
                                      final dragOpacity =
                                          (1.0 - (_artDragDx.abs() / 360.0))
                                              .clamp(0.62, 1.0);
                                      final swipeProgress =
                                          (_artDragDx.abs() / 64.0)
                                              .clamp(0.0, 1.0);
                                      final swipingNext = _artDragDx < -12;
                                      final swipingPrev = _artDragDx > 12;

                                      return GestureDetector(
                                        onDoubleTapDown: (d) =>
                                            _lastTapLocal = d.localPosition,
                                        onDoubleTap: () =>
                                            _handleArtworkDoubleTap(artWidth),
                                        onLongPress: () {
                                          HapticFeedback.mediumImpact();
                                          showTrackOptionsSheet(context, track);
                                        },
                                        onHorizontalDragUpdate: (d) {
                                          if (_artSnapCtrl.isAnimating) {
                                            _artSnapCtrl.stop();
                                          }
                                          final next =
                                              (_artDragDx + d.delta.dx * 0.92)
                                                  .clamp(-160.0, 160.0);
                                          final nowArmed = next.abs() >= 64.0;
                                          if (nowArmed && !_artArmed) {
                                            HapticFeedback.selectionClick();
                                          }
                                          _artArmed = nowArmed;
                                          _artSnapCtrl.value = next;
                                          setState(() => _artDragDx = next);
                                        },
                                        onHorizontalDragEnd: (details) {
                                          final vx =
                                              details.primaryVelocity ?? 0.0;
                                          if ((_artDragDx <= -64 ||
                                                  vx < -360) &&
                                              _audio.hasNext) {
                                            HapticFeedback.mediumImpact();
                                            _audio.playNext();
                                          } else if (_artDragDx >= 64 ||
                                              vx > 360) {
                                            HapticFeedback.mediumImpact();
                                            _audio.playPrevious();
                                          }
                                          _springArtBack(vx * 0.12);
                                        },
                                        onHorizontalDragCancel: _springArtBack,
                                        child: Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            if (swipingNext && _audio.hasNext)
                                              Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: Opacity(
                                                  opacity: swipeProgress,
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.all(
                                                      12,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: p.accent
                                                          .withValues(
                                                        alpha: 0.22,
                                                      ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: Icon(
                                                      Icons.skip_next_rounded,
                                                      color: p.accent,
                                                      size: 28,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            if (swipingPrev)
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: Opacity(
                                                  opacity: swipeProgress,
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.all(
                                                      12,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: p.accent
                                                          .withValues(
                                                        alpha: 0.22,
                                                      ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: Icon(
                                                      Icons
                                                          .skip_previous_rounded,
                                                      color: p.accent,
                                                      size: 28,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            Center(
                                              child: Opacity(
                                                opacity: dragOpacity,
                                                child: Transform(
                                                  alignment: Alignment.center,
                                                  transform:
                                                      Matrix4.translationValues(
                                                    _artDragDx * 0.72,
                                                    0.0,
                                                    0.0,
                                                  )..rotateZ(tilt),
                                                  child: Stack(
                                                    alignment: Alignment.center,
                                                    children: [
                                                      p.isRetro
                                                          ? _buildRetroDeckFrame(
                                                              track
                                                                  .thumbnailUrl,
                                                              p,
                                                            )
                                                          : AspectRatio(
                                                              aspectRatio: 1,
                                                              child: Container(
                                                                decoration:
                                                                    BoxDecoration(
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                    18,
                                                                  ),
                                                                  border: Border
                                                                      .all(
                                                                    color: Colors
                                                                        .white
                                                                        .withValues(
                                                                      alpha: p.isVibrant
                                                                          ? 0.25
                                                                          : 0.1,
                                                                    ),
                                                                  ),
                                                                  boxShadow: [
                                                                    BoxShadow(
                                                                      color: (p.isVibrant
                                                                              ? p.dynamicSecondary
                                                                              : Colors.black)
                                                                          .withValues(
                                                                        alpha:
                                                                            0.45,
                                                                      ),
                                                                      blurRadius:
                                                                          34,
                                                                      offset:
                                                                          const Offset(
                                                                        0,
                                                                        14,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                                child:
                                                                    ArtworkImage(
                                                                  url: track
                                                                      .thumbnailUrl,
                                                                  borderRadius:
                                                                      18,
                                                                ),
                                                              ),
                                                            ),
                                                      AnimatedScale(
                                                        scale: _heartBurst
                                                            ? 1.15
                                                            : 0,
                                                        duration:
                                                            const Duration(
                                                          milliseconds: 220,
                                                        ),
                                                        curve:
                                                            Curves.elasticOut,
                                                        child: AnimatedOpacity(
                                                          opacity: _heartBurst
                                                              ? 1
                                                              : 0,
                                                          duration:
                                                              const Duration(
                                                            milliseconds: 180,
                                                          ),
                                                          child: Container(
                                                            padding:
                                                                const EdgeInsets
                                                                    .all(18),
                                                            decoration:
                                                                BoxDecoration(
                                                              color: Colors
                                                                  .black
                                                                  .withValues(
                                                                alpha: 0.60,
                                                              ),
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                            child: Icon(
                                                              liked
                                                                  ? Icons
                                                                      .favorite_rounded
                                                                  : Icons
                                                                      .favorite_border_rounded,
                                                              color: p.accent,
                                                              size: 52,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      if (_seekFlashLabel !=
                                                          null)
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 18,
                                                            vertical: 10,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: Colors.black
                                                                .withValues(
                                                              alpha: 0.68,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              p.isRetro
                                                                  ? 0
                                                                  : 999,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            _seekFlashLabel!,
                                                            style: p.heading(
                                                              20,
                                                              color: p.accent,
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),

                          const SizedBox(height: 10),

                          // Live single-line synced lyric preview (tap to expand full lyrics)
                          if (!_showLyrics && _audio.currentLyrics.isNotEmpty)
                            StreamBuilder<Duration>(
                              stream: _audio.player.positionStream,
                              builder: (context, snap) {
                                final pos = snap.data ?? Duration.zero;
                                final idx = _findActiveLyricIndex(pos);
                                final lineText = idx >= 0
                                    ? _audio.currentLyrics[idx].text
                                    : _audio.currentLyrics.first.text;
                                return GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _showLyrics = true;
                                      _lastActiveLyric = -1;
                                    });
                                  },
                                  child: Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    decoration: p.box(
                                      color: p.surface.withValues(alpha: 0.72),
                                      radius: p.isRetro ? 0 : 12,
                                      glass: true,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.lyrics_rounded,
                                          size: 15,
                                          color: p.accent,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: AnimatedSwitcher(
                                            duration: const Duration(
                                              milliseconds: 220,
                                            ),
                                            child: Text(
                                              lineText,
                                              key: ValueKey(lineText),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: p.body(
                                                13,
                                                color: p.textPrimary,
                                                weight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),

                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.heading(23, color: p.textPrimary),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _audio.lastError != null
                                          ? 'Error: ${_audio.lastError}'
                                          : track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(
                                        15,
                                        color: _audio.lastError != null
                                            ? Colors.redAccent
                                            : p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (downloading)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      value:
                                          dlProgress > 0.05 ? dlProgress : null,
                                      strokeWidth: 2.5,
                                      color: p.accent,
                                    ),
                                  ),
                                )
                              else
                                IconButton(
                                  tooltip: downloaded
                                      ? 'Saved offline'
                                      : 'Download offline',
                                  icon: Icon(
                                    downloaded
                                        ? Icons.download_done_rounded
                                        : Icons.download_rounded,
                                    color: downloaded
                                        ? p.accent
                                        : p.textSecondary,
                                    size: 26,
                                  ),
                                  onPressed: () async {
                                    if (downloaded) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Already saved for offline playback',
                                          ),
                                          duration: Duration(seconds: 2),
                                        ),
                                      );
                                    } else {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Downloading "${track.title}"...',
                                          ),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                      await _dl.downloadTrack(
                                        track,
                                        _audio.musicService,
                                      );
                                    }
                                  },
                                ),
                              IconButton(
                                icon: Icon(
                                  liked
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: liked ? p.accent : p.textSecondary,
                                  size: 28,
                                ),
                                onPressed: () => _lib.toggleLike(track),
                              ),
                            ],
                          ),

                          const SizedBox(height: 8),

                          StreamBuilder<Duration>(
                            stream: _audio.player.positionStream,
                            builder: (context, posSnap) {
                              final livePos = posSnap.data ?? Duration.zero;
                              final total =
                                  _audio.player.duration ?? track.duration;
                              final maxMs = total.inMilliseconds > 0
                                  ? total.inMilliseconds.toDouble()
                                  : 1.0;
                              final displayMs = (_draggingMs ??
                                      livePos.inMilliseconds.toDouble())
                                  .clamp(0.0, maxMs);
                              final displayPos = Duration(
                                milliseconds: displayMs.round(),
                              );

                              return Column(
                                children: [
                                  if (p.isRetro)
                                    RetroFaderSlider(
                                      value: displayMs,
                                      max: maxMs,
                                      activeColor: p.accent,
                                      inactiveColor: const Color(0xFF282B34),
                                      notchColor: p.accentSecondary,
                                      onChanged: (v) =>
                                          setState(() => _draggingMs = v),
                                      onChangeEnd: (v) {
                                        setState(() => _draggingMs = null);
                                        _audio.player.seek(
                                          Duration(milliseconds: v.round()),
                                        );
                                      },
                                    )
                                  else
                                    SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 4,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 6,
                                        ),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                          overlayRadius: 14,
                                        ),
                                        activeTrackColor: p.isVibrant
                                            ? Colors.white
                                            : p.accent,
                                        inactiveTrackColor: Colors.white
                                            .withValues(alpha: 0.22),
                                        thumbColor: p.isVibrant
                                            ? Colors.white
                                            : p.accent,
                                      ),
                                      child: Slider(
                                        value: displayMs,
                                        max: maxMs,
                                        onChanged: (v) =>
                                            setState(() => _draggingMs = v),
                                        onChangeEnd: (v) {
                                          setState(() => _draggingMs = null);
                                          _audio.player.seek(
                                            Duration(milliseconds: v.round()),
                                          );
                                        },
                                      ),
                                    ),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        formatTrackDuration(displayPos),
                                        style: p.body(
                                          11.5,
                                          color: p.isRetro
                                              ? p.accentSecondary
                                              : p.textSecondary,
                                        ),
                                      ),
                                      Text(
                                        formatTrackDuration(total),
                                        style: p.body(
                                          11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),

                          const SizedBox(height: 10),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.skip_previous_rounded,
                                  size: 40,
                                ),
                                color: p.textPrimary,
                                onPressed: _audio.playPrevious,
                              ),
                              const SizedBox(width: 20),
                              if (_audio.isLoadingTrack)
                                Container(
                                  width: 68,
                                  height: 68,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color:
                                        p.isVibrant ? Colors.white : p.accent,
                                    borderRadius: BorderRadius.circular(
                                      p.isRetro ? 0 : 34,
                                    ),
                                  ),
                                  child: const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      color: Colors.black,
                                      strokeWidth: 2.8,
                                    ),
                                  ),
                                )
                              else
                                StreamBuilder<bool>(
                                  stream: _audio.player.playingStream,
                                  builder: (_, snap) {
                                    final playing = snap.data ?? false;
                                    return GestureDetector(
                                      onTap: _audio.togglePlayPause,
                                      child: Container(
                                        width: 68,
                                        height: 68,
                                        decoration: BoxDecoration(
                                          color: p.isVibrant
                                              ? Colors.white
                                              : p.accent,
                                          borderRadius: BorderRadius.circular(
                                            p.isRetro ? 0 : 34,
                                          ),
                                          border: p.isRetro
                                              ? Border.all(
                                                  color: p.textPrimary,
                                                  width: 2.5,
                                                )
                                              : null,
                                          boxShadow: p.pixelShadow,
                                        ),
                                        child: Icon(
                                          playing
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          color: Colors.black,
                                          size: 38,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              const SizedBox(width: 20),
                              IconButton(
                                icon: const Icon(
                                  Icons.skip_next_rounded,
                                  size: 40,
                                ),
                                color: _audio.hasNext
                                    ? p.textPrimary
                                    : p.textSecondary.withValues(alpha: 0.3),
                                onPressed:
                                    _audio.hasNext ? _audio.playNext : null,
                              ),
                            ],
                          ),

                          const SizedBox(height: 16),

                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: p.box(
                              color: p.isVibrant ? p.card : p.surface,
                              radius: p.isRetro ? 0 : 999,
                              glass: true,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                IconButton(
                                  tooltip: 'Shuffle',
                                  icon: const Icon(
                                    Icons.shuffle_rounded,
                                    size: 21,
                                  ),
                                  color: _audio.isShuffle
                                      ? p.accent
                                      : p.textSecondary,
                                  onPressed: _audio.toggleShuffle,
                                ),
                                IconButton(
                                  tooltip: 'Lyrics',
                                  icon: const Icon(
                                    Icons.lyrics_rounded,
                                    size: 21,
                                  ),
                                  color:
                                      _showLyrics ? p.accent : p.textSecondary,
                                  onPressed: () {
                                    setState(() {
                                      _showLyrics = !_showLyrics;
                                      _lastActiveLyric = -1;
                                    });
                                  },
                                ),
                                GestureDetector(
                                  onTap: _audio.isLoadingDj
                                      ? null
                                      : () {
                                          if (_audio.isDjMode) {
                                            _audio.switchDjVibe();
                                          } else {
                                            _audio.startTrackRadio(track);
                                          }
                                        },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _audio.isDjMode
                                          ? (p.isVibrant
                                              ? Colors.white
                                              : p.accent)
                                          : Colors.white
                                              .withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(
                                        p.isRetro ? 0 : 999,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_audio.isLoadingDj)
                                          SizedBox(
                                            width: 13,
                                            height: 13,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: _audio.isDjMode
                                                  ? Colors.black
                                                  : p.accent,
                                            ),
                                          )
                                        else
                                          Icon(
                                            _audio.isDjMode
                                                ? Icons.auto_awesome_rounded
                                                : Icons.sensors_rounded,
                                            size: 15,
                                            color: _audio.isDjMode
                                                ? Colors.black
                                                : p.accent,
                                          ),
                                        const SizedBox(width: 5),
                                        Text(
                                          _audio.isDjMode ? 'Vibe' : 'Radio',
                                          style: p.label(
                                            11,
                                            color: _audio.isDjMode
                                                ? Colors.black
                                                : p.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Repeat',
                                  icon: Icon(
                                    _repeatIcon(_audio.repeatMode),
                                    size: 21,
                                  ),
                                  color:
                                      _audio.repeatMode != SonicRepeatMode.off
                                          ? p.accent
                                          : p.textSecondary,
                                  onPressed: _audio.cycleRepeatMode,
                                ),
                                IconButton(
                                  tooltip: 'Queue',
                                  icon: const Icon(
                                    Icons.queue_music_rounded,
                                    size: 22,
                                  ),
                                  color: p.textSecondary,
                                  onPressed: () => showQueueSheet(context),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                  if (p.isRetro) const RetroScanlinesOverlay(opacity: 0.11),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildRetroDeckFrame(String url, SonicThemePalette p) {
    return StreamBuilder<bool>(
      stream: _audio.player.playingStream,
      builder: (_, snap) {
        final playing = snap.data ?? false;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: p.box(color: p.surface),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  RetroLedBadge(
                    label: _audio.isLoadingTrack
                        ? 'LOAD'
                        : (_audio.isDjMode
                            ? 'FM-DJ'
                            : (playing ? 'PLAYING' : 'PAUSED')),
                    ledColor: playing ? p.accentSecondary : p.accent,
                    textStyle: p.label(10, color: p.textPrimary),
                  ),
                  Text(
                    'STEREO • 48KHZ',
                    style: p.body(
                      10.5,
                      color: p.textSecondary,
                      weight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: p.border, width: 2.5),
                    ),
                    child: ArtworkImage(url: url, borderRadius: 0),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('VU METER', style: p.label(10, color: p.textSecondary)),
                  RetroEqualizerBars(
                    isPlaying: playing,
                    barCount: 10,
                    height: 18,
                    barWidth: 5,
                    baseColor: p.accentSecondary,
                    peakColor: p.accent,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLyricsView(SonicThemePalette p) {
    if (_audio.isLoadingLyrics) {
      return Center(child: CircularProgressIndicator(color: p.accent));
    }
    if (_audio.currentLyrics.isEmpty) {
      return Center(
        child: Text(
          'No synced lyrics available for this track.',
          style: p.body(14.5, color: p.textSecondary),
        ),
      );
    }

    final offsetSec = (_audio.lyricsOffsetMs / 1000.0).toStringAsFixed(1);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: p.box(
            color: p.surface,
            radius: p.isRetro ? 0 : 999,
            glass: true,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _audio.nudgeLyricsOffset(-500);
                },
                child: Text('-0.5s', style: p.label(11, color: p.textSecondary)),
              ),
              GestureDetector(
                onTap: _audio.resetLyricsOffset,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    'Sync ${_audio.lyricsOffsetMs >= 0 ? '+$offsetSec' : offsetSec}s',
                    style: p.label(11, color: p.accent),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _audio.nudgeLyricsOffset(500);
                },
                child: Text('+0.5s', style: p.label(11, color: p.textSecondary)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: StreamBuilder<Duration>(
            stream: _audio.player.positionStream,
            builder: (context, snap) {
              final pos = snap.data ?? Duration.zero;
              final activeIdx = _findActiveLyricIndex(pos);

              if (activeIdx != -1 && activeIdx != _lastActiveLyric) {
                _lastActiveLyric = activeIdx;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final ctx = _activeLyricKey.currentContext;
                  if (ctx != null) {
                    Scrollable.ensureVisible(
                      ctx,
                      alignment: 0.42,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                    );
                  }
                });
              }

              return ListView.builder(
                controller: _lyricsScroll,
                padding: const EdgeInsets.symmetric(vertical: 42),
                itemCount: _audio.currentLyrics.length,
                itemBuilder: (context, index) {
                  final line = _audio.currentLyrics[index];
                  final isActive = index == activeIdx;

                  return GestureDetector(
                    key: isActive ? _activeLyricKey : null,
                    onTap: () {
                      final seekMs =
                          (line.timestamp.inMilliseconds - _audio.lyricsOffsetMs)
                              .clamp(0, 1 << 30);
                      _audio.player.seek(Duration(milliseconds: seekMs));
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 180),
                        style: p.heading(
                          isActive ? 23 : 18.5,
                          color: isActive
                              ? (p.isVibrant ? Colors.white : p.accent)
                              : p.textPrimary.withValues(alpha: 0.36),
                          weight: FontWeight.w800,
                        ),
                        child: Text(line.text),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
