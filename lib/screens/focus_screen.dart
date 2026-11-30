import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/focus_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';
import 'playlist_transfer_screen.dart';

class FocusScreen extends StatefulWidget {
  const FocusScreen({super.key});

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> {
  @override
  void initState() {
    super.initState();
    SonicFocusManager.instance.init();
  }

  List<_ResolvedFocusPlaylist> _resolvePinnedPlaylists(
    SonicFocusManager focus,
    LibraryManager lib,
    DownloadManager dl,
    SonicThemePalette p,
  ) {
    final List<_ResolvedFocusPlaylist> out = [];
    for (final key in focus.pinnedPlaylistIds) {
      if (key == SonicFocusManager.likedKey) {
        out.add(
          _ResolvedFocusPlaylist(
            key: key,
            title: 'Liked Songs',
            tracks: lib.likedTracks,
            icon: Icons.favorite_rounded,
            gradient: [p.accent, p.accentSecondary],
          ),
        );
      } else if (key == SonicFocusManager.downloadsKey) {
        out.add(
          _ResolvedFocusPlaylist(
            key: key,
            title: 'Offline Downloads',
            tracks: dl.downloadedTracks,
            icon: Icons.download_done_rounded,
            gradient: [p.accentSecondary, p.dynamicSurface],
          ),
        );
      } else {
        final pl = lib.getPlaylistById(key);
        if (pl != null) {
          out.add(
            _ResolvedFocusPlaylist(
              key: key,
              title: pl.name,
              tracks: pl.tracks,
              icon: Icons.queue_music_rounded,
              gradient: [p.accent, p.surface],
            ),
          );
        }
      }
    }
    return out;
  }

  Future<void> _playFocusPlaylist(
    _ResolvedFocusPlaylist item, {
    bool shuffle = false,
  }) async {
    if (item.tracks.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"${item.title}" has no songs yet. Add tracks from Search or Import first.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    await SonicFocusManager.instance.playCustomPlaylist(
      item.key,
      item.tracks,
      shuffle: shuffle,
    );
  }

  Future<void> _showAddFocusPlaylistSheet(BuildContext context) async {
    final focus = SonicFocusManager.instance;
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return ListenableBuilder(
          listenable: Listenable.merge([focus, lib, dl, ThemeManager.instance]),
          builder: (context, _) {
            final p = ThemeManager.instance.palette;
            final allOptions = <_ResolvedFocusPlaylist>[
              _ResolvedFocusPlaylist(
                key: SonicFocusManager.downloadsKey,
                title: 'Offline Downloads',
                tracks: dl.downloadedTracks,
                icon: Icons.download_done_rounded,
                gradient: [p.accentSecondary, p.dynamicSurface],
              ),
              _ResolvedFocusPlaylist(
                key: SonicFocusManager.likedKey,
                title: 'Liked Songs',
                tracks: lib.likedTracks,
                icon: Icons.favorite_rounded,
                gradient: [p.accent, p.accentSecondary],
              ),
              ...lib.playlists.map(
                (pl) => _ResolvedFocusPlaylist(
                  key: pl.id,
                  title: pl.name,
                  tracks: pl.tracks,
                  icon: Icons.album_rounded,
                  gradient: [p.accent, p.surface],
                ),
              ),
            ];

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.78,
              ),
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
                  Text('Add Playlist to Focus', style: p.heading(19)),
                  const SizedBox(height: 4),
                  Text(
                    'Pin any playlist for one-tap playback during study sessions.',
                    style: p.body(12, color: p.textSecondary),
                  ),
                  const SizedBox(height: 14),

                  // Quick Actions: Import External or Create New
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                p.isRetro ? 0 : 999,
                              ),
                            ),
                          ),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            final created =
                                await showCreatePlaylistDialog(context);
                            if (created != null) {
                              await focus.pinPlaylist(created.id);
                            }
                          },
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(
                            'New Playlist',
                            style: p.label(11.5, color: Colors.black),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: p.textPrimary,
                            side: BorderSide(
                              color: p.isRetro
                                  ? p.border
                                  : Colors.white.withValues(alpha: 0.2),
                              width: p.isRetro ? 2 : 1,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                p.isRetro ? 0 : 999,
                              ),
                            ),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const PlaylistTransferScreen(),
                              ),
                            );
                          },
                          icon: Icon(
                            Icons.sync_alt_rounded,
                            color: p.accent,
                            size: 17,
                          ),
                          label: Text('Import Link', style: p.label(11.5)),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: allOptions.length,
                      itemBuilder: (_, idx) {
                        final item = allOptions[idx];
                        final pinned = focus.isPinned(item.key);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CrateCoverArt(
                            tracks: item.tracks,
                            size: 46,
                            borderRadius: p.thumbRadius,
                            fallbackIcon: item.icon,
                            fallbackGradient: item.gradient,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: p.body(14.5, weight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${item.tracks.length} songs',
                            style: p.body(12, color: p.textSecondary),
                          ),
                          trailing: Icon(
                            pinned
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_outline_rounded,
                            color: pinned ? p.accent : p.textSecondary,
                          ),
                          onTap: () => focus.togglePinnedPlaylist(item.key),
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

  @override
  Widget build(BuildContext context) {
    final focus = SonicFocusManager.instance;
    final audio = AudioManager.instance;
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;

    return ListenableBuilder(
      listenable:
          Listenable.merge([focus, audio, lib, dl, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final track = audio.currentTrack;
        final pinnedPlaylists = _resolvePinnedPlaylists(focus, lib, dl, p);

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text(
              p.isRetro ? 'FOCUS DECK' : 'Student Focus',
              style: p.heading(20),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: p.box(
                      color: p.surface,
                      radius: p.isRetro ? 0 : 999,
                      glass: true,
                    ),
                    child: Text(
                      '${focus.completedSessions} done',
                      style: p.label(11, color: p.accent),
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: SonicThemeBackdrop(
            background: p.background,
            primaryGlow: p.dynamicSurface,
            secondaryGlow: p.dynamicSecondary,
            isVibrant: p.isVibrant,
            child: Stack(
              children: [
                ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    // Preset Selector Row
                    Row(
                      children: SonicFocusManager.presets.map((preset) {
                        final selected = focus.preset.name == preset.name;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: GestureDetector(
                              onTap: () => focus.selectPreset(preset),
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                decoration: BoxDecoration(
                                  color: selected ? p.accent : p.surface,
                                  borderRadius: BorderRadius.circular(
                                    p.isRetro ? 0 : 12,
                                  ),
                                  border: Border.all(
                                    color: selected
                                        ? p.accent
                                        : (p.isRetro
                                            ? p.border
                                            : Colors.white
                                                .withValues(alpha: 0.1)),
                                    width: p.isRetro ? 2 : 1,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      preset.name,
                                      style: p.label(
                                        11.5,
                                        color: selected
                                            ? Colors.black
                                            : p.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${preset.focusMinutes}/${preset.breakMinutes}m',
                                      style: p.body(
                                        10.5,
                                        color: selected
                                            ? Colors.black87
                                            : p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 26),

                    // Central Countdown Ring
                    Center(
                      child: SizedBox(
                        width: 224,
                        height: 224,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 224,
                              height: 224,
                              child: CircularProgressIndicator(
                                value: focus.progress,
                                strokeWidth: p.isRetro ? 10 : 8,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.12),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  focus.isBreak ? p.accentSecondary : p.accent,
                                ),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  focus.isBreak ? 'BREAK TIME' : 'FOCUS BLOCK',
                                  style: p.label(
                                    11,
                                    color: focus.isBreak
                                        ? p.accentSecondary
                                        : p.accent,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  focus.formattedTime,
                                  style: p.heading(44),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  focus.isRunning ? 'Stay locked in' : 'Ready',
                                  style: p.body(12, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 22),

                    // Timer Controls
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Reset Timer',
                          icon: Icon(
                            Icons.refresh_rounded,
                            color: p.textSecondary,
                            size: 26,
                          ),
                          onPressed: focus.reset,
                        ),
                        const SizedBox(width: 14),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                p.isRetro ? 0 : 999,
                              ),
                            ),
                          ),
                          onPressed: focus.toggleStartPause,
                          icon: Icon(
                            focus.isRunning
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 24,
                          ),
                          label: Text(
                            focus.isRunning ? 'Pause' : 'Start Session',
                            style: p.label(13.5, color: Colors.black),
                          ),
                        ),
                        const SizedBox(width: 14),
                        IconButton(
                          tooltip: 'Switch Focus / Break',
                          icon: Icon(
                            Icons.skip_next_rounded,
                            color: p.textSecondary,
                            size: 28,
                          ),
                          onPressed: focus.skipPhase,
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // Auto-pause on break toggle
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      decoration:
                          p.box(color: p.surface, radius: 14, glass: true),
                      child: Row(
                        children: [
                          Icon(
                            Icons.notifications_paused_rounded,
                            color: p.accent,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Auto-pause music when break starts',
                              style: p.body(13, weight: FontWeight.w600),
                            ),
                          ),
                          Switch(
                            value: focus.pauseMusicOnBreak,
                            activeThumbColor: p.accent,
                            onChanged: (_) => focus.togglePauseMusicOnBreak(),
                          ),
                        ],
                      ),
                    ),

                    // Compact Now Playing Strip
                    if (track != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: p.box(
                          color: p.surface,
                          radius: 14,
                          glass: true,
                        ),
                        child: Row(
                          children: [
                            ArtworkImage(
                              url: track.thumbnailUrl,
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
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(13.5, weight: FontWeight.w700),
                                  ),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: p.body(11.5, color: p.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            StreamBuilder<bool>(
                              stream: audio.player.playingStream,
                              builder: (_, snap) {
                                final playing = snap.data ?? false;
                                return IconButton(
                                  icon: Icon(
                                    playing
                                        ? Icons.pause_circle_filled_rounded
                                        : Icons.play_circle_filled_rounded,
                                    color: p.accent,
                                    size: 34,
                                  ),
                                  onPressed: audio.togglePlayPause,
                                );
                              },
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.skip_next_rounded,
                                color: p.textSecondary,
                                size: 24,
                              ),
                              onPressed: audio.hasNext ? audio.playNext : null,
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 24),

                    // Default 4 Study Soundscapes
                    Text('Study Soundscapes', style: p.heading(18)),
                    const SizedBox(height: 10),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: SonicFocusManager.soundscapes.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisExtent: 86,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                      ),
                      itemBuilder: (context, index) {
                        final scape = SonicFocusManager.soundscapes[index];
                        final loading = focus.loadingSoundscape == scape.title;
                        return GestureDetector(
                          onTap: () => focus.playSoundscape(scape),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: p.box(
                              color: p.surface,
                              radius: 14,
                              highlightBorder: loading,
                              glass: true,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        scape.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: p.body(
                                          13,
                                          weight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    if (loading)
                                      SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: p.accent,
                                        ),
                                      )
                                    else
                                      Icon(
                                        Icons.play_arrow_rounded,
                                        color: p.accent,
                                        size: 18,
                                      ),
                                  ],
                                ),
                                const Spacer(),
                                Text(
                                  scape.subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(11, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),

                    const SizedBox(height: 24),

                    // User's Custom Focus Playlists + Add Button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Your Focus Playlists', style: p.heading(18)),
                        FilledButton.icon(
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
                          onPressed: () => _showAddFocusPlaylistSheet(context),
                          icon: const Icon(Icons.add_rounded, size: 17),
                          label: Text(
                            'Add',
                            style: p.label(11.5, color: Colors.black),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (pinnedPlaylists.isEmpty)
                      GestureDetector(
                        onTap: () => _showAddFocusPlaylistSheet(context),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: p.box(
                            color: p.surface,
                            radius: 14,
                            glass: true,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: p.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(
                                    p.isRetro ? 0 : 12,
                                  ),
                                ),
                                child: Icon(
                                  Icons.playlist_add_rounded,
                                  color: p.accent,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Add your own study playlist',
                                      style: p.body(14, weight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Pin Library playlists, Offline Downloads, or Liked Songs here.',
                                      style:
                                          p.body(11.5, color: p.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: p.textSecondary,
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      ...pinnedPlaylists.map((item) {
                        final isActive =
                            focus.activeFocusPlaylistKey == item.key;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: p.box(
                            color: p.surface,
                            radius: 14,
                            highlightBorder: isActive,
                            glass: true,
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              p.isRetro ? 0 : 14,
                            ),
                            onTap: () => _playFocusPlaylist(item),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                children: [
                                  CrateCoverArt(
                                    tracks: item.tracks,
                                    size: 50,
                                    borderRadius: p.thumbRadius,
                                    fallbackIcon: item.icon,
                                    fallbackGradient: item.gradient,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: p.body(
                                            14,
                                            color: isActive
                                                ? p.accent
                                                : p.textPrimary,
                                            weight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${item.tracks.length} songs',
                                          style: p.body(
                                            11.5,
                                            color: p.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Shuffle playlist',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.shuffle_rounded,
                                      color: p.textSecondary,
                                      size: 20,
                                    ),
                                    onPressed: () => _playFocusPlaylist(
                                      item,
                                      shuffle: true,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Play playlist',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.play_circle_fill_rounded,
                                      color: p.accent,
                                      size: 30,
                                    ),
                                    onPressed: () => _playFocusPlaylist(item),
                                  ),
                                  IconButton(
                                    tooltip: 'Unpin from Focus',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.close_rounded,
                                      color: p.textSecondary,
                                      size: 18,
                                    ),
                                    onPressed: () =>
                                        focus.removePinnedPlaylist(item.key),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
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

class _ResolvedFocusPlaylist {
  final String key;
  final String title;
  final List<Track> tracks;
  final IconData icon;
  final List<Color> gradient;

  const _ResolvedFocusPlaylist({
    required this.key,
    required this.title,
    required this.tracks,
    required this.icon,
    required this.gradient,
  });
}
