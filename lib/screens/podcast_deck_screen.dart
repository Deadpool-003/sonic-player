import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../services/audio_manager.dart';
import '../services/podcast_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_gestures.dart';

class PodcastDeckScreen extends StatefulWidget {
  const PodcastDeckScreen({super.key});

  @override
  State<PodcastDeckScreen> createState() => _PodcastDeckScreenState();
}

class _PodcastDeckScreenState extends State<PodcastDeckScreen>
    with SingleTickerProviderStateMixin {
  final AudioManager _audio = AudioManager.instance;
  final PodcastManager _pod = PodcastManager.instance;

  late final AnimationController _artSnapCtrl;
  bool _showNotes = false;
  double? _draggingMs;
  double _artDragDx = 0.0;
  bool _artArmed = false;
  String? _jumpFlashLabel;
  Offset? _lastTapLocal;

  static const List<double> _speeds = [0.8, 1.0, 1.2, 1.5, 1.75, 2.0];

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

  void _flashJump(String label) {
    setState(() => _jumpFlashLabel = label);
    Future.delayed(const Duration(milliseconds: 650), () {
      if (mounted && _jumpFlashLabel == label) {
        setState(() => _jumpFlashLabel = null);
      }
    });
  }

  void _handleArtworkDoubleTap(double width) {
    final dx = _lastTapLocal?.dx ?? (width / 2);
    if (dx < width * 0.30) {
      HapticFeedback.lightImpact();
      _audio.seekRelative(const Duration(seconds: -15));
      _flashJump('-15s');
    } else if (dx > width * 0.70) {
      HapticFeedback.lightImpact();
      _audio.seekRelative(const Duration(seconds: 30));
      _flashJump('+30s');
    } else {
      HapticFeedback.mediumImpact();
      final wasPlaying = _audio.player.playing;
      _audio.togglePlayPause();
      _flashJump(wasPlaying ? 'Paused' : 'Playing');
    }
  }

  String _formatClock(Duration d) {
    final absSec = d.inSeconds.abs();
    final h = absSec ~/ 3600;
    final m = (absSec % 3600) ~/ 60;
    final s = (absSec % 60).toString().padLeft(2, '0');
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:$s';
    }
    return '$m:$s';
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  Future<void> _showSpeedSheet(BuildContext context) async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return ListenableBuilder(
          listenable: Listenable.merge([_audio, ThemeManager.instance]),
          builder: (_, _) {
            final p = ThemeManager.instance.palette;
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(p.isRetro ? 0 : 24),
                ),
                border: p.isRetro
                    ? Border(top: BorderSide(color: p.accent, width: 2.5))
                    : Border(
                        top: BorderSide(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      color: p.textSecondary.withValues(alpha: 0.35),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('Playback Speed', style: p.heading(19)),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: _speeds.map((speed) {
                      final active = (_audio.podcastSpeed - speed).abs() < 0.01;
                      return GestureDetector(
                        onTap: () {
                          _audio.setPodcastSpeed(speed);
                          Navigator.pop(ctx);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: active ? p.accent : p.card,
                            borderRadius:
                                BorderRadius.circular(p.isRetro ? 0 : 999),
                            border: Border.all(
                              color: active
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Text(
                            '${speed}x',
                            style: p.label(
                              13,
                              color: active ? Colors.black : p.textPrimary,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showSleepSheet(BuildContext context) async {
    final options = <({String label, Duration? dur, bool endOfEp})>[
      (label: 'Off', dur: null, endOfEp: false),
      (label: '15 minutes', dur: const Duration(minutes: 15), endOfEp: false),
      (label: '30 minutes', dur: const Duration(minutes: 30), endOfEp: false),
      (label: '45 minutes', dur: const Duration(minutes: 45), endOfEp: false),
      (label: '60 minutes', dur: const Duration(minutes: 60), endOfEp: false),
      (label: 'End of this episode', dur: null, endOfEp: true),
    ];

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = ThemeManager.instance.palette;
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(p.isRetro ? 0 : 24),
            ),
            border: p.isRetro
                ? Border(top: BorderSide(color: p.accent, width: 2.5))
                : Border(
                    top: BorderSide(
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  color: p.textSecondary.withValues(alpha: 0.35),
                ),
              ),
              const SizedBox(height: 16),
              Text('Podcast Sleep Timer', style: p.heading(19)),
              const SizedBox(height: 8),
              ...options.map(
                (opt) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    opt.dur == null && !opt.endOfEp
                        ? Icons.timer_off_rounded
                        : Icons.bedtime_rounded,
                    color: p.accent,
                  ),
                  title: Text(
                    opt.label,
                    style: p.body(14.5, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    if (opt.dur == null && !opt.endOfEp) {
                      _audio.cancelSleepTimer();
                    } else {
                      _audio.setSleepTimer(opt.dur, endOfEpisode: opt.endOfEp);
                    }
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showEpisodeQueueSheet(BuildContext context) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (_, scrollCtrl) {
            return ListenableBuilder(
              listenable: Listenable.merge([_audio, ThemeManager.instance]),
              builder: (_, _) {
                final p = ThemeManager.instance.palette;
                final eps = _audio.podcastQueue;
                return Container(
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(p.isRetro ? 0 : 24),
                    ),
                    border: p.isRetro
                        ? Border(top: BorderSide(color: p.accent, width: 2.5))
                        : Border(
                            top: BorderSide(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 38,
                        height: 4,
                        color: p.textSecondary.withValues(alpha: 0.35),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                        child: Row(
                          children: [
                            Text('Episodes Queue', style: p.heading(19)),
                            const Spacer(),
                            Text(
                              '${eps.length} eps',
                              style: p.label(11.5, color: p.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          controller: scrollCtrl,
                          itemCount: eps.length,
                          itemBuilder: (_, i) {
                            final ep = eps[i];
                            final active = _audio.currentEpisode?.id == ep.id;
                            return ListTile(
                              leading: ArtworkImage(
                                url: ep.artworkUrl,
                                width: 46,
                                height: 46,
                                borderRadius: p.thumbRadius,
                                fallbackIcon: Icons.podcasts_rounded,
                              ),
                              title: Text(
                                ep.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(
                                  13.5,
                                  color: active ? p.accent : p.textPrimary,
                                  weight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                _formatClock(ep.duration),
                                style: p.body(11.5, color: p.textSecondary),
                              ),
                              trailing: active
                                  ? Icon(Icons.graphic_eq_rounded,
                                      color: p.accent)
                                  : null,
                              onTap: () {
                                Navigator.pop(ctx);
                                _audio.playPodcastEpisode(ep, episodes: eps);
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_audio, _pod, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final ep = _audio.currentEpisode;

        if (ep == null) {
          return Scaffold(
            backgroundColor: p.background,
            body: Center(
              child: Text(
                'No podcast episode active',
                style: p.body(14, color: p.textSecondary),
              ),
            ),
          );
        }

        final sleepLabel = _audio.sleepAtEndOfEpisode
            ? 'End'
            : (_audio.sleepTimerRemaining != null
                ? _formatClock(_audio.sleepTimerRemaining!)
                : 'Sleep');

        return SonicDismissiblePlayer(
          onSwipeUp: () {
            if (!_showNotes) setState(() => _showNotes = true);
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
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        children: [
                          Row(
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
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.accent.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(
                                          p.isRetro ? 0 : 999,
                                        ),
                                        border: Border.all(
                                          color:
                                              p.accent.withValues(alpha: 0.55),
                                        ),
                                      ),
                                      child: Text(
                                        p.isRetro
                                            ? 'PODCAST TAPE // DECK B'
                                            : 'PODCAST PRESS-PLAY DECK',
                                        style: p.label(9.5, color: p.accent),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      ep.showTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(
                                        12.5,
                                        color: p.textSecondary,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Episodes Queue',
                                icon: Icon(
                                  Icons.format_list_bulleted_rounded,
                                  color: p.textPrimary,
                                  size: 25,
                                ),
                                onPressed: () =>
                                    _showEpisodeQueueSheet(context),
                              ),
                            ],
                          ),

                          const SizedBox(height: 10),

                          // Interactive Podcast Artwork Stage OR Show Notes
                          Expanded(
                            child: _showNotes
                                ? Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(18),
                                    decoration: p.box(
                                      color: p.surface,
                                      radius: 18,
                                      glass: true,
                                    ),
                                    child: SingleChildScrollView(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text('Show Notes',
                                              style: p.heading(18)),
                                          if (ep.pubDate != null) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'Published ${_formatDate(ep.pubDate)}',
                                              style: p.body(
                                                11.5,
                                                color: p.accent,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 12),
                                          Text(
                                            ep.description.isNotEmpty
                                                ? ep.description
                                                : 'No show notes provided for this episode.',
                                            style: p.body(
                                              13.5,
                                              color: p.textSecondary,
                                              height: 1.55,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : LayoutBuilder(
                                    builder: (context, constraints) {
                                      final artWidth = constraints.maxWidth;
                                      final tilt = (_artDragDx / 440.0)
                                          .clamp(-0.075, 0.075);
                                      final swipeProgress =
                                          (_artDragDx.abs() / 62.0)
                                              .clamp(0.0, 1.0);

                                      return GestureDetector(
                                        onDoubleTapDown: (d) =>
                                            _lastTapLocal = d.localPosition,
                                        onDoubleTap: () =>
                                            _handleArtworkDoubleTap(artWidth),
                                        onHorizontalDragUpdate: (d) {
                                          if (_artSnapCtrl.isAnimating) {
                                            _artSnapCtrl.stop();
                                          }
                                          final next =
                                              (_artDragDx + d.delta.dx * 0.90)
                                                  .clamp(-140.0, 140.0);
                                          final nowArmed = next.abs() >= 62.0;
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
                                          if (_artDragDx <= -62 || vx < -360) {
                                            HapticFeedback.mediumImpact();
                                            _audio.seekRelative(
                                              const Duration(seconds: 30),
                                            );
                                            _flashJump('+30s');
                                          } else if (_artDragDx >= 62 ||
                                              vx > 360) {
                                            HapticFeedback.mediumImpact();
                                            _audio.seekRelative(
                                              const Duration(seconds: -15),
                                            );
                                            _flashJump('-15s');
                                          }
                                          _springArtBack(vx * 0.12);
                                        },
                                        onHorizontalDragCancel: _springArtBack,
                                        child: Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            if (_artDragDx < -12)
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
                                                      Icons.forward_30_rounded,
                                                      color: p.accent,
                                                      size: 28,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            if (_artDragDx > 12)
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
                                                      Icons.replay_rounded,
                                                      color: p.accent,
                                                      size: 28,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            Center(
                                              child: Transform(
                                                alignment: Alignment.center,
                                                transform:
                                                    Matrix4.translationValues(
                                                  _artDragDx * 0.65,
                                                  0.0,
                                                  0.0,
                                                )..rotateZ(tilt),
                                                child: Stack(
                                                  alignment: Alignment.center,
                                                  children: [
                                                    p.isRetro
                                                        ? _buildRetroBroadcastCard(
                                                            ep.artworkUrl,
                                                            p,
                                                          )
                                                        : Container(
                                                            padding:
                                                                const EdgeInsets
                                                                    .all(14),
                                                            decoration: p.box(
                                                              color: p.surface,
                                                              radius: 24,
                                                              glass: true,
                                                            ),
                                                            child: AspectRatio(
                                                              aspectRatio: 1,
                                                              child:
                                                                  ArtworkImage(
                                                                url: ep
                                                                    .artworkUrl,
                                                                borderRadius:
                                                                    16,
                                                                fallbackIcon: Icons
                                                                    .podcasts_rounded,
                                                              ),
                                                            ),
                                                          ),
                                                    if (_jumpFlashLabel != null)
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
                                                            alpha: 0.72,
                                                          ),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(
                                                            p.isRetro ? 0 : 999,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          _jumpFlashLabel!,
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
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),

                          const SizedBox(height: 16),

                          Align(
                            alignment: Alignment.centerLeft,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ep.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.heading(20),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _audio.lastError != null
                                      ? 'Error: ${_audio.lastError}'
                                      : '${ep.author}${ep.pubDate != null ? ' • ${_formatDate(ep.pubDate)}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(
                                    13,
                                    color: _audio.lastError != null
                                        ? Colors.redAccent
                                        : p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 12),

                          StreamBuilder<Duration>(
                            stream: _audio.player.positionStream,
                            builder: (context, posSnap) {
                              final pos = posSnap.data ?? Duration.zero;
                              final total =
                                  _audio.player.duration ?? ep.duration;
                              final maxMs = max(
                                total.inMilliseconds,
                                pos.inMilliseconds,
                              ).toDouble().clamp(1.0, double.infinity);
                              final curMs = (_draggingMs ??
                                      pos.inMilliseconds.toDouble())
                                  .clamp(0.0, maxMs);
                              final displayPos =
                                  Duration(milliseconds: curMs.round());
                              final remaining = Duration(
                                milliseconds: (maxMs - curMs).round(),
                              );

                              return Column(
                                children: [
                                  if (p.isRetro)
                                    RetroFaderSlider(
                                      value: curMs,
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
                                        trackHeight: 4.5,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 6.5,
                                        ),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                          overlayRadius: 14,
                                        ),
                                        activeTrackColor: p.accent,
                                        inactiveTrackColor: Colors.white
                                            .withValues(alpha: 0.18),
                                        thumbColor: p.accent,
                                      ),
                                      child: Slider(
                                        value: curMs,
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
                                        _formatClock(displayPos),
                                        style: p.body(
                                          11.5,
                                          color: p.isRetro
                                              ? p.accentSecondary
                                              : p.textSecondary,
                                        ),
                                      ),
                                      Text(
                                        '-${_formatClock(remaining)}',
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

                          const SizedBox(height: 14),

                          // PRESS-PLAY Podcast Console (-15s | PLAY | +30s)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: p.box(
                              color: p.surface,
                              radius: p.isRetro ? 0 : 22,
                              glass: true,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _JumpButton(
                                  icon: Icons.replay_rounded,
                                  label: '-15s',
                                  p: p,
                                  onTap: () => _audio.seekRelative(
                                    const Duration(seconds: -15),
                                  ),
                                ),
                                if (_audio.isLoadingTrack)
                                  Container(
                                    width: 118,
                                    height: 60,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: p.accent,
                                      borderRadius: BorderRadius.circular(
                                        p.isRetro ? 0 : 18,
                                      ),
                                    ),
                                    child: const SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                        color: Colors.black,
                                        strokeWidth: 2.6,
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
                                          width: 118,
                                          height: 60,
                                          decoration: BoxDecoration(
                                            color: p.accent,
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 18,
                                            ),
                                            border: p.isRetro
                                                ? Border.all(
                                                    color: p.textPrimary,
                                                    width: 2.2,
                                                  )
                                                : null,
                                            boxShadow: p.isRetro
                                                ? p.pixelShadow
                                                : [
                                                    BoxShadow(
                                                      color: p.accent
                                                          .withValues(
                                                        alpha: 0.35,
                                                      ),
                                                      blurRadius: 18,
                                                      offset:
                                                          const Offset(0, 6),
                                                    ),
                                                  ],
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                playing
                                                    ? Icons.pause_rounded
                                                    : Icons.play_arrow_rounded,
                                                color: Colors.black,
                                                size: 32,
                                              ),
                                              const SizedBox(width: 2),
                                              Text(
                                                playing ? 'PAUSE' : 'PLAY',
                                                style: p.label(
                                                  11.5,
                                                  color: Colors.black,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                _JumpButton(
                                  icon: Icons.forward_30_rounded,
                                  label: '+30s',
                                  p: p,
                                  onTap: () => _audio.seekRelative(
                                    const Duration(seconds: 30),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 14),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _DeckUtilityChip(
                                icon: Icons.speed_rounded,
                                label: '${_audio.podcastSpeed}x',
                                active:
                                    (_audio.podcastSpeed - 1.0).abs() > 0.01,
                                p: p,
                                onTap: () => _showSpeedSheet(context),
                              ),
                              _DeckUtilityChip(
                                icon: Icons.bedtime_rounded,
                                label: sleepLabel,
                                active: _audio.sleepTimerRemaining != null ||
                                    _audio.sleepAtEndOfEpisode,
                                p: p,
                                onTap: () => _showSleepSheet(context),
                              ),
                              _DeckUtilityChip(
                                icon: Icons.article_outlined,
                                label: 'Notes',
                                active: _showNotes,
                                p: p,
                                onTap: () =>
                                    setState(() => _showNotes = !_showNotes),
                              ),
                              _DeckUtilityChip(
                                icon: Icons.skip_next_rounded,
                                label: 'Next Ep',
                                active: false,
                                p: p,
                                onTap: _audio.hasNext
                                    ? () => _audio.playNextEpisode()
                                    : null,
                              ),
                            ],
                          ),

                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                  if (p.isRetro) const RetroScanlinesOverlay(opacity: 0.10),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildRetroBroadcastCard(String url, SonicThemePalette p) {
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
                    label: playing ? 'ON AIR' : 'STANDBY',
                    ledColor: playing ? p.accentSecondary : p.accent,
                    textStyle: p.label(10, color: p.textPrimary),
                  ),
                  Text(
                    'VOICE • ${_audio.podcastSpeed}X',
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
                    child: ArtworkImage(
                      url: url,
                      borderRadius: 0,
                      fallbackIcon: Icons.podcasts_rounded,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('SIGNAL', style: p.label(10, color: p.textSecondary)),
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
}

class _JumpButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const _JumpButton({
    required this.icon,
    required this.label,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: p.textPrimary, size: 30),
            const SizedBox(height: 2),
            Text(label, style: p.label(10, color: p.textSecondary)),
          ],
        ),
      ),
    );
  }
}

class _DeckUtilityChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final SonicThemePalette p;
  final VoidCallback? onTap;

  const _DeckUtilityChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.p,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: p.box(
          color: active ? p.accent.withValues(alpha: 0.18) : p.surface,
          radius: p.isRetro ? 0 : 999,
          highlightBorder: active,
          glass: true,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: !enabled
                  ? p.textSecondary.withValues(alpha: 0.35)
                  : (active ? p.accent : p.textSecondary),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: p.label(
                10.5,
                color: !enabled
                    ? p.textSecondary.withValues(alpha: 0.35)
                    : (active ? p.accent : p.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
