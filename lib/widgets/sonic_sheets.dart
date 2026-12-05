import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../screens/player_screen.dart';
import 'sonic_gestures.dart';
import '../screens/podcast_deck_screen.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../services/update_manager.dart';
import 'artwork_image.dart';
import 'retro_widgets.dart';

String formatTrackDuration(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

class CrateCoverArt extends StatelessWidget {
  final List<Track> tracks;
  final double size;
  final double borderRadius;
  final IconData fallbackIcon;
  final List<Color> fallbackGradient;

  const CrateCoverArt({
    super.key,
    required this.tracks,
    required this.size,
    required this.borderRadius,
    required this.fallbackIcon,
    required this.fallbackGradient,
  });

  @override
  Widget build(BuildContext context) {
    final urls = tracks
        .map((t) => t.thumbnailUrl)
        .where((u) => u.isNotEmpty)
        .toSet()
        .take(4)
        .toList();

    Widget content;
    if (urls.length >= 4) {
      final half = size / 2;
      content = Column(
        children: [
          Row(
            children: [
              ArtworkImage(url: urls[0], width: half, height: half, borderRadius: 0),
              ArtworkImage(url: urls[1], width: half, height: half, borderRadius: 0),
            ],
          ),
          Row(
            children: [
              ArtworkImage(url: urls[2], width: half, height: half, borderRadius: 0),
              ArtworkImage(url: urls[3], width: half, height: half, borderRadius: 0),
            ],
          ),
        ],
      );
    } else if (urls.isNotEmpty) {
      content = ArtworkImage(
        url: urls.first,
        width: size,
        height: size,
        borderRadius: 0,
      );
    } else {
      content = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: fallbackGradient,
          ),
        ),
        child: Icon(fallbackIcon, color: Colors.black, size: size * 0.36),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(width: size, height: size, child: content),
    );
  }
}

Future<void> showQueueSheet(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        expand: false,
        builder: (_, scrollCtrl) {
          return ListenableBuilder(
            listenable: Listenable.merge([
              AudioManager.instance,
              ThemeManager.instance,
            ]),
            builder: (_, _) {
              final audio = AudioManager.instance;
              final p = ThemeManager.instance.palette;
              final current = audio.currentTrack;
              final upcoming = audio.upcomingTracks;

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
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 16, 6),
                      child: Row(
                        children: [
                          Text('Queue', style: p.heading(20)),
                          const Spacer(),
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.mediumImpact();
                              audio.blendQueue();
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  const SnackBar(
                                    content: Text('Queue blended for smooth transitions'),
                                    duration: Duration(seconds: 1),
                                  ),
                                );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: p.accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(
                                  p.isRetro ? 0 : 999,
                                ),
                                border: Border.all(
                                  color: p.accent.withValues(alpha: 0.55),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.blender_rounded,
                                    size: 14,
                                    color: p.accent,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    'Blend',
                                    style: p.label(11, color: p.accent),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (upcoming.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: audio.clearUpcoming,
                              child: Text(
                                'Clear',
                                style: p.label(11.5, color: p.textSecondary),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 15, color: p.accent),
                          const SizedBox(width: 6),
                          Text(
                            'Mix Crossfade:',
                            style: p.label(11, color: p.textSecondary),
                          ),
                          const SizedBox(width: 8),
                          for (final sec in const [0, 3, 5, 8, 12])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  audio.setCrossfadeSeconds(sec);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: audio.crossfadeSeconds == sec
                                        ? p.accent
                                        : p.card,
                                    borderRadius: BorderRadius.circular(
                                      p.isRetro ? 0 : 999,
                                    ),
                                  ),
                                  child: Text(
                                    sec == 0 ? 'Off' : '${sec}s',
                                    style: p.label(
                                      10.5,
                                      color: audio.crossfadeSeconds == sec
                                          ? Colors.black
                                          : p.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),

                    if (current != null) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'NOW PLAYING',
                            style: p.label(10, color: p.accent),
                          ),
                        ),
                      ),
                      ListTile(
                        leading: ArtworkImage(
                          url: current.thumbnailUrl,
                          width: 46,
                          height: 46,
                          borderRadius: ThemeManager.instance.themeKey == 'sunset' ? 999 : (ThemeManager.instance.themeKey == 'gaming' ? 4 : p.thumbRadius),
                        ),
                        title: Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.body(
                            14,
                            color: p.accent,
                            weight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          current.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.body(12, color: p.textSecondary),
                        ),
                        trailing: Icon(
                          Icons.graphic_eq_rounded,
                          color: p.accent,
                        ),
                      ),
                      const Divider(height: 16),
                    ],

                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                      child: Row(
                        children: [
                          Text(
                            'NEXT IN QUEUE (${upcoming.length})',
                            style: p.label(10, color: p.textSecondary),
                          ),
                          const Spacer(),
                          Text(
                            'Swipe → Top • ← Remove',
                            style: p.body(10.5, color: p.textSecondary),
                          ),
                        ],
                      ),
                    ),

                    Expanded(
                      child: upcoming.isEmpty
                          ? Center(
                              child: Text(
                                'Queue is empty.\nSwipe right on any song to queue it.',
                                textAlign: TextAlign.center,
                                style: p.body(13.5, color: p.textSecondary),
                              ),
                            )
                          : ReorderableListView.builder(
                              scrollController: scrollCtrl,
                              buildDefaultDragHandles: false,
                              itemCount: upcoming.length,
                              onReorder: audio.reorderUpcoming,
                              itemBuilder: (_, idx) {
                                final t = upcoming[idx];
                                return SonicSwipeTrackRow(
                                  key: ValueKey('q_${t.id}_$idx'),
                                  rightLabel: 'Play Next',
                                  rightIcon: Icons.playlist_add_rounded,
                                  leftLabel: 'Remove',
                                  onRightSwipe: () {
                                    if (idx > 0) {
                                      audio.reorderUpcoming(idx, 0);
                                    }
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Moved "${t.title}" to Play Next',
                                          ),
                                          duration: const Duration(seconds: 1),
                                        ),
                                      );
                                  },
                                  onLeftSwipe: () {
                                    audio.removeUpcomingAt(idx);
                                  },
                                  child: ListTile(
                                    leading: ArtworkImage(
                                      url: t.thumbnailUrl,
                                      width: 44,
                                      height: 44,
                                      borderRadius: ThemeManager.instance.themeKey == 'sunset' ? 999 : (ThemeManager.instance.themeKey == 'gaming' ? 4 : p.thumbRadius),
                                    ),
                                    title: Text(
                                      t.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(14, weight: FontWeight.w600),
                                    ),
                                    subtitle: Text(
                                      t.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(12, color: p.textSecondary),
                                    ),
                                    trailing: ReorderableDragStartListener(
                                      index: idx,
                                      child: Padding(
                                        padding: const EdgeInsets.all(8.0),
                                        child: Icon(
                                          Icons.drag_handle_rounded,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ),
                                    onTap: () {
                                      final targetIndex =
                                          audio.currentIndex + 1 + idx;
                                      if (targetIndex < audio.queue.length) {
                                        audio.playTrack(
                                          audio.queue[targetIndex],
                                          queue: audio.queue,
                                        );
                                      }
                                    },
                                  ),
                                );
                              },
                            ),
                    ),

                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  audio.toggleShuffle();
                                },
                                child: Container(
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: audio.isShuffle ? p.accent : p.card,
                                    borderRadius: BorderRadius.circular(
                                      p.isRetro ? 0 : 12,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.shuffle_rounded,
                                        size: 18,
                                        color: audio.isShuffle
                                            ? Colors.black
                                            : p.textPrimary,
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        'Shuffle',
                                        style: p.label(
                                          12,
                                          color: audio.isShuffle
                                              ? Colors.black
                                              : p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  if (audio.sleepTimerRemaining != null) {
                                    audio.cancelSleepTimer();
                                  } else {
                                    audio.setSleepTimer(
                                      const Duration(minutes: 30),
                                    );
                                  }
                                },
                                child: Container(
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: audio.sleepTimerRemaining != null
                                        ? p.accent
                                        : p.card,
                                    borderRadius: BorderRadius.circular(
                                      p.isRetro ? 0 : 12,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.timer_outlined,
                                        size: 18,
                                        color: audio.sleepTimerRemaining != null
                                            ? Colors.black
                                            : p.textPrimary,
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        audio.sleepTimerRemaining != null
                                            ? '${audio.sleepTimerRemaining!.inMinutes}m Timer'
                                            : 'Timer (30m)',
                                        style: p.label(
                                          12,
                                          color: audio.sleepTimerRemaining != null
                                              ? Colors.black
                                              : p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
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
          );
        },
      );
    },
  );
}

Future<void> showTrackOptionsSheet(
  BuildContext context,
  Track track, {
  VoidCallback? onRemove,
  String? removeLabel,
}) async {
  final lib = LibraryManager.instance;
  final audio = AudioManager.instance;
  final dl = DownloadManager.instance;

  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return ListenableBuilder(
        listenable: Listenable.merge([lib, dl, ThemeManager.instance]),
        builder: (context, _) {
          final p = ThemeManager.instance.palette;
          final liked = lib.isLiked(track.id);
          final downloaded = dl.isDownloaded(track.id);
          final downloading = dl.isDownloading(track.id);
          final progress = dl.progressFor(track.id) ?? 0.0;
          final savedEntry = dl.getDownloadedTrack(track.id);

          return Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(p.isRetro ? 0 : 24),
              ),
              border: p.isRetro
                  ? Border(
                      top: BorderSide(color: p.accent, width: 2.5),
                      left: BorderSide(color: p.border, width: 2.5),
                      right: BorderSide(color: p.border, width: 2.5),
                    )
                  : Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  color: p.textSecondary.withValues(alpha: 0.35),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    ArtworkImage(
                      url: track.thumbnailUrl,
                      width: 52,
                      height: 52,
                      borderRadius: ThemeManager.instance.themeKey == 'sunset' ? 999 : (ThemeManager.instance.themeKey == 'gaming' ? 4 : p.thumbRadius),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: p.body(15, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${track.artist} • ${formatTrackDuration(track.duration)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: p.body(12.5, color: p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Divider(
                  color: p.isRetro
                      ? p.border.withValues(alpha: 0.5)
                      : Colors.white.withValues(alpha: 0.1),
                ),
                // Offline Download Action
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: downloading
                      ? SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            value: progress > 0.05 ? progress : null,
                            strokeWidth: 2.4,
                            color: p.accent,
                          ),
                        )
                      : Icon(
                          downloaded
                              ? Icons.download_done_rounded
                              : Icons.download_rounded,
                          color: downloaded ? Colors.redAccent : p.accent,
                        ),
                  title: Text(
                    downloading
                        ? 'Downloading offline (${(progress * 100).round()}%)...'
                        : downloaded
                            ? 'Remove offline download (${DownloadManager.formatBytes(savedEntry?.fileSizeBytes ?? 0)})'
                            : 'Download offline',
                    style: p.body(
                      15,
                      color: downloaded ? Colors.redAccent : p.accent,
                      weight: FontWeight.w700,
                    ),
                  ),
                  onTap: downloading
                      ? null
                      : () async {
                          Navigator.pop(ctx);
                          if (downloaded) {
                            await dl.deleteDownload(track.id);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Removed "${track.title}" from offline storage',
                                  ),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Downloading "${track.title}" for offline playback...',
                                ),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                            final ok = await dl.downloadTrack(
                              track,
                              audio.musicService,
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    ok
                                        ? 'Saved "${track.title}" offline'
                                        : 'Download failed for "${track.title}"',
                                  ),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          }
                        },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sensors_rounded, color: p.textPrimary),
                  title: Text(
                    'Start song radio',
                    style: p.body(15, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    audio.startTrackRadio(track);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: liked ? p.accent : p.textPrimary,
                  ),
                  title: Text(
                    liked ? 'Remove from Liked Songs' : 'Add to Liked Songs',
                    style: p.body(15, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    lib.toggleLike(track);
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.playlist_play_rounded, color: p.textPrimary),
                  title: Text(
                    'Play next',
                    style: p.body(15, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    audio.addNextInQueue(track);
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Queued "${track.title}" next'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.queue_music_rounded, color: p.textPrimary),
                  title: Text(
                    'Add to queue',
                    style: p.body(15, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    audio.addToQueueEnd(track);
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Added "${track.title}" to queue'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.playlist_add_rounded, color: p.textPrimary),
                  title: Text(
                    'Add to playlist',
                    style: p.body(15, weight: FontWeight.w600),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showAddToPlaylistSheet(context, track);
                  },
                ),
                if (onRemove != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.remove_circle_outline_rounded,
                      color: Colors.redAccent,
                    ),
                    title: Text(
                      removeLabel ?? 'Remove from playlist',
                      style: p.body(
                        15,
                        color: Colors.redAccent,
                        weight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      onRemove();
                    },
                  ),
              ],
            ),
          );
        },
      );
    },
  );
}

class SonicTrackTile extends StatelessWidget {
  final Track track;
  final List<Track> queue;
  final int? trackNumber;
  final VoidCallback? onRemove;
  final String? removeLabel;
  final bool compact;

  const SonicTrackTile({
    super.key,
    required this.track,
    required this.queue,
    this.trackNumber,
    this.onRemove,
    this.removeLabel,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;

    return ListenableBuilder(
      listenable: dl,
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final isCurrent = audio.currentTrack?.id == track.id;
        final liked = lib.isLiked(track.id);
        final downloaded = dl.isDownloaded(track.id);
        final downloading = dl.isDownloading(track.id);
        final progress = dl.progressFor(track.id);

        return SonicSwipeTrackRow(
          enabled: !compact,
          rightLabel: 'Add to Queue',
          leftLabel: 'Remove',
          onRightSwipe: () {
            audio.addToQueueEnd(track);
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text('Added "${track.title}" to queue'),
                    action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () => audio.removeTrackFromQueue(track.id),
                    ),
                    duration: const Duration(seconds: 2),
                  ),
                );
            }
          },
          onLeftSwipe: () {
            final removed = audio.removeTrackFromQueue(track.id);
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      removed
                          ? 'Removed "${track.title}" from queue'
                          : '"${track.title}" is not in Up Next queue',
                    ),
                    action: removed
                        ? SnackBarAction(
                            label: 'Undo',
                            onPressed: () => audio.addToQueueEnd(track),
                          )
                        : null,
                    duration: const Duration(seconds: 2),
                  ),
                );
            }
          },
          child: InkWell(
          onTap: () => audio.playTrack(track, queue: queue),
          onLongPress: () => showTrackOptionsSheet(
            context,
            track,
            onRemove: onRemove,
            removeLabel: removeLabel,
          ),
          borderRadius: BorderRadius.circular(p.isRetro ? 0 : 12),
          child: Container(
            margin: EdgeInsets.symmetric(
              horizontal: compact ? 0 : 16,
              vertical: 2,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 8,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: isCurrent
                  ? p.accent.withValues(alpha: p.isDark ? 0.10 : 0.16)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 12),
              border: isCurrent && p.isRetro
                  ? Border.all(color: p.accent, width: 1.5)
                  : null,
            ),
            child: Row(
              children: [
                if (trackNumber != null)
                  SizedBox(
                    width: 26,
                    child: Text(
                      trackNumber.toString().padLeft(2, '0'),
                      style: p.label(
                        11.5,
                        color: isCurrent ? p.accent : p.textSecondary,
                      ),
                    ),
                  ),
                Container(
                  decoration: p.isRetro
                      ? BoxDecoration(
                          border: Border.all(
                            color: isCurrent ? p.accent : p.border,
                            width: 1.5,
                          ),
                        )
                      : null,
                  child: ArtworkImage(
                    url: track.thumbnailUrl,
                    width: 50,
                    height: 50,
                    borderRadius: ThemeManager.instance.themeKey == 'sunset' ? 999 : (ThemeManager.instance.themeKey == 'gaming' ? 4 : p.thumbRadius),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: p.body(
                          14.5,
                          color: isCurrent ? p.accent : p.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (downloading) ...[
                            SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                value: (progress != null && progress > 0.05)
                                    ? progress
                                    : null,
                                strokeWidth: 1.8,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 5),
                          ] else if (downloaded) ...[
                            Icon(
                              Icons.download_done_rounded,
                              color: p.accent,
                              size: 13,
                            ),
                            const SizedBox(width: 4),
                          ],
                          if (liked) ...[
                            Icon(
                              Icons.favorite_rounded,
                              color: p.accent,
                              size: 11,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.body(12, color: p.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 6),
                  Text(
                    formatTrackDuration(track.duration),
                    style: p.body(
                      11,
                      color: p.textSecondary.withValues(alpha: 0.75),
                    ),
                  ),
                ],
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: p.textSecondary,
                    size: 19,
                  ),
                  onPressed: () => showTrackOptionsSheet(
                    context,
                    track,
                    onRemove: onRemove,
                    removeLabel: removeLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
        );
      },
    );
  }
}

class MiniPlayerBar extends StatefulWidget {
  const MiniPlayerBar({super.key});

  @override
  State<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends State<MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapCtrl;
  double _dragDx = 0.0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        setState(() => _dragDx = _snapCtrl.value);
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack([double velocity = 0.0]) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 380.0, damping: 28.0),
      _dragDx,
      0.0,
      velocity.clamp(-1200.0, 1200.0),
    );
    _snapCtrl.animateWith(sim);
    _armed = false;
  }

  void _openDeck(BuildContext context, bool isPod) {
    Navigator.push(
      context,
      sonicPlayerRoute(
        isPod ? const PodcastDeckScreen() : const PlayerScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge([audio, ThemeManager.instance]),
      builder: (context, _) {
        final isPod = audio.isPodcastMode && audio.currentEpisode != null;
        final track = audio.currentTrack;
        final episode = audio.currentEpisode;
        if (!isPod && track == null) return const SizedBox.shrink();

        final p = ThemeManager.instance.palette;
        final title = isPod ? episode!.title : track!.title;
        final subtitle = isPod ? episode!.showTitle : track!.artist;
        final artUrl = isPod ? episode!.artworkUrl : track!.thumbnailUrl;
        final fallbackDur = isPod ? episode!.duration : track!.duration;

        return GestureDetector(
          onTap: () => _openDeck(context, isPod),
          onDoubleTap: () {
            HapticFeedback.lightImpact();
            audio.togglePlayPause();
          },
          onHorizontalDragUpdate: (d) {
            if (_snapCtrl.isAnimating) _snapCtrl.stop();
            final next = (_dragDx + d.delta.dx * 0.88).clamp(-90.0, 90.0);
            final nowArmed = next.abs() >= 52.0;
            if (nowArmed && !_armed) HapticFeedback.selectionClick();
            _armed = nowArmed;
            _snapCtrl.value = next;
            setState(() => _dragDx = next);
          },
          onHorizontalDragEnd: (details) {
            final vx = details.primaryVelocity ?? 0.0;
            if (_dragDx <= -52 || vx < -320) {
              HapticFeedback.mediumImpact();
              if (isPod) {
                audio.seekRelative(const Duration(seconds: 30));
              } else if (audio.hasNext) {
                audio.playNext();
              }
            } else if (_dragDx >= 52 || vx > 320) {
              HapticFeedback.mediumImpact();
              if (isPod) {
                audio.seekRelative(const Duration(seconds: -15));
              } else {
                audio.playPrevious();
              }
            }
            _springBack(vx * 0.14);
          },
          onHorizontalDragCancel: _springBack,
          onVerticalDragEnd: (details) {
            final vy = details.primaryVelocity ?? 0.0;
            if (vy < -260) {
              HapticFeedback.lightImpact();
              _openDeck(context, isPod);
            } else if (vy > 300 && audio.player.playing) {
              HapticFeedback.lightImpact();
              audio.togglePlayPause();
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            decoration: p.isRetro
                ? p.box(color: p.card, highlightBorder: true)
                : BoxDecoration(
                    color: p.isVibrant ? null : p.surface,
                    gradient: p.isVibrant
                        ? LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              Color.lerp(p.dynamicSurface, Colors.black, 0.15)!,
                              Color.lerp(
                                p.dynamicSecondary,
                                Colors.black,
                                0.15,
                              )!,
                            ],
                          )
                        : null,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: p.isVibrant
                          ? Colors.white.withValues(alpha: 0.22)
                          : Colors.white.withValues(alpha: 0.10),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                    child: Row(
                      children: [
                        Container(
                          decoration: p.isRetro
                              ? BoxDecoration(
                                  border:
                                      Border.all(color: p.border, width: 1.5),
                                )
                              : null,
                          child: ArtworkImage(
                            url: artUrl,
                            width: 44,
                            height: 44,
                            borderRadius: p.isRetro ? 0 : 9,
                            fallbackIcon: isPod
                                ? Icons.podcasts_rounded
                                : Icons.music_note_rounded,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: ClipRect(
                            child: Transform.translate(
                              offset: Offset(_dragDx * 0.60, 0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      if (isPod || audio.isDjMode) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          margin:
                                              const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            color: p.accent,
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 4,
                                            ),
                                          ),
                                          child: Text(
                                            isPod ? 'POD' : 'DJ',
                                            style: p.label(
                                              8.5,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ),
                                      ],
                                      Expanded(
                                        child: Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: p.body(
                                            13.5,
                                            color: p.textPrimary,
                                            weight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    audio.lastError != null
                                        ? 'Error: ${audio.lastError}'
                                        : subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(
                                      11.5,
                                      color: audio.lastError != null
                                          ? Colors.redAccent
                                          : p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (p.isRetro)
                          StreamBuilder<bool>(
                            stream: audio.player.playingStream,
                            builder: (_, snap) {
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: RetroEqualizerBars(
                                  isPlaying: snap.data ?? false,
                                  barCount: 4,
                                  height: 16,
                                  barWidth: 3.2,
                                  baseColor: p.accentSecondary,
                                  peakColor: p.accent,
                                ),
                              );
                            },
                          ),
                        if (audio.isLoadingTrack)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: p.accent,
                              ),
                            ),
                          )
                        else
                          StreamBuilder<bool>(
                            stream: audio.player.playingStream,
                            builder: (_, snap) {
                              final playing = snap.data ?? false;
                              return IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: p.textPrimary,
                                  size: 28,
                                ),
                                onPressed: audio.togglePlayPause,
                              );
                            },
                          ),
                        if (isPod)
                          IconButton(
                            tooltip: 'Forward 30s',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.forward_30_rounded,
                              color: p.textSecondary,
                              size: 23,
                            ),
                            onPressed: () => audio.seekRelative(
                              const Duration(seconds: 30),
                            ),
                          )
                        else if (audio.hasNext)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.skip_next_rounded,
                              color: p.textSecondary,
                              size: 24,
                            ),
                            onPressed: audio.playNext,
                          ),
                      ],
                    ),
                  ),
                  StreamBuilder<Duration>(
                    stream: audio.player.positionStream,
                    builder: (_, snap) {
                      final pos = snap.data ?? Duration.zero;
                      final total = audio.player.duration ?? fallbackDur;
                      final progress = total.inMilliseconds > 0
                          ? (pos.inMilliseconds / total.inMilliseconds)
                              .clamp(0.0, 1.0)
                          : 0.0;
                      if (p.isRetro) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                          child: RetroBlockProgressBar(
                            progress: progress,
                            blockCount: 28,
                            height: 4.5,
                            activeColor: p.accent,
                            inactiveColor: const Color(0xFF101216),
                          ),
                        );
                      }
                      return LinearProgressIndicator(
                        value: progress,
                        minHeight: 2.5,
                        backgroundColor: Colors.white.withValues(alpha: 0.14),
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> showAddToPlaylistSheet(BuildContext context, Track track) async {
  final lib = LibraryManager.instance;

  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return ListenableBuilder(
        listenable: Listenable.merge([lib, ThemeManager.instance]),
        builder: (context, _) {
          final p = ThemeManager.instance.palette;
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(p.isRetro ? 0 : 24),
              ),
              border: p.isRetro
                  ? Border(
                      top: BorderSide(color: p.accent, width: 2.5),
                      left: BorderSide(color: p.border, width: 2.5),
                      right: BorderSide(color: p.border, width: 2.5),
                    )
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
                const SizedBox(height: 14),
                Text('Add to Playlist', style: p.heading(18)),
                const SizedBox(height: 14),
                Center(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 24),
                      ),
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final created = await showCreatePlaylistDialog(
                        context,
                        initialTrack: track,
                      );
                      if (created != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Added to "${created.name}"'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: Text(
                      'New Playlist',
                      style: p.label(13, color: Colors.black),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: lib.playlists.length,
                    itemBuilder: (_, index) {
                      final pl = lib.playlists[index];
                      final alreadyIn = pl.tracks.any((t) => t.id == track.id);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CrateCoverArt(
                          tracks: pl.tracks,
                          size: 48,
                          borderRadius: ThemeManager.instance.themeKey == 'sunset' ? 999 : (ThemeManager.instance.themeKey == 'gaming' ? 4 : p.thumbRadius),
                          fallbackIcon: Icons.album_rounded,
                          fallbackGradient: [p.accent, p.accentSecondary],
                        ),
                        title: Text(
                          pl.name,
                          style: p.body(15, weight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${pl.tracks.length} songs',
                          style: p.body(12, color: p.textSecondary),
                        ),
                        trailing: Icon(
                          alreadyIn
                              ? Icons.check_circle_rounded
                              : Icons.add_circle_outline_rounded,
                          color: alreadyIn ? p.accent : p.textSecondary,
                        ),
                        onTap: () async {
                          final added =
                              await lib.addTrackToPlaylist(pl.id, track);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  added
                                      ? 'Added to "${pl.name}"'
                                      : 'Already in "${pl.name}"',
                                ),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          }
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
}

Future<SonicPlaylist?> showCreatePlaylistDialog(
  BuildContext context, {
  Track? initialTrack,
}) async {
  final controller = TextEditingController();
  final p = ThemeManager.instance.palette;

  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 18),
        side: p.isRetro
            ? BorderSide(color: p.accent, width: 2)
            : BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      title: Text('New Playlist', style: p.heading(18)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: p.body(15),
        decoration: InputDecoration(
          hintText: 'Night Drive, Gym, Study...',
          hintStyle: p.body(14, color: p.textSecondary.withValues(alpha: 0.6)),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: p.textSecondary.withValues(alpha: 0.3)),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: p.accent, width: 2),
          ),
        ),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text('Cancel', style: p.label(13, color: p.textSecondary)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.accent,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 20),
            ),
          ),
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: Text('Create', style: p.label(13, color: Colors.black)),
        ),
      ],
    ),
  );

  if (name == null || name.trim().isEmpty) return null;
  return LibraryManager.instance.createPlaylist(
    name,
    initialTrack: initialTrack,
  );
}

Future<void> showThemePickerSheet(BuildContext context) async {
  final options = <({
    SonicThemeType mode,
    String title,
    String sub,
    Color swatch,
  })>[
    (mode: SonicThemeType.dark, title: 'Midnight Dark', sub: 'Sleek dark studio interface', swatch: const Color(0xFF1DB954)),
    (mode: SonicThemeType.vibrant, title: 'Dynamic Vibrant', sub: 'Artwork-reactive ambient glow', swatch: const Color(0xFFE040FB)),
    (mode: SonicThemeType.retro, title: 'Retro Hi-Fi', sub: 'CRT scanlines & cassette deck', swatch: const Color(0xFFFF9800)),
    (mode: SonicThemeType.gaming, title: 'Cyber Gaming', sub: 'Obsidian RGB cockpit & neon accents', swatch: const Color(0xFF00FF88)),
    (mode: SonicThemeType.oled, title: 'Midnight OLED', sub: 'True pitch-black AMOLED & ice cyan', swatch: const Color(0xFF38BDF8)),
    (mode: SonicThemeType.sunset, title: 'Sunset Lo-Fi', sub: 'Twilight plum & golden amber', swatch: const Color(0xFFFFB74D)),
  ];

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return ListenableBuilder(
        listenable: ThemeManager.instance,
        builder: (_, _) {
          final tm = ThemeManager.instance;
          final p = tm.palette;
          return Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.80,
            ),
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
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Appearance & Updates', style: p.heading(20)),
                  const SizedBox(height: 10),
                  ...options.map((opt) {
                    final active = tm.currentType == opt.mode;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: opt.swatch,
                          borderRadius: BorderRadius.circular(
                            p.isRetro ? 0 : 10,
                          ),
                          border: Border.all(
                            color: active
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.2),
                            width: active ? 2 : 1,
                          ),
                        ),
                        child: active
                            ? const Icon(
                                Icons.check_rounded,
                                color: Colors.black,
                                size: 20,
                              )
                            : null,
                      ),
                      title: Text(
                        opt.title,
                        style: p.body(
                          14.5,
                          color: active ? p.accent : p.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        opt.sub,
                        style: p.body(12, color: p.textSecondary),
                      ),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        tm.setTheme(opt.mode);
                        Navigator.pop(ctx);
                      },
                    );
                  }),
                  const Divider(height: 20),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.system_update_rounded,
                      color: p.accent,
                      size: 26,
                    ),
                    title: Text(
                      'Check for Updates',
                      style: p.body(14.5, weight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      'Check GitHub for the latest Sonic release',
                      style: p.body(12, color: p.textSecondary),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      UpdateManager.instance.checkForUpdates(
                        context,
                        manual: true,
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
