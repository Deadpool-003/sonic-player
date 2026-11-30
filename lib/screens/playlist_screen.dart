import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';

class PlaylistScreen extends StatefulWidget {
  final String title;
  final String subtitle;
  final String? playlistId;
  final bool isLikedCollection;
  final bool isRecentCollection;
  final bool isDownloadsCollection;

  const PlaylistScreen({
    super.key,
    required this.title,
    required this.subtitle,
    this.playlistId,
    this.isLikedCollection = false,
    this.isRecentCollection = false,
    this.isDownloadsCollection = false,
  });

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  bool _batchDownloading = false;

  List<Track> _resolveTracks(LibraryManager lib, DownloadManager dl) {
    if (widget.isDownloadsCollection) return dl.downloadedTracks;
    if (widget.isLikedCollection) return lib.likedTracks;
    if (widget.isRecentCollection) return lib.recentlyPlayed;
    if (widget.playlistId != null) {
      return lib.getPlaylistById(widget.playlistId!)?.tracks ?? [];
    }
    return [];
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge([lib, dl, audio, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final tracks = _resolveTracks(lib, dl);
        final allDownloaded =
            tracks.isNotEmpty && tracks.every((t) => dl.isDownloaded(t.id));

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: [
              if (widget.playlistId != null)
                IconButton(
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: p.textSecondary,
                  ),
                  onPressed: () async {
                    await lib.deletePlaylist(widget.playlistId!);
                    if (context.mounted) Navigator.pop(context);
                  },
                ),
            ],
          ),
          extendBodyBehindAppBar: true,
          body: SonicThemeBackdrop(
            background: p.background,
            primaryGlow: p.dynamicSurface,
            secondaryGlow: p.dynamicSecondary,
            isVibrant: p.isVibrant,
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 16),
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
                                      borderRadius: BorderRadius.circular(18),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.45),
                                          blurRadius: 28,
                                          offset: const Offset(0, 14),
                                        ),
                                      ],
                                    ),
                              child: CrateCoverArt(
                                tracks: tracks,
                                size: 192,
                                borderRadius: p.isRetro ? 0 : 18,
                                fallbackIcon: widget.isDownloadsCollection
                                    ? Icons.download_done_rounded
                                    : (widget.isLikedCollection
                                        ? Icons.favorite_rounded
                                        : Icons.album_rounded),
                                fallbackGradient: [p.accent, p.accentSecondary],
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              widget.title,
                              textAlign: TextAlign.center,
                              style: p.heading(24),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.isDownloadsCollection
                                  ? '${tracks.length} songs • ${dl.formattedTotalSize} offline'
                                  : '${widget.subtitle} • ${tracks.length} songs',
                              style: p.body(13, color: p.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            if (tracks.isNotEmpty)
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                alignment: WrapAlignment.center,
                                children: [
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: p.accent,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 22,
                                        vertical: 11,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          p.isRetro ? 0 : 999,
                                        ),
                                      ),
                                    ),
                                    onPressed: () => audio.playTrack(
                                      tracks.first,
                                      queue: tracks,
                                    ),
                                    icon: const Icon(Icons.play_arrow_rounded),
                                    label: Text(
                                      'Play',
                                      style: p.label(13, color: Colors.black),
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
                                    onPressed: () => audio.playShuffled(tracks),
                                    icon: Icon(
                                      Icons.shuffle_rounded,
                                      color: p.accent,
                                      size: 18,
                                    ),
                                    label: Text('Shuffle', style: p.label(13)),
                                  ),
                                  if (!widget.isDownloadsCollection &&
                                      !widget.isRecentCollection)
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
                                      onPressed:
                                          (allDownloaded || _batchDownloading)
                                              ? null
                                              : () async {
                                                  setState(
                                                    () =>
                                                        _batchDownloading = true,
                                                  );
                                                  final count =
                                                      await dl.downloadBatch(
                                                    tracks,
                                                    audio.musicService,
                                                  );
                                                  if (mounted) {
                                                    setState(
                                                      () => _batchDownloading =
                                                          false,
                                                    );
                                                  }
                                                  if (context.mounted) {
                                                    ScaffoldMessenger.of(
                                                      context,
                                                    ).showSnackBar(
                                                      SnackBar(
                                                        content: Text(
                                                          count > 0
                                                              ? 'Downloaded $count songs offline'
                                                              : 'All songs already saved offline',
                                                        ),
                                                        duration:
                                                            const Duration(
                                                          seconds: 2,
                                                        ),
                                                      ),
                                                    );
                                                  }
                                                },
                                      icon: _batchDownloading
                                          ? SizedBox(
                                              width: 15,
                                              height: 15,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: p.accent,
                                              ),
                                            )
                                          : Icon(
                                              allDownloaded
                                                  ? Icons.download_done_rounded
                                                  : Icons.download_rounded,
                                              color: p.accent,
                                              size: 18,
                                            ),
                                      label: Text(
                                        allDownloaded ? 'Saved' : 'Download',
                                        style: p.label(13),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (tracks.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 48),
                          child: Center(
                            child: Text(
                              widget.isDownloadsCollection
                                  ? 'No offline songs yet. Tap ... on any song and choose Download offline.'
                                  : 'No songs here yet.',
                              textAlign: TextAlign.center,
                              style: p.body(13.5, color: p.textSecondary),
                            ),
                          ),
                        )
                      else
                        ...List.generate(
                          tracks.length,
                          (idx) => SonicTrackTile(
                            track: tracks[idx],
                            queue: tracks,
                            trackNumber: idx + 1,
                            removeLabel: widget.isDownloadsCollection
                                ? 'Delete offline file'
                                : 'Remove from playlist',
                            onRemove: widget.isDownloadsCollection
                                ? () => dl.deleteDownload(tracks[idx].id)
                                : (widget.playlistId != null
                                    ? () => lib.removeTrackFromPlaylist(
                                          widget.playlistId!,
                                          tracks[idx].id,
                                        )
                                    : null),
                          ),
                        ),
                    ],
                  ),
                ),
                const SafeArea(top: false, child: MiniPlayerBar()),
              ],
            ),
          ),
        );
      },
    );
  }
}
