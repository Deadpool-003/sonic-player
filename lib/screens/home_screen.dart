import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/focus_manager.dart';
import '../services/follow_manager.dart';
import '../services/podcast_manager.dart';
import '../services/library_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/sonic_welcome_home.dart';
import '../services/update_manager.dart';
import '../widgets/artwork_image.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';
import 'artist_screen.dart';
import 'focus_screen.dart';
import 'playlist_screen.dart';
import 'playlist_transfer_screen.dart';
import 'podcast_deck_screen.dart';
import 'podcast_show_screen.dart';

class HomeScreen extends StatefulWidget {
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenLibrary;

  const HomeScreen({
    super.key,
    required this.onOpenSearch,
    required this.onOpenLibrary,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _picksController = PageController(viewportFraction: 0.88);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) SonicWelcomeManager.showIfFirstLaunch(context);
    });
    FollowManager.instance.refreshFeed();
    PodcastManager.instance.refreshFollowedFeed();
  }

  @override
  void dispose() {
    _picksController.dispose();
    super.dispose();
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioManager.instance;
    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;
    final focus = SonicFocusManager.instance;
    final follow = FollowManager.instance;
    final pod = PodcastManager.instance;

    return ListenableBuilder(
      listenable: Listenable.merge(
        [lib, dl, focus, follow, pod, audio, ThemeManager.instance],
      ),
      builder: (context, _) {
        final p = ThemeManager.instance.palette;
        final recent = lib.recentlyPlayed;
        final heavy = lib.topTracks;
        final playlists = lib.playlists;
        final followedArtists = follow.followedArtists;
        final followedFeed = follow.feedTracks;
        final followedPodcasts = pod.followedShows;
        final followedPodFeed = pod.followedFeedEpisodes;

        final List<List<Track>> pickPages = [];
        final pickSource = heavy.isNotEmpty ? heavy : recent;
        for (int i = 0; i < pickSource.length && pickPages.length < 4; i += 3) {
          final end = (i + 3).clamp(0, pickSource.length);
          pickPages.add(pickSource.sublist(i, end));
        }

        return SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.isRetro ? 'HI-FI DECK // CH-01' : _greeting(),
                            style: p.body(
                              12,
                              color: p.isRetro
                                  ? p.accentSecondary
                                  : p.textSecondary,
                              weight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text('Sonic', style: p.heading(28)),
                        ],
                      ),
                    ),
                    if (audio.currentTrack != null)
                      IconButton(
                        tooltip: 'Up Next Queue',
                        icon: Icon(
                          Icons.queue_music_rounded,
                          color: p.textSecondary,
                          size: 22,
                        ),
                        onPressed: () => showQueueSheet(context),
                      ),
                    GestureDetector(
                      onTap: () => showThemePickerSheet(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: p.box(
                          color: p.isVibrant ? p.card : p.surface,
                          radius: p.isRetro ? 0 : 999,
                          glass: true,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              p.isRetro
                                  ? Icons.equalizer_rounded
                                  : (p.isVibrant
                                      ? Icons.auto_awesome_rounded
                                      : Icons.dark_mode_rounded),
                              color: p.accent,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              p.name,
                              style: p.label(11.5, color: p.textPrimary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (p.isRetro)
                StreamBuilder<bool>(
                  stream: audio.player.playingStream,
                  builder: (_, snap) {
                    final playing = snap.data ?? false;
                    return Container(
                      margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: p.box(color: p.surface),
                      child: Row(
                        children: [
                          RetroLedBadge(
                            label: audio.isDjMode
                                ? 'FM-DJ'
                                : (playing ? 'PLAY' : 'STBY'),
                            ledColor: playing ? p.accentSecondary : p.accent,
                            textStyle: p.label(10, color: p.textPrimary),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              audio.currentTrack != null
                                  ? audio.currentTrack!.title.toUpperCase()
                                  : 'DECK READY • ${lib.totalPlays} PLAYS',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.body(
                                11,
                                color: p.textSecondary,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                          RetroEqualizerBars(
                            isPlaying: playing,
                            barCount: 6,
                            height: 15,
                            barWidth: 3.5,
                            baseColor: p.accentSecondary,
                            peakColor: p.accent,
                          ),
                        ],
                      ),
                    );
                  },
                ),

              // Quick-Access Pill Rail
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    _QuickShortcutChip(
                      icon: Icons.timer_rounded,
                      label: focus.isRunning
                          ? 'Focus ${focus.formattedTime}'
                          : 'Focus Mode',
                      p: p,
                      highlight: true,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const FocusScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _QuickShortcutChip(
                      icon: Icons.sync_alt_rounded,
                      label: 'Import / Backup',
                      p: p,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PlaylistTransferScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _QuickShortcutChip(
                      icon: Icons.download_done_rounded,
                      label: 'Downloads (${dl.downloads.length})',
                      p: p,
                      highlight: dl.downloads.isNotEmpty,
                      onTap: () => Navigator.push(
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
                    const SizedBox(width: 8),
                    _QuickShortcutChip(
                      icon: Icons.favorite_rounded,
                      label: 'Liked (${lib.likedTracks.length})',
                      p: p,
                      onTap: () => Navigator.push(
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
                    const SizedBox(width: 8),
                    _QuickShortcutChip(
                      icon: Icons.history_rounded,
                      label: 'History',
                      p: p,
                      onTap: () => Navigator.push(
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
                    ...playlists.take(4).map(
                          (pl) => Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: _QuickShortcutChip(
                              icon: Icons.queue_music_rounded,
                              label: pl.name,
                              p: p,
                              onTap: () => Navigator.push(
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
                        ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              _SonicDjBanner(p: p, audio: audio, lib: lib),

              // Followed Artists Avatar Strip + Their Work on Home
              if (followedArtists.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Artists You Follow', style: p.heading(20)),
                      GestureDetector(
                        onTap: widget.onOpenSearch,
                        child: Text(
                          'Find more',
                          style: p.label(12, color: p.accent),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 102,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: followedArtists.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final artist = followedArtists[index];
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ArtistScreen(artist: artist),
                          ),
                        ),
                        child: SizedBox(
                          width: 74,
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  shape: p.isRetro
                                      ? BoxShape.rectangle
                                      : BoxShape.circle,
                                  border: Border.all(
                                    color: p.accent.withValues(alpha: 0.7),
                                    width: 1.8,
                                  ),
                                ),
                                child: ArtworkImage(
                                  url: artist.thumbnailUrl,
                                  width: 64,
                                  height: 64,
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

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'From Artists You Follow',
                          style: p.heading(20),
                        ),
                      ),
                      if (followedFeed.isNotEmpty)
                        TextButton(
                          onPressed: () => audio.playShuffled(followedFeed),
                          child: Text(
                            'Play all',
                            style: p.label(12, color: p.accent),
                          ),
                        ),
                      IconButton(
                        tooltip: 'Refresh artist feed',
                        visualDensity: VisualDensity.compact,
                        icon: follow.isRefreshingFeed
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: p.accent,
                                ),
                              )
                            : Icon(
                                Icons.refresh_rounded,
                                color: p.textSecondary,
                                size: 20,
                              ),
                        onPressed: follow.isRefreshingFeed
                            ? null
                            : () => follow.refreshFeed(force: true),
                      ),
                    ],
                  ),
                ),

                if (followedFeed.isEmpty && follow.isRefreshingFeed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: CircularProgressIndicator(color: p.accent),
                    ),
                  )
                else if (followedFeed.isNotEmpty)
                  SizedBox(
                    height: 196,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: followedFeed.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (context, index) {
                        final track = followedFeed[index];
                        final isCurrent = audio.currentTrack?.id == track.id;
                        return GestureDetector(
                          onTap: () =>
                              audio.playTrack(track, queue: followedFeed),
                          onLongPress: () =>
                              showTrackOptionsSheet(context, track),
                          child: SizedBox(
                            width: 146,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Stack(
                                  children: [
                                    Container(
                                      decoration: p.isRetro
                                          ? p.box(
                                              color: Colors.transparent,
                                              highlightBorder: isCurrent,
                                            )
                                          : BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: isCurrent
                                                  ? Border.all(
                                                      color: p.accent,
                                                      width: 2,
                                                    )
                                                  : null,
                                            ),
                                      child: ArtworkImage(
                                        url: track.thumbnailUrl,
                                        width: 146,
                                        height: 146,
                                        borderRadius: p.isRetro ? 0 : 12,
                                      ),
                                    ),
                                    if (isCurrent)
                                      Positioned(
                                        right: 8,
                                        bottom: 8,
                                        child: Container(
                                          width: 30,
                                          height: 30,
                                          decoration: BoxDecoration(
                                            color: p.accent,
                                            borderRadius: BorderRadius.circular(
                                              p.isRetro ? 0 : 15,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.equalizer_rounded,
                                            color: Colors.black,
                                            size: 17,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(
                                    13.5,
                                    color:
                                        isCurrent ? p.accent : p.textPrimary,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: p.body(12, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],

              // Podcasts You Follow + Latest Episodes on Home
              const SonicHomeHeroDeck(),

              ValueListenableBuilder<AppUpdateInfo?>(
                valueListenable: UpdateManager.instance.availableUpdate,
                builder: (context, updateInfo, _) {
                  if (updateInfo == null) return const SizedBox.shrink();
                  return GestureDetector(
                    onTap: () =>
                        UpdateManager.instance.showUpdateDialog(context, updateInfo),
                    child: Container(
                      margin: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                      padding: const EdgeInsets.all(14),
                      decoration: p.box(
                        color: p.accent.withValues(alpha: 0.16),
                        radius: 16,
                        highlightBorder: true,
                        glass: true,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.system_update_rounded,
                            color: p.accent,
                            size: 26,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Sonic v${updateInfo.latestVersion} Available',
                                  style: p.heading(15, color: p.accent),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Tap to download & install the latest update',
                                  style: p.body(12, color: p.textPrimary),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_ios_rounded,
                            size: 16,
                            color: p.accent,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              if (followedPodcasts.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Podcasts You Follow', style: p.heading(20)),
                      ),
                      IconButton(
                        tooltip: 'Refresh followed podcasts',
                        visualDensity: VisualDensity.compact,
                        icon: pod.isRefreshingFeed
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: p.accent,
                                ),
                              )
                            : Icon(
                                Icons.refresh_rounded,
                                color: p.textSecondary,
                                size: 20,
                              ),
                        onPressed: pod.isRefreshingFeed
                            ? null
                            : () => pod.refreshFollowedFeed(force: true),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 146,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: followedPodcasts.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, idx) {
                      final show = followedPodcasts[idx];
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PodcastShowScreen(show: show),
                          ),
                        ),
                        child: SizedBox(
                          width: 106,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArtworkImage(
                                url: show.artworkUrl,
                                width: 106,
                                height: 106,
                                borderRadius: p.isRetro ? 0 : 12,
                                fallbackIcon: Icons.podcasts_rounded,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                show.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(11.5, weight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (followedPodFeed.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                    child: Text('Latest Podcast Episodes', style: p.heading(18)),
                  ),
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: followedPodFeed.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, idx) {
                        final ep = followedPodFeed[idx];
                        return GestureDetector(
                          onTap: () async {
                            await audio.playPodcastEpisode(
                              ep,
                              episodes: followedPodFeed,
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
                            width: 264,
                            padding: const EdgeInsets.all(10),
                            decoration: p.box(
                              color: p.isVibrant ? p.card : p.surface,
                              radius: 14,
                              glass: true,
                            ),
                            child: Row(
                              children: [
                                ArtworkImage(
                                  url: ep.artworkUrl,
                                  width: 68,
                                  height: 68,
                                  borderRadius: p.thumbRadius,
                                  fallbackIcon: Icons.podcasts_rounded,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        ep.showTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: p.label(9.5, color: p.accent),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        ep.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: p.body(12.5, weight: FontWeight.w700),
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
              ],

              if (recent.isEmpty &&
                  playlists.isEmpty &&
                  dl.downloads.isEmpty &&
                  followedArtists.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  child: GestureDetector(
                    onTap: widget.onOpenSearch,
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: p.box(glass: true),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, color: p.accent, size: 28),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Search songs & follow artists',
                                  style: p.heading(16),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Follow your favorite artists in Search to feature their work right here.',
                                  style: p.body(12.5, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.arrow_forward_rounded, color: p.accent),
                        ],
                      ),
                    ),
                  ),
                ),

              if (recent.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Recently Played', style: p.heading(20)),
                      GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const PlaylistScreen(
                              title: 'Recently Played',
                              subtitle: 'History',
                              isRecentCollection: true,
                            ),
                          ),
                        ),
                        child: Text(
                          'See all',
                          style: p.label(12, color: p.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: recent.length > 10 ? 10 : recent.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final track = recent[index];
                      final isCurrent = audio.currentTrack?.id == track.id;
                      return GestureDetector(
                        onTap: () => audio.playTrack(track, queue: recent),
                        child: SizedBox(
                          width: 146,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                children: [
                                  Container(
                                    decoration: p.isRetro
                                        ? p.box(
                                            color: Colors.transparent,
                                            highlightBorder: isCurrent,
                                          )
                                        : BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            border: isCurrent
                                                ? Border.all(
                                                    color: p.accent,
                                                    width: 2,
                                                  )
                                                : null,
                                          ),
                                    child: ArtworkImage(
                                      url: track.thumbnailUrl,
                                      width: 146,
                                      height: 146,
                                      borderRadius: p.isRetro ? 0 : 12,
                                    ),
                                  ),
                                  if (isCurrent)
                                    Positioned(
                                      right: 8,
                                      bottom: 8,
                                      child: Container(
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: p.accent,
                                          borderRadius: BorderRadius.circular(
                                            p.isRetro ? 0 : 15,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.equalizer_rounded,
                                          color: Colors.black,
                                          size: 17,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(
                                  13.5,
                                  color: isCurrent ? p.accent : p.textPrimary,
                                  weight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(12, color: p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],

              if (pickPages.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Quick Picks', style: p.heading(20)),
                      GestureDetector(
                        onTap: () => audio.playShuffled(pickSource),
                        child: Text(
                          'Play all',
                          style: p.label(12, color: p.accent),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 214,
                  child: PageView.builder(
                    controller: _picksController,
                    padEnds: false,
                    itemCount: pickPages.length,
                    itemBuilder: (context, pageIdx) {
                      final pageTracks = pickPages[pageIdx];
                      return Padding(
                        padding: EdgeInsets.only(
                          left: pageIdx == 0 ? 14 : 6,
                          right: 6,
                        ),
                        child: Column(
                          children: pageTracks
                              .map(
                                (t) => SonicTrackTile(
                                  track: t,
                                  queue: pickSource,
                                  compact: true,
                                ),
                              )
                              .toList(),
                        ),
                      );
                    },
                  ),
                ),
              ],

              if (playlists.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Your Playlists', style: p.heading(20)),
                      GestureDetector(
                        onTap: widget.onOpenLibrary,
                        child: Text(
                          'Library',
                          style: p.label(12, color: p.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 186,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: playlists.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final pl = playlists[index];
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlaylistScreen(
                              title: pl.name,
                              subtitle: 'Playlist',
                              playlistId: pl.id,
                            ),
                          ),
                        ),
                        child: SizedBox(
                          width: 136,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                decoration: p.isRetro
                                    ? p.box(color: Colors.transparent)
                                    : null,
                                child: CrateCoverArt(
                                  tracks: pl.tracks,
                                  size: 136,
                                  borderRadius: p.isRetro ? 0 : 12,
                                  fallbackIcon: Icons.album_rounded,
                                  fallbackGradient: [p.accent, p.accentSecondary],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                pl.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: p.body(13.5, weight: FontWeight.w700),
                              ),
                              Text(
                                '${pl.tracks.length} songs',
                                style: p.body(12, color: p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _QuickShortcutChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final SonicThemePalette p;
  final bool highlight;
  final VoidCallback onTap;

  const _QuickShortcutChip({
    required this.icon,
    required this.label,
    required this.p,
    this.highlight = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: p.box(
          color: p.isVibrant ? p.card : p.surface,
          radius: p.isRetro ? 0 : 999,
          highlightBorder: highlight && !p.isDark,
          glass: true,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: highlight ? p.accent : p.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: p.body(
                12.5,
                color: p.textPrimary,
                weight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SonicDjBanner extends StatelessWidget {
  final SonicThemePalette p;
  final AudioManager audio;
  final LibraryManager lib;

  const _SonicDjBanner({
    required this.p,
    required this.audio,
    required this.lib,
  });

  @override
  Widget build(BuildContext context) {
    final active = audio.isDjMode;
    final topArtists = lib.topArtists;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(16),
      decoration: p.isRetro
          ? p.box(color: p.card, highlightBorder: active)
          : BoxDecoration(
              color: p.isDark ? p.surface : null,
              gradient: p.isVibrant
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [p.dynamicSurface, p.dynamicSecondary],
                    )
                  : null,
              borderRadius: BorderRadius.circular(p.cardRadius),
              border: Border.all(
                color: active
                    ? p.accent.withValues(alpha: 0.8)
                    : Colors.white.withValues(alpha: p.isVibrant ? 0.24 : 0.10),
                width: active ? 1.4 : 1.0,
              ),
            ),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: p.isRetro
                  ? p.background
                  : (p.isVibrant
                      ? Colors.white.withValues(alpha: 0.20)
                      : Colors.white),
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
              border: p.isRetro ? Border.all(color: p.accent, width: 2) : null,
            ),
            child: Icon(
              active ? Icons.sensors_rounded : Icons.auto_awesome_rounded,
              color: p.isRetro
                  ? p.accent
                  : (p.isVibrant ? Colors.white : Colors.black),
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  active ? 'SONIC DJ • LIVE' : 'SONIC DJ',
                  style: p.label(
                    10,
                    color: p.isDark ? p.textSecondary : p.accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  active
                      ? (audio.djVibeTitle ?? 'Live Mix')
                      : 'Personal Smart Mix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: p.heading(16.5),
                ),
                const SizedBox(height: 1),
                Text(
                  active
                      ? (audio.djVibeSubtitle ?? 'Fresh discoveries on deck')
                      : topArtists.isNotEmpty
                          ? 'Around ${topArtists.take(2).join(', ')} & new cuts'
                          : 'Discovers tracks tuned to your taste',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: p.body(12, color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.isVibrant ? Colors.white : p.accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
              ),
            ),
            onPressed: audio.isLoadingDj
                ? null
                : () => active ? audio.switchDjVibe() : audio.startSonicDj(),
            child: audio.isLoadingDj
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black,
                    ),
                  )
                : Text(
                    active ? 'Switch' : 'Play',
                    style: p.label(12, color: Colors.black),
                  ),
          ),
        ],
      ),
    );
  }
}
