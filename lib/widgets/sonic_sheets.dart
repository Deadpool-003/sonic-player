import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../screens/player_screen.dart';
import 'sonic_gestures.dart';
import '../screens/podcast_deck_screen.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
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
        maxChildSize: 0.92,
        expand: false,
        builder: (context, _) {
          return ListenableBuilder(
            listenable: Listenable.merge([
              AudioManager.instance,
              ThemeManager.instance,
            ]),
            builder: (context, _) {
              final audio = AudioManager.instance;
              final p = ThemeManager.instance.palette;
              final current = audio.currentTrack;
              final upcoming = audio.upcomingQueue;

              return Container(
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
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                      child: Row(
                        children: [
                          Text('Up Next', style: p.heading(20)),
                          const Spacer(),
                          if (upcoming.isNotEmpty)
                            TextButton(
                              onPressed: audio.clearUpcoming,
                              child: Text(
                                'Clear',
                                style: p.label(12.5, color: p.textSecondary),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (audio.isDjMode)
                      Container(
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: p.box(
                          color: p.card,
                          highlightBorder: true,
                          glass: !p.isRetro,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.auto_awesome_rounded,
                              color: p.accent,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    audio.djVibeTitle ?? 'Sonic DJ',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.label(13, color: p.accent),
                                  ),
                                  if (audio.djVibeSubtitle != null)
                                    Text(
                                      audio.djVibeSubtitle!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: p.body(11.5, color: p.textSecondary),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: p.accent,
                                foregroundColor: Colors.black,
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    p.isRetro ? 0 : 18,
                                  ),
                                ),
                              ),
                              onPressed: audio.isLoadingDj
                                  ? null
                                  : audio.switchDjVibe,
                              child: audio.isLoadingDj
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : Text(
                                      'Switch Vibe',
                                      style: p.label(11.5, color: Colors.black),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    if (current != null)
                      Container(
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        padding: const EdgeInsets.all(10),
                        decoration: p.box(
                          color: p.background,
                          radius: p.isRetro ? 0 : 12,
                          glass: !p.isRetro,
                        ),
                        child: Row(
                          children: [
                            ArtworkImage(
                              url: current.thumbnailUrl,
                              width: 44,
                              height: 44,
                              borderRadius: p.thumbRadius,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'NOW PLAYING',
                                    style: p.label(10, color: p.accent),
                                  ),
                                  Text(
                                    current.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(14, weight: FontWeight.w700),
                                  ),
                                  Text(
                                    current.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(12, color: p.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 14, 6),
                      child: Row(
                        children: [
                          Icon(
                            Icons.all_inclusive_rounded,
                            color: audio.autoRadioEnabled
                                ? p.accent
                                : p.textSecondary,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Auto-Radio (keep similar songs playing)',
                              style: p.body(12.5, color: p.textSecondary),
                            ),
                          ),
                          Switch(
                            value: audio.autoRadioEnabled,
                            activeThumbColor: p.accent,
                            onChanged: (_) => audio.toggleAutoRadio(),
                          ),
                        ],
                      ),
                    ),
                    Divider(
                      height: 1,
                      color: p.isRetro
                          ? p.border.withValues(alpha: 0.5)
                          : Colors.white.withValues(alpha: 0.08),
                    ),
                    Expanded(
                      child: upcoming.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  audio.autoRadioEnabled
                                      ? 'Related tracks will auto-queue as this song wraps up.'
                                      : 'Queue is empty. Tap the menu on any song to queue it next.',
                                  textAlign: TextAlign.center,
                                  style: p.body(13.5, color: p.textSecondary),
                                ),
                              ),
                            )
                          : ReorderableListView.builder(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              buildDefaultDragHandles: false,
                              itemCount: upcoming.length,
                              onReorder: audio.reorderUpcoming,
                              proxyDecorator: (child, index, animation) {
                                return Material(
                                  color: p.surface,
                                  elevation: 6,
                                  child: child,
                                );
                              },
                              itemBuilder: (context, idx) {
                                final track = upcoming[idx];
                                return ListTile(
                                  key: ValueKey('q_${track.id}_$idx'),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 2,
                                  ),
                                  leading: ArtworkImage(
                                    url: track.thumbnailUrl,
                                    width: 44,
                                    height: 44,
                                    borderRadius: p.thumbRadius,
                                  ),
                                  title: Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(14, weight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(12, color: p.textSecondary),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: Icon(
                                          Icons.close_rounded,
                                          color: p.textSecondary,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            audio.removeUpcomingAt(idx),
                                      ),
                                      ReorderableDragStartListener(
                                        index: idx,
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: Icon(
                                            Icons.drag_handle_rounded,
                                            color: p.textSecondary,
                                            size: 20,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  onTap: () => audio.jumpToUpcoming(idx),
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

Future<void> showThemePickerSheet(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return ListenableBuilder(
        listenable: ThemeManager.instance,
        builder: (context, _) {
          final p = ThemeManager.instance.palette;
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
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
                        color: Colors.white.withValues(alpha: 0.14),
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
                Text('Theme', style: p.heading(20)),
                const SizedBox(height: 14),
                ...SonicThemeType.values.map((type) {
                  final opt = ThemeManager.instance.paletteFor(type);
                  final selected = ThemeManager.instance.currentType == type;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: GestureDetector(
                      onTap: () => ThemeManager.instance.setTheme(type),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: opt.isVibrant ? null : opt.background,
                          gradient: opt.isVibrant
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    opt.dynamicSurface,
                                    opt.dynamicSecondary,
                                  ],
                                )
                              : null,
                          borderRadius: BorderRadius.circular(
                            opt.isRetro ? 0 : 14,
                          ),
                          border: Border.all(
                            color: selected
                                ? opt.accent
                                : (opt.isRetro
                                    ? opt.border
                                    : Colors.white.withValues(alpha: 0.14)),
                            width: selected ? 2.0 : (opt.isRetro ? 2.0 : 1.0),
                          ),
                          boxShadow: opt.pixelShadow,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: opt.isRetro
                                    ? opt.card
                                    : (opt.isVibrant
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : Colors.white),
                                borderRadius: BorderRadius.circular(
                                  opt.isRetro ? 0 : 10,
                                ),
                                border: opt.isRetro
                                    ? Border.all(color: opt.accent, width: 2)
                                    : null,
                              ),
                              child: Icon(
                                opt.isRetro
                                    ? Icons.equalizer_rounded
                                    : opt.isVibrant
                                        ? Icons.auto_awesome_rounded
                                        : Icons.dark_mode_rounded,
                                color: opt.isRetro
                                    ? opt.accent
                                    : (opt.isVibrant
                                        ? Colors.white
                                        : Colors.black),
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(opt.name, style: opt.heading(15)),
                                  const SizedBox(height: 3),
                                  Text(
                                    opt.tagline,
                                    style: opt.body(
                                      12,
                                      color: opt.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(
                                Icons.check_circle_rounded,
                                color: opt.accent,
                                size: 22,
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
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
                          borderRadius: p.thumbRadius,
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
                      borderRadius: p.thumbRadius,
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
          onRightSwipe: () {
            audio.addToQueueEnd(track);
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text('Added "${track.title}" to queue'),
                    duration: const Duration(seconds: 1),
                  ),
                );
            }
          },
          onLeftSwipe: () {
            final removedFromQueue = audio.removeTrackFromQueue(track.id);
            if (removedFromQueue) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: Text('Removed "${track.title}" from queue'),
                      action: SnackBarAction(
                        label: 'Undo',
                        onPressed: () => audio.addToQueueEnd(track),
                      ),
                      duration: const Duration(seconds: 2),
                    ),
                  );
              }
            } else if (liked) {
              lib.toggleLike(track);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: Text('Removed "${track.title}" from Liked'),
                      action: SnackBarAction(
                        label: 'Undo',
                        onPressed: () => lib.toggleLike(track),
                      ),
                      duration: const Duration(seconds: 2),
                    ),
                  );
              }
            } else if (context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('Track is not in queue'),
                    duration: Duration(seconds: 1),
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
                    borderRadius: p.thumbRadius,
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
  Animation<double>? _snapAnim;
  double _dragDx = 0.0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        if (_snapAnim != null) setState(() => _dragDx = _snapAnim!.value);
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack() {
    _snapAnim = Tween<double>(begin: _dragDx, end: 0.0).animate(
      CurvedAnimation(parent: _snapCtrl, curve: Curves.easeOutBack),
    );
    _snapCtrl.forward(from: 0.0);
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
          onHorizontalDragUpdate: (d) {
            if (_snapCtrl.isAnimating) _snapCtrl.stop();
            final next = (_dragDx + d.delta.dx * 0.85).clamp(-86.0, 86.0);
            final nowArmed = next.abs() >= 54.0;
            if (nowArmed && !_armed) HapticFeedback.selectionClick();
            _armed = nowArmed;
            setState(() => _dragDx = next);
          },
          onHorizontalDragEnd: (details) {
            final vx = details.primaryVelocity ?? 0;
            if (_dragDx <= -54 || vx < -320) {
              HapticFeedback.mediumImpact();
              if (isPod) {
                audio.seekRelative(const Duration(seconds: 30));
              } else if (audio.hasNext) {
                audio.playNext();
              }
            } else if (_dragDx >= 54 || vx > 320) {
              HapticFeedback.mediumImpact();
              if (isPod) {
                audio.seekRelative(const Duration(seconds: -15));
              } else {
                audio.playPrevious();
              }
            }
            _springBack();
          },
          onHorizontalDragCancel: _springBack,
          onVerticalDragEnd: (details) {
            final vy = details.primaryVelocity ?? 0;
            if (vy < -280) {
              HapticFeedback.lightImpact();
              _openDeck(context, isPod);
            } else if (vy > 320 && audio.player.playing) {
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
                              offset: Offset(_dragDx * 0.55, 0),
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
