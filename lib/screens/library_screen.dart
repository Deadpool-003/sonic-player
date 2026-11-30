import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/follow_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/sonic_sheets.dart';
import 'artist_screen.dart';
import 'playlist_screen.dart';
import 'playlist_transfer_screen.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;
    final audio = AudioManager.instance;
    final follow = FollowManager.instance;

    return ListenableBuilder(
      listenable:
          Listenable.merge([lib, dl, audio, follow, ThemeManager.instance]),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final topArtists = lib.topArtists;
        final followed = follow.followedArtists;
        final offlineTracks = dl.downloadedTracks;

        final List<_LibraryCollection> collections = [
          _LibraryCollection(
            title: 'Downloads',
            subtitle: offlineTracks.isEmpty
                ? '0 offline songs'
                : '${offlineTracks.length} songs • ${dl.formattedTotalSize}',
            tracks: offlineTracks,
            fallbackIcon: Icons.download_done_rounded,
            fallbackGradient: p.isDark
                ? const [Color(0xFFFFFFFF), Color(0xFF71717A)]
                : [p.accent, p.accentSecondary],
            onOpen: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PlaylistScreen(
                  title: 'Downloads',
                  subtitle: 'Offline Storage',
                  isDownloadsCollection: true,
                ),
              ),
            ),
          ),
          _LibraryCollection(
            title: 'Liked Songs',
            subtitle: '${lib.likedTracks.length} songs',
            tracks: lib.likedTracks,
            fallbackIcon: Icons.favorite_rounded,
            fallbackGradient: p.isDark
                ? const [Color(0xFFE4E4E7), Color(0xFF52525B)]
                : [p.accentSecondary, p.dynamicSurface],
            onOpen: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PlaylistScreen(
                  title: 'Liked Songs',
                  subtitle: 'Favorites',
                  isLikedCollection: true,
                ),
              ),
            ),
          ),
          _LibraryCollection(
            title: 'Recently Played',
            subtitle: '${lib.recentlyPlayed.length} songs',
            tracks: lib.recentlyPlayed,
            fallbackIcon: Icons.history_rounded,
            fallbackGradient: p.isDark
                ? const [Color(0xFFA1A1AA), Color(0xFF3F3F46)]
                : [p.dynamicSurface, p.surface],
            onOpen: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PlaylistScreen(
                  title: 'Recently Played',
                  subtitle: 'History',
                  isRecentCollection: true,
                ),
              ),
            ),
          ),
          ...lib.playlists.map(
            (pl) => _LibraryCollection(
              title: pl.name,
              subtitle: '${pl.tracks.length} songs',
              tracks: pl.tracks,
              fallbackIcon: Icons.album_rounded,
              fallbackGradient: [p.accent, p.surface],
              onOpen: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PlaylistScreen(
                    title: pl.name,
                    subtitle: 'Playlist',
                    playlistId: pl.id,
                  ),
                ),
              ),
            ),
          ),
        ];

        return SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            children: [
              Row(
                children: [
                  Text('Library', style: p.heading(28)),
                  const Spacer(),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.textPrimary,
                      side: BorderSide(
                        color: p.isRetro
                            ? p.border
                            : Colors.white.withValues(alpha: 0.2),
                        width: p.isRetro ? 2 : 1,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
                      ),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const PlaylistTransferScreen(),
                      ),
                    ),
                    icon: Icon(Icons.sync_alt_rounded, color: p.accent, size: 17),
                    label: Text('Import', style: p.label(11.5)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 9,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
                      ),
                    ),
                    onPressed: () => showCreatePlaylistDialog(context),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(
                      'New',
                      style: p.label(11.5, color: Colors.black),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: collections.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 0.79,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemBuilder: (context, index) {
                  final item = collections[index];
                  return GestureDetector(
                    onTap: item.onOpen,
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
                            child: LayoutBuilder(
                              builder: (_, constraints) {
                                final side = constraints.biggest.shortestSide;
                                return Center(
                                  child: Stack(
                                    children: [
                                      CrateCoverArt(
                                        tracks: item.tracks,
                                        size: side,
                                        borderRadius: p.isRetro ? 0 : 12,
                                        fallbackIcon: item.fallbackIcon,
                                        fallbackGradient: item.fallbackGradient,
                                      ),
                                      if (item.tracks.isNotEmpty)
                                        Positioned(
                                          right: 6,
                                          bottom: 6,
                                          child: GestureDetector(
                                            onTap: () => audio.playTrack(
                                              item.tracks.first,
                                              queue: item.tracks,
                                            ),
                                            child: Container(
                                              width: 34,
                                              height: 34,
                                              decoration: BoxDecoration(
                                                color: p.accent,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                  p.isRetro ? 0 : 17,
                                                ),
                                              ),
                                              child: const Icon(
                                                Icons.play_arrow_rounded,
                                                color: Colors.black,
                                                size: 20,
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
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: p.body(14, weight: FontWeight.w800),
                          ),
                          Text(
                            item.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: p.body(11.5, color: p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              if (followed.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Following (${followed.length})', style: p.heading(18)),
                const SizedBox(height: 12),
                SizedBox(
                  height: 104,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: followed.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final artist = followed[index];
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ArtistScreen(artist: artist),
                          ),
                        ),
                        child: SizedBox(
                          width: 76,
                          child: Column(
                            children: [
                              Container(
                                decoration: p.isRetro
                                    ? BoxDecoration(
                                        border: Border.all(
                                          color: p.accent,
                                          width: 1.8,
                                        ),
                                      )
                                    : null,
                                child: ArtworkImage(
                                  url: artist.thumbnailUrl,
                                  width: 68,
                                  height: 68,
                                  isCircle: !p.isRetro,
                                  borderRadius: 0,
                                  fallbackIcon: Icons.person_rounded,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                artist.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: p.body(11.5, weight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              if (topArtists.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Your Top Artists', style: p.heading(18)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: topArtists.map((artist) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: p.box(
                        color: p.isVibrant ? p.card : p.surface,
                        radius: p.isRetro ? 0 : 999,
                        glass: true,
                      ),
                      child: Text(
                        artist,
                        style: p.body(12.5, weight: FontWeight.w600),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _LibraryCollection {
  final String title;
  final String subtitle;
  final List<Track> tracks;
  final IconData fallbackIcon;
  final List<Color> fallbackGradient;
  final VoidCallback onOpen;

  _LibraryCollection({
    required this.title,
    required this.subtitle,
    required this.tracks,
    required this.fallbackIcon,
    required this.fallbackGradient,
    required this.onOpen,
  });
}
