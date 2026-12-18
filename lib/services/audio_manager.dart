import 'search_precision.dart';
import 'innertube_stream_client.dart';
import 'sonic_dj_engine.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/podcast.dart';
import '../models/track.dart';
import 'dj_service.dart';
import 'download_manager.dart';
import 'library_manager.dart';
import 'lyrics_service.dart';
import 'music_service.dart';
import 'podcast_manager.dart';
import 'theme_manager.dart';

enum SonicRepeatMode { off, all, one }

class SonicAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioManager _manager;

  SonicAudioHandler(this._manager) {
    _manager.player.playbackEventStream.listen((_) => _broadcastState());
    _manager.player.playingStream.listen((_) => _broadcastState());
    _manager.player.durationStream.listen((duration) {
      final current = mediaItem.value;
      if (current != null && duration != null && duration > Duration.zero) {
        mediaItem.add(current.copyWith(duration: duration));
      }
    });
  }

  void setNowPlayingTrack(Track track, {Uri? artUri, required bool isOffline}) {
    mediaItem.add(
      MediaItem(
        id: track.id,
        album: _manager.isDjMode
            ? 'Sonic DJ'
            : (isOffline ? 'Sonic Offline' : 'Sonic'),
        title: track.title,
        artist: track.artist,
        duration: track.duration,
        artUri: artUri,
      ),
    );
    _broadcastState();
  }

  void setNowPlayingEpisode(PodcastEpisode episode, {Uri? artUri}) {
    mediaItem.add(
      MediaItem(
        id: episode.id,
        album: episode.showTitle,
        title: episode.title,
        artist: episode.author,
        duration: episode.duration,
        artUri: artUri,
      ),
    );
    _broadcastState();
  }

  void _broadcastState() {
    final player = _manager.player;
    final playing = player.playing;
    final isPodcast = _manager.isPodcastMode;

    playbackState.add(
      playbackState.value.copyWith(
        controls: isPodcast
            ? [
                MediaControl.rewind,
                if (playing) MediaControl.pause else MediaControl.play,
                MediaControl.fastForward,
              ]
            : [
                MediaControl.skipToPrevious,
                if (playing) MediaControl.pause else MediaControl.play,
                MediaControl.skipToNext,
              ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
         MediaAction.skipToNext, MediaAction.skipToPrevious, MediaAction.playPause, },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[player.processingState]!,
        playing: playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
      ),
    );
  }

  @override
  Future<void> play() => _manager.player.play();

  @override
  Future<void> pause() async {
    await _manager.player.pause();
    _manager.persistCurrentPodcastPosition();
  }

  @override
  Future<void> stop() async {
    _manager.persistCurrentPodcastPosition();
    await _manager.player.pause();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _manager.player.seek(position);

  @override
  Future<void> rewind() => _manager.seekRelative(const Duration(seconds: -15));

  @override
  Future<void> fastForward() =>
      _manager.seekRelative(const Duration(seconds: 30));

  @override
  Future<void> skipToNext() => _manager.isPodcastMode
      ? _manager.seekRelative(const Duration(seconds: 30))
      : _manager.playNext();

  @override
  Future<void> skipToPrevious() => _manager.isPodcastMode
      ? _manager.seekRelative(const Duration(seconds: -15))
      : _manager.playPrevious();

  Timer? _headphoneTapTimer;
  int _headphoneTapCount = 0;

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    if (button == MediaButton.next) {
      await skipToNext();
      return;
    }
    if (button == MediaButton.previous) {
      await skipToPrevious();
      return;
    }

    _headphoneTapCount++;
    _headphoneTapTimer?.cancel();

    if (_headphoneTapCount >= 3) {
      _headphoneTapCount = 0;
      await skipToPrevious();
      return;
    }

    _headphoneTapTimer = Timer(const Duration(milliseconds: 480), () async {
      final taps = _headphoneTapCount;
      _headphoneTapCount = 0;
      if (taps == 1) {
        if (AudioManager.instance.player.playing) {
          await pause();
        } else {
          await play();
        }
      } else if (taps == 2) {
        await skipToNext();
      } else if (taps >= 3) {
        await skipToPrevious();
      }
    });
  }

}

class AudioManager extends ChangeNotifier {
  Future<void> seekTo(Duration position) async {
    final dur = player.duration ?? currentTrack?.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (dur != null && dur > const Duration(seconds: 1)) {
      final maxPos = dur - const Duration(milliseconds: 300);
      if (target > maxPos) target = maxPos;
    }

    final shouldPlay = player.playing ||
        player.processingState == ProcessingState.buffering ||
        player.processingState == ProcessingState.loading;
    if (_isCrossfading) {
      _isCrossfading = false;
      try {
        await player.setVolume(1.0);
      } catch (_) {}
    }

    try {
      if (player.processingState == ProcessingState.idle &&
          currentTrack != null &&
          !isPodcastMode) {
        final track = currentTrack!;
        final targetStream = await InnerTubeStreamClient.getPlayableTarget(
          track.id,
          forceRefresh: true,
        );
        if (targetStream != null && currentTrack?.id == track.id) {
          await player.setAudioSource(
            AudioSource.uri(
              Uri.parse(targetStream.url),
              headers: targetStream.headers.isEmpty ? null : targetStream.headers,
            ),
            initialPosition: target,
          );
          if (shouldPlay) player.play();
          return;
        }
      }
      await player.seek(target);
      if (shouldPlay && !player.playing) {
        player.play();
      }
    } catch (_) {
      final track = currentTrack;
      if (track != null && !isPodcastMode) {
        final targetStream = await InnerTubeStreamClient.getPlayableTarget(
          track.id,
          forceRefresh: true,
        );
        if (targetStream != null && currentTrack?.id == track.id) {
          await player.setAudioSource(
            AudioSource.uri(
              Uri.parse(targetStream.url),
              headers: targetStream.headers.isEmpty ? null : targetStream.headers,
            ),
            initialPosition: target,
          );
          if (shouldPlay) player.play();
        }
      }
    }
  }

  int _sonicSwitchToken = 0;

  void _prefetchQueueNeighbors() {
    if (queue.isEmpty || currentIndex < 0) return;
    final ids = <String>[];
    if (currentIndex + 1 < queue.length) ids.add(queue[currentIndex + 1].id);
    if (currentIndex + 2 < queue.length) ids.add(queue[currentIndex + 2].id);
    if (currentIndex + 3 < queue.length) ids.add(queue[currentIndex + 3].id);
    if (currentIndex - 1 >= 0) ids.add(queue[currentIndex - 1].id);
    if (ids.isNotEmpty) {
      InnerTubeStreamClient.prefetchQueue(ids);
    }
    if ((autoRadioEnabled || isDjMode) &&
        currentTrack != null &&
        queue.length - currentIndex <= 2) {
      _extendQueueSilently(currentTrack!);
    }
  }

  static final AudioManager instance = AudioManager._internal();

  late final SonicDjService _djService;
  SonicAudioHandler? _audioHandler;

  AudioManager._internal() {
    _djService = SonicDjService(musicService);
    player.positionStream.listen((pos) {
      if (player.playing && lastError != null) {
        _errorGraceTimer?.cancel();
        _setSilentOrDelayedError( null);
        notifyListeners();
      }
      if (!isPodcastMode &&
          crossfadeSeconds > 0 &&
          hasNext &&
          !_isCrossfading &&
          player.playing) {
        final total = player.duration;
        if (total != null && total.inSeconds > crossfadeSeconds + 6) {
          final remMs = (total - pos).inMilliseconds;
          final fadeWindowMs = crossfadeSeconds * 1000;
          if (remMs > 0 && remMs <= fadeWindowMs) {
            final ratio = (remMs / fadeWindowMs).clamp(0.15, 1.0);
            player.setVolume(ratio);
            if (remMs <= 450) {
              _isCrossfading = true;
              playNext();
              Future.delayed(const Duration(milliseconds: 250), () async {
                for (int step = 1; step <= 6; step++) {
                  await Future.delayed(const Duration(milliseconds: 160));
                  await player.setVolume((0.25 + 0.125 * step).clamp(0.0, 1.0));
                }
                _isCrossfading = false;
              });
            }
          }
        }
      }
    });

    player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        _handlePlaybackCompleted();
      }
    });
    player.positionStream.listen((pos) {
      if (isPodcastMode &&
          currentEpisode != null &&
          player.playing &&
          pos.inSeconds > 2) {
        final now = DateTime.now();
        if (_lastPodcastSaveAt == null ||
            now.difference(_lastPodcastSaveAt!).inSeconds >= 5) {
          _lastPodcastSaveAt = now;
          PodcastManager.instance.saveEpisodeProgress(
            currentEpisode!,
            pos,
            player.duration,
          );
        }
      }
    });
  }

  Future<void> initBackgroundService() async {
    if (_audioHandler != null) return;
    _audioHandler = await AudioService.init<SonicAudioHandler>(
      builder: () => SonicAudioHandler(this),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.sonic.musicplayer.channel.audio',
        androidNotificationChannelName: 'Sonic Audio Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'drawable/ic_stat_sonic',
      ),
    );
  }

  final AudioPlayer player = AudioPlayer(
    audioLoadConfiguration: AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: const Duration(seconds: 30),
        maxBufferDuration: const Duration(seconds: 120),
        bufferForPlaybackDuration: const Duration(milliseconds: 100),
        bufferForPlaybackAfterRebufferDuration: const Duration(milliseconds: 1200),
      ),
    ),
  );

  final MusicService musicService = MusicService();
  final LyricsService _lyricsService = LyricsService();

  final HttpClient _ioClient = HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;

  HttpServer? _proxyServer;
  final Map<int, ({String trackId, PlayableStream stream})> _streamsByReqId = {};
  int _loadRequestId = 0;
  int _lastCompletedReqId = -1;
  bool _warmedHome = false;
  bool _isExtendingQueue = false;
  DateTime? _lastPodcastSaveAt;

  // Music Queue State
  List<Track> queue = [];
  int currentIndex = -1;
  bool isShuffle = false;
  SonicRepeatMode repeatMode = SonicRepeatMode.off;
  bool autoRadioEnabled = true;

  bool isDjMode = false;
  bool isLoadingDj = false;
  String? djVibeTitle;
  String? djVibeSubtitle;

  Track? currentTrack;
  List<LyricLine> currentLyrics = [];
  int lyricsOffsetMs = 0;

  // Song Mixing & Blending state
  int crossfadeSeconds = 0; // 0 (Off), 3, 5, 8, 12
  String blendStyle = 'Smooth Fade';
  String? djReason;
  bool _isCrossfading = false;

  // Silent error grace timer so transient hiccups never pop up on screen
  Timer? _errorGraceTimer;

  // Adaptive DJ / Vibe Radio affinity weights
  final Map<String, double> _artistAffinity = {};
  DateTime? _trackStartedAt;
  bool isLoadingTrack = false;
  bool isLoadingLyrics = false;
  String? lastError;

  // Podcast Deck State
  bool isPodcastMode = false;
  PodcastEpisode? currentEpisode;
  List<PodcastEpisode> podcastQueue = [];
  int currentEpisodeIndex = -1;
  double podcastSpeed = 1.0;

  // Podcast Sleep Timer
  Duration? sleepTimerRemaining;
  bool sleepAtEndOfEpisode = false;
  Timer? _sleepTimer;

  bool get hasActiveMedia => currentTrack != null || currentEpisode != null;

  bool get hasNext => isPodcastMode
      ? (currentEpisodeIndex >= 0 &&
          currentEpisodeIndex + 1 < podcastQueue.length)
      : ((currentIndex >= 0 && currentIndex + 1 < queue.length) ||
          (repeatMode == SonicRepeatMode.all && queue.length > 1));

  bool get hasPrevious => isPodcastMode
      ? (currentEpisodeIndex > 0 && podcastQueue.isNotEmpty)
      : (currentIndex > 0 && queue.isNotEmpty);

  List<Track> get upcomingQueue =>
      (currentIndex >= 0 && currentIndex + 1 < queue.length)
          ? queue.sublist(currentIndex + 1)
          : const [];

  Future<void> warmUp() async {
    await _ensureProxyServer();
    if (_warmedHome) return;
    _warmedHome = true;

    podcastSpeed = PodcastManager.instance.preferredSpeed;

    final lib = LibraryManager.instance;
    final dl = DownloadManager.instance;
    final List<Track> candidates = [];
    final Set<String> seen = {};
    for (final list in [lib.recentlyPlayed, lib.topTracks, lib.likedTracks]) {
      for (final t in list) {
        if (dl.isDownloaded(t.id)) continue;
        if (seen.add(t.id)) candidates.add(t);
        if (candidates.length >= 3) break;
      }
      if (candidates.length >= 3) break;
    }
    if (candidates.isNotEmpty) {
      musicService.prebufferTracks(candidates);
    }
  }

  Future<void> _ensureProxyServer() async {
    if (_proxyServer != null) return;
    _proxyServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _proxyServer!.listen(_handleProxyRequest);
  }

  Uri? _buildSafeArtUri(String itemId, String artUrl) {
    if (_proxyServer != null) {
      return Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: _proxyServer!.port,
        path: '/art',
        queryParameters: {
          'id': itemId,
          if (artUrl.isNotEmpty) 'u': artUrl,
        },
      );
    }
    return Uri.tryParse(artUrl);
  }

  Future<void> _handleArtProxyRequest(HttpRequest request) async {
    try {
      final trackId = request.uri.queryParameters['id'] ?? '';
      final rawUrl = request.uri.queryParameters['u'] ?? '';

      if (trackId.isNotEmpty) {
        final localPath = DownloadManager.instance.localArtPath(trackId);
        if (localPath != null) {
          final file = File(localPath);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            request.response.statusCode = HttpStatus.ok;
            request.response.headers
                .set(HttpHeaders.contentTypeHeader, 'image/jpeg');
            request.response.headers.set(
              HttpHeaders.contentLengthHeader,
              bytes.length.toString(),
            );
            request.response.add(bytes);
            await request.response.close();
            return;
          }
        }
      }

      final candidates = <String>[];
      if (rawUrl.isNotEmpty) {
        candidates.add(rawUrl);
        if (rawUrl.contains('maxresdefault.jpg')) {
          candidates.add(rawUrl.replaceAll('maxresdefault.jpg', 'hqdefault.jpg'));
        }
      }

      for (final candidate in candidates) {
        final uri = Uri.tryParse(candidate);
        if (uri == null) continue;
        final upReq = await _ioClient.getUrl(uri);
        final upRes = await upReq.close().timeout(const Duration(seconds: 6));
        if (upRes.statusCode == 200) {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.set(
            HttpHeaders.contentTypeHeader,
            upRes.headers.value(HttpHeaders.contentTypeHeader) ?? 'image/jpeg',
          );
          await upRes.pipe(request.response);
          return;
        }
        await upRes.drain<void>();
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleProxyRequest(HttpRequest request) async {
    if (request.uri.path == '/art') {
      await _handleArtProxyRequest(request);
      return;
    }

    final reqId = int.tryParse(request.uri.queryParameters['r'] ?? '');
    final entry = reqId != null ? _streamsByReqId[reqId] : null;

    if (reqId == null || entry == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final stream = entry.stream;
    final head = musicService.getCachedHead(entry.trackId);

    try {
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      int start = 0;
      int? requestedEnd;

      if (rangeHeader != null) {
        final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
        if (match != null) {
          start = int.parse(match.group(1)!);
          final endStr = match.group(2);
          if (endStr != null && endStr.isNotEmpty) {
            requestedEnd = int.parse(endStr);
          }
        }
      }

      if (request.method == 'HEAD' && head != null && head.totalLength != null) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers
            .set(HttpHeaders.contentTypeHeader, head.contentType);
        request.response.headers.set(
          HttpHeaders.contentLengthHeader,
          head.totalLength.toString(),
        );
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        await request.response.close();
        return;
      }

      if (request.method == 'GET' &&
          requestedEnd != null &&
          head != null &&
          head.totalLength != null &&
          requestedEnd < head.bytes.length) {
        final slice = head.bytes.sublist(start, requestedEnd + 1);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.bufferOutput = false;
        request.response.headers
            .set(HttpHeaders.contentTypeHeader, head.contentType);
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.headers.set(
          HttpHeaders.contentLengthHeader,
          slice.length.toString(),
        );
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$requestedEnd/${head.totalLength}',
        );
        request.response.add(slice);
        await request.response.close();
        return;
      }

      if (request.method == 'HEAD' || requestedEnd != null) {
        final upstreamReq =
            await _ioClient.openUrl(request.method, Uri.parse(stream.url));
        stream.headers.forEach((k, v) => upstreamReq.headers.set(k, v));
        upstreamReq.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
        if (rangeHeader != null) {
          upstreamReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
        }

        final upstreamRes = await upstreamReq.close();
        request.response.statusCode = upstreamRes.statusCode;
        request.response.bufferOutput = false;

        for (final header in const [
          HttpHeaders.contentTypeHeader,
          HttpHeaders.contentLengthHeader,
          HttpHeaders.contentRangeHeader,
          HttpHeaders.acceptRangesHeader,
        ]) {
          final val = upstreamRes.headers.value(header);
          if (val != null) request.response.headers.set(header, val);
        }
        if (upstreamRes.headers.value(HttpHeaders.acceptRangesHeader) == null) {
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        }

        if (request.method == 'HEAD') {
          await upstreamRes.drain<void>();
        } else {
          await for (final data in upstreamRes) {
            if (reqId != _loadRequestId) break;
            request.response.add(data);
          }
        }
        await request.response.close();
        return;
      }

      int offset = start;
      int? totalLength;
      bool headersSent = false;
      bool firstChunk = true;

      if (head != null &&
          head.totalLength != null &&
          start < head.bytes.length) {
        totalLength = head.totalLength;
        headersSent = true;
        firstChunk = false;

        final remaining = totalLength! - start;
        request.response.bufferOutput = false;
        request.response.statusCode =
            rangeHeader != null ? HttpStatus.partialContent : HttpStatus.ok;
        request.response.headers.set(
          HttpHeaders.contentTypeHeader,
          head.contentType,
        );
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.headers.set(
          HttpHeaders.contentLengthHeader,
          remaining.toString(),
        );
        if (rangeHeader != null) {
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${totalLength - 1}/$totalLength',
          );
        }

        final initialSlice = start == 0 ? head.bytes : head.bytes.sublist(start);
        request.response.add(initialSlice);
        await request.response.flush();
        offset = head.bytes.length;
      }

      PlayableStream activeStream = stream;
      int chunkRetries = 0;

      while (totalLength == null || offset < totalLength) {
        if (reqId != _loadRequestId) break;

        final chunkSize = firstChunk ? 256 * 1024 : 512 * 1024;
        firstChunk = false;

        final chunkEnd = totalLength != null
            ? (offset + chunkSize - 1 < totalLength - 1
                ? offset + chunkSize - 1
                : totalLength - 1)
            : (offset + chunkSize - 1);

        try {
          final upstreamReq = await _ioClient.getUrl(Uri.parse(activeStream.url));
          activeStream.headers.forEach((k, v) => upstreamReq.headers.set(k, v));
          upstreamReq.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
          upstreamReq.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=$offset-$chunkEnd',
          );

          final upstreamRes =
              await upstreamReq.close().timeout(const Duration(seconds: 10));

          // Auto-refresh expired/throttled YouTube URL mid-song instead of going silent
          if ((upstreamRes.statusCode == 403 || upstreamRes.statusCode == 410) &&
              chunkRetries < 2) {
            await upstreamRes.drain<void>();
            chunkRetries++;
            musicService.invalidateStream(entry.trackId);
            activeStream = await musicService.getPlayableStream(
              entry.trackId,
              forceRefresh: true,
            );
            _streamsByReqId[reqId] = (
              trackId: entry.trackId,
              stream: activeStream,
            );
            continue;
          }

          if (upstreamRes.statusCode != 200 && upstreamRes.statusCode != 206) {
            if (!headersSent) {
              request.response.statusCode = upstreamRes.statusCode;
            }
            await upstreamRes.drain<void>();
            break;
          }

          chunkRetries = 0;

          if (!headersSent) {
            headersSent = true;
            final cr = upstreamRes.headers.value(HttpHeaders.contentRangeHeader);
            if (cr != null && cr.contains('/')) {
              totalLength = int.tryParse(cr.split('/').last);
            }

            request.response.bufferOutput = false;
            request.response.headers.set(
              HttpHeaders.contentTypeHeader,
              upstreamRes.headers.value(HttpHeaders.contentTypeHeader) ??
                  'audio/mp4',
            );
            request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

            if (totalLength != null) {
              final remaining = totalLength - start;
              request.response.statusCode =
                  rangeHeader != null ? HttpStatus.partialContent : HttpStatus.ok;
              request.response.headers.set(
                HttpHeaders.contentLengthHeader,
                remaining.toString(),
              );
              if (rangeHeader != null) {
                request.response.headers.set(
                  HttpHeaders.contentRangeHeader,
                  'bytes $start-${totalLength - 1}/$totalLength',
                );
              }
            } else {
              request.response.statusCode = upstreamRes.statusCode;
              final len =
                  upstreamRes.headers.value(HttpHeaders.contentLengthHeader);
              if (len != null) {
                request.response.headers.set(HttpHeaders.contentLengthHeader, len);
              }
            }
          }

          int chunkBytes = 0;
          await for (final data in upstreamRes) {
            if (reqId != _loadRequestId) {
              upstreamReq.abort();
              break;
            }
            chunkBytes += data.length;
            request.response.add(data);
          }
          await request.response.flush();

          offset += chunkBytes;
          if (upstreamRes.statusCode == 200 ||
              chunkBytes == 0 ||
              (totalLength == null && chunkBytes < chunkSize)) {
            break;
          }
        } catch (_) {
          if (reqId != _loadRequestId) break;
          if (chunkRetries < 2) {
            chunkRetries++;
            await Future.delayed(const Duration(milliseconds: 200));
            continue;
          }
          break;
        }
      }

      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _loadIntoPlayer(
    Track track,
    PlayableStream playable,
    int requestId,
  ) async {
    _streamsByReqId[requestId] = (trackId: track.id, stream: playable);
    if (_streamsByReqId.length > 6) {
      final oldestKey = _streamsByReqId.keys.first;
      if (oldestKey != requestId) _streamsByReqId.remove(oldestKey);
    }

    final proxyUri = Uri.parse(
      'http://127.0.0.1:${_proxyServer!.port}/stream?id=${track.id}&r=$requestId',
    );

    await player
        .setAudioSource(
          (playable.url.startsWith('http://127.0.0.1:') ||
                  playable.url.startsWith('https://'))
              ? AudioSource.uri(
                  Uri.parse(playable.url),
                  headers: playable.headers.isEmpty ? null : playable.headers,
                )
              : AudioSource.uri(proxyUri),
        )
        .timeout(const Duration(seconds: 10));
  }

  Future<void> _handlePlaybackCompleted() async {
    if (_lastCompletedReqId == _loadRequestId) return;
    _lastCompletedReqId = _loadRequestId;

    if (isPodcastMode && currentEpisode != null) {
      await PodcastManager.instance.markCompleted(currentEpisode!);
      if (sleepAtEndOfEpisode) {
        cancelSleepTimer();
        await player.pause();
        return;
      }
      if (currentEpisodeIndex >= 0 &&
          currentEpisodeIndex + 1 < podcastQueue.length) {
        await playNextEpisode();
      }
      return;
    }

    if (repeatMode == SonicRepeatMode.one) {
      await player.seek(Duration.zero);
      player.play();
      _lastCompletedReqId = -1;
      return;
    }

    if (currentIndex >= 0 && currentIndex + 1 < queue.length) {
      await playNext();
      return;
    }

    if (repeatMode == SonicRepeatMode.all && queue.isNotEmpty) {
      currentIndex = 0;
      await playTrack(queue[0], keepDjState: isDjMode);
      return;
    }

    if ((autoRadioEnabled || isDjMode) && currentTrack != null) {
      await _extendQueueSilently(currentTrack!);
      if (currentIndex + 1 < queue.length) {
        await playNext();
      }
    }
  }

  void persistCurrentPodcastPosition() {
    if (isPodcastMode && currentEpisode != null) {
      PodcastManager.instance.saveEpisodeProgress(
        currentEpisode!,
        player.position,
        player.duration,
      );
    }
  }

  /// Plays a podcast episode directly into the dedicated Podcast Press-Play Deck
  Future<void> playPodcastEpisode(
    PodcastEpisode episode, {
    List<PodcastEpisode>? episodes,
  }) async {
    persistCurrentPodcastPosition();

    final requestId = ++_loadRequestId;
    isPodcastMode = true;
    isDjMode = false;
    djVibeTitle = null;
    djVibeSubtitle = null;
    currentTrack = null;
    currentLyrics = [];
    currentEpisode = episode;
    isLoadingTrack = true;
    isLoadingLyrics = false;
    _setSilentOrDelayedError( null);

    if (episodes != null && episodes.isNotEmpty) {
      podcastQueue = List<PodcastEpisode>.from(episodes);
      currentEpisodeIndex = podcastQueue.indexWhere((e) => e.id == episode.id);
      if (currentEpisodeIndex == -1) {
        podcastQueue.insert(0, episode);
        currentEpisodeIndex = 0;
      }
    } else if (podcastQueue.isEmpty) {
      podcastQueue = [episode];
      currentEpisodeIndex = 0;
    } else {
      final idx = podcastQueue.indexWhere((e) => e.id == episode.id);
      if (idx != -1) {
        currentEpisodeIndex = idx;
      } else {
        podcastQueue = [episode];
        currentEpisodeIndex = 0;
      }
    }

    podcastSpeed = PodcastManager.instance.preferredSpeed;
    notifyListeners();

    if (episode.artworkUrl.isNotEmpty) {
      ThemeManager.instance.updateArtworkColor(episode.artworkUrl);
    }

    try {
      await _ensureProxyServer();
      _audioHandler?.setNowPlayingEpisode(
        episode,
        artUri: _buildSafeArtUri(episode.id, episode.artworkUrl),
      );

      final savedPos = PodcastManager.instance.savedPosition(episode.id);
      final resumePos =
          savedPos > const Duration(seconds: 3) ? savedPos : null;

      if (episode.audioUrl.startsWith('yt://')) {
        final videoId = episode.audioUrl.substring(5);
        final playable = await musicService.getPlayableStream(videoId);
        if (requestId != _loadRequestId) return;

        _streamsByReqId[requestId] = (trackId: videoId, stream: playable);
        if (_streamsByReqId.length > 6) {
          final oldestKey = _streamsByReqId.keys.first;
          if (oldestKey != requestId) _streamsByReqId.remove(oldestKey);
        }
        final proxyUri = Uri.parse(
          'http://127.0.0.1:${_proxyServer!.port}/stream?id=$videoId&r=$requestId',
        );
        try {
          await player.setAudioSource(
            playable.url.startsWith('http://127.0.0.1:')
                ? AudioSource.uri(Uri.parse(playable.url))
                : (playable.url.startsWith('https://')
                    ? AudioSource.uri(Uri.parse(playable.url), headers: playable.headers)
                    : AudioSource.uri(proxyUri)),
            initialPosition: resumePos,
          );
        } on PlayerException {
          if (requestId != _loadRequestId) return;
          musicService.invalidateStream(videoId);
          final verified = await musicService.getPlayableStream(
            videoId,
            forceRefresh: true,
          );
          if (requestId != _loadRequestId) return;
          _streamsByReqId[requestId] = (trackId: videoId, stream: verified);
          await player.setAudioSource(
            verified.url.startsWith('http://127.0.0.1:')
                ? AudioSource.uri(Uri.parse(verified.url))
                : (verified.url.startsWith('https://')
                    ? AudioSource.uri(Uri.parse(verified.url), headers: verified.headers)
                    : AudioSource.uri(proxyUri)),
            initialPosition: resumePos,
          );
        }
      } else {
        await player.setAudioSource(
          AudioSource.uri(Uri.parse(episode.audioUrl)),
          initialPosition: resumePos,
        );
      }
      if (requestId != _loadRequestId) return;

      await player.setSpeed(podcastSpeed);
      player.play();
    } on PlayerInterruptedException {
      return;
    } on PlayerException catch (e) {
      if (requestId == _loadRequestId) {
        _setSilentOrDelayedError(e.message ?? e.toString());
      }
    } catch (e) {
      if (requestId == _loadRequestId) {
        _setSilentOrDelayedError(e.toString());
      }
    } finally {
      if (requestId == _loadRequestId) {
        isLoadingTrack = false;
        notifyListeners();
      }
    }
  }

  Future<void> playNextEpisode() async {
    if (currentEpisodeIndex >= 0 &&
        currentEpisodeIndex + 1 < podcastQueue.length) {
      currentEpisodeIndex++;
      await playPodcastEpisode(podcastQueue[currentEpisodeIndex]);
    }
  }

  Future<void> playPreviousEpisode() async {
    if (player.position.inSeconds > 5) {
      await player.seek(Duration.zero);
      return;
    }
    if (currentEpisodeIndex > 0 && podcastQueue.isNotEmpty) {
      currentEpisodeIndex--;
      await playPodcastEpisode(podcastQueue[currentEpisodeIndex]);
    }
  }

  Future<void> seekRelative(Duration delta) async {
    final currentPos = player.position;
    final total = player.duration ??
        currentEpisode?.duration ??
        currentTrack?.duration ??
        const Duration(hours: 1);
    final nextMs = (currentPos.inMilliseconds + delta.inMilliseconds)
        .clamp(0, total.inMilliseconds > 0 ? total.inMilliseconds : 1 << 30);
    await player.seek(Duration(milliseconds: nextMs));
    persistCurrentPodcastPosition();
  }

  Future<void> setPodcastSpeed(double speed) async {
    podcastSpeed = speed;
    await PodcastManager.instance.setPreferredSpeed(speed);
    if (isPodcastMode) {
      await player.setSpeed(speed);
    }
    notifyListeners();
  }

  void setSleepTimer(Duration? duration, {bool endOfEpisode = false}) {
    _sleepTimer?.cancel();
    sleepAtEndOfEpisode = endOfEpisode;
    sleepTimerRemaining = duration;

    if (duration != null && !endOfEpisode) {
      _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (sleepTimerRemaining == null) {
          _sleepTimer?.cancel();
          return;
        }
        final next = sleepTimerRemaining! - const Duration(seconds: 1);
        if (next <= Duration.zero) {
          cancelSleepTimer();
          persistCurrentPodcastPosition();
          player.pause();
        } else {
          sleepTimerRemaining = next;
          notifyListeners();
        }
      });
    }
    notifyListeners();
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    sleepTimerRemaining = null;
    sleepAtEndOfEpisode = false;
    notifyListeners();
  }

  void _prebufferUpcoming() {
    if (isPodcastMode || currentIndex < 0) return;
    final dl = DownloadManager.instance;
    final List<Track> upcoming = [];
    for (int i = 1; i <= 2; i++) {
      if (currentIndex + i < queue.length) {
        final nextTrack = queue[currentIndex + i];
        if (!dl.isDownloaded(nextTrack.id)) {
          upcoming.add(nextTrack);
        }
      }
    }
    if (upcoming.isNotEmpty) {
      musicService.prebufferTracks(upcoming);
    }

    if ((autoRadioEnabled || isDjMode) &&
        queue.length - 1 - currentIndex <= 1 &&
        currentTrack != null) {
      _extendQueueSilently(currentTrack!);
    }
  }

  Future<void> _extendQueueSilently(Track seed) async {
    if (_isExtendingQueue) return;
    _isExtendingQueue = true;
    try {
      final existingIds = queue.map((t) => t.id).toSet();
      final related = await musicService.getRadioTracks(
        seed.id,
        fallbackQuery: '${seed.artist} songs',
        limit: 12,
      );
      final toAdd = related.where((t) => existingIds.add(t.id)).toList();
      if (toAdd.isNotEmpty) {
        queue.addAll(toAdd);
        musicService.prebufferTracks(
          toAdd
              .where((t) => !DownloadManager.instance.isDownloaded(t.id))
              .take(2),
        );
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _isExtendingQueue = false;
    }
  }

  Future<void> startSonicDj({Track? anchor}) async {
    if (isLoadingDj) return;
    isLoadingDj = true;
    notifyListeners();

    try {
      final set = await _djService.buildNextSet(anchorTrack: anchor);
      List<Track> tracks = set.tracks;
      String title = set.title;
      String subtitle = set.subtitle;

      if (tracks.isEmpty && DownloadManager.instance.downloadedTracks.isNotEmpty) {
        tracks = List<Track>.from(DownloadManager.instance.downloadedTracks)
          ..shuffle(Random());
        title = 'Offline Vault Mix';
        subtitle = 'Playing your saved offline collection';
      }

      if (tracks.isEmpty) {
        _setSilentOrDelayedError('No tracks available. Check connection or download songs.');
        return;
      }

      isDjMode = true;
      autoRadioEnabled = true;
      djVibeTitle = title;
      djVibeSubtitle = subtitle;
      notifyListeners();

      await playTrack(tracks.first, queue: tracks, keepDjState: true);
    } catch (e) {
      _setSilentOrDelayedError('DJ error: $e');
    } finally {
      isLoadingDj = false;
      notifyListeners();
    }
  }

  Future<void> switchDjVibe() async => startSonicDj();

  void stopDjMode() {
    if (!isDjMode) return;
    isDjMode = false;
    djVibeTitle = null;
    djVibeSubtitle = null;
    notifyListeners();
  }

  Future<void> startTrackRadio(Track seed) async {
    isLoadingDj = true;
    notifyListeners();
    try {
      final related = await musicService.getRadioTracks(
        seed.id,
        fallbackQuery: '${seed.artist} songs',
        limit: 16,
      );
      final radioQueue = [seed, ...related];
      isDjMode = true;
      autoRadioEnabled = true;
      djVibeTitle = '${seed.title} Radio';
      djVibeSubtitle = 'Related tracks & deep cuts around ${seed.artist}';
      notifyListeners();

      await playTrack(seed, queue: radioQueue, keepDjState: true);
    } finally {
      isLoadingDj = false;
      notifyListeners();
    }
  }

  void cycleRepeatMode() {
    switch (repeatMode) {
      case SonicRepeatMode.off:
        repeatMode = SonicRepeatMode.all;
        break;
      case SonicRepeatMode.all:
        repeatMode = SonicRepeatMode.one;
        break;
      case SonicRepeatMode.one:
        repeatMode = SonicRepeatMode.off;
        break;
    }
    notifyListeners();
  }

  void toggleAutoRadio() {
    autoRadioEnabled = !autoRadioEnabled;
    if (autoRadioEnabled && currentTrack != null) {
      _prebufferUpcoming();
    }
    notifyListeners();
  }

  void toggleShuffle() {
    isShuffle = !isShuffle;
    if (isShuffle && currentIndex >= 0 && currentIndex + 1 < queue.length) {
      final upcoming = queue.sublist(currentIndex + 1)..shuffle(Random());
      queue = [...queue.sublist(0, currentIndex + 1), ...upcoming];
      _prebufferUpcoming();
    }
    notifyListeners();
  }

  void addNextInQueue(Track track) {
    if (queue.isEmpty || currentIndex < 0) {
      playTrack(track);
      return;
    }
    queue.insert(currentIndex + 1, track);
    if (!DownloadManager.instance.isDownloaded(track.id)) {
      musicService.prebufferTracks([track]);
    }
    notifyListeners();
  }

  void addToQueueEnd(Track track) {
    if (queue.isEmpty || currentIndex < 0) {
      playTrack(track);
      return;
    }
    queue.add(track);
    if (queue.length - 1 - currentIndex <= 2 &&
        !DownloadManager.instance.isDownloaded(track.id)) {
      musicService.prebufferTracks([track]);
    }
    notifyListeners();
  }

  void reorderUpcoming(int oldUpcomingIdx, int newUpcomingIdx) {
    if (currentIndex < 0) return;
    final offset = currentIndex + 1;
    final oldIdx = offset + oldUpcomingIdx;
    int newIdx = offset + newUpcomingIdx;
    if (oldIdx >= queue.length) return;
    if (newIdx > oldIdx) newIdx -= 1;
    newIdx = newIdx.clamp(offset, queue.length - 1);

    final item = queue.removeAt(oldIdx);
    queue.insert(newIdx, item);
    _prebufferUpcoming();
    notifyListeners();
  }

  bool removeTrackFromQueue(String trackId) {
    if (currentIndex < 0) return false;
    final idx = queue.indexWhere((t) => t.id == trackId, currentIndex + 1);
    if (idx == -1) return false;
    queue.removeAt(idx);
    _prebufferUpcoming();
    notifyListeners();
    return true;
  }

  void removeUpcomingAt(int upcomingIdx) {
    final idx = currentIndex + 1 + upcomingIdx;
    if (idx <= currentIndex || idx >= queue.length) return;
    queue.removeAt(idx);
    _prebufferUpcoming();
    notifyListeners();
  }

  void clearUpcoming() {
    if (currentIndex < 0 || currentIndex + 1 >= queue.length) return;
    queue.removeRange(currentIndex + 1, queue.length);
    notifyListeners();
  }

  Future<void> jumpToUpcoming(int upcomingIdx) async {
    final idx = currentIndex + 1 + upcomingIdx;
    if (idx <= currentIndex || idx >= queue.length) return;
    currentIndex = idx;
    await playTrack(queue[currentIndex], keepDjState: isDjMode);
  }

  Future<void> playShuffled(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    isShuffle = true;
    final shuffled = List<Track>.from(tracks)..shuffle(Random());
    await playTrack(shuffled.first, queue: shuffled);
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? queue,
    bool keepDjState = false,
  }) async {
    // [SONIC_INSTANT_SWITCH]
    _sonicSwitchToken++;
    _errorGraceTimer?.cancel();
    InnerTubeStreamClient.setActiveTrack(track.id);
    if (currentTrack?.id != track.id) {
      player.pause().then((_) {}, onError: (_) {});
    }

    // [SONIC_SAME_TRACK_GUARD]
    if (!isPodcastMode &&
        currentTrack?.id == track.id &&
        player.playing &&
        player.position > const Duration(seconds: 2)) {
      return;
    }
    if (queue != null && queue.length > 1) {
      final cleaned = SearchPrecision.filterMusicOnly(queue);
      if (cleaned.isNotEmpty) {
        queue = cleaned.any((t) => t.id == track.id)
            ? cleaned
            : [track, ...cleaned];
      }
    }

    persistCurrentPodcastPosition();

    final prevTrack = currentTrack;
    final prevSeconds = player.position.inSeconds;
    if (prevTrack != null &&
        prevTrack.id != track.id &&
        prevSeconds >= 1 &&
        prevSeconds < 15) {
      LibraryManager.instance.recordSkip(prevTrack);
    }

    if (!keepDjState && queue != null) {
      isDjMode = false;
      djVibeTitle = null;
      djVibeSubtitle = null;
    }

    final requestId = ++_loadRequestId;
    isPodcastMode = false;
    currentEpisode = null;

    if (queue != null && queue.isNotEmpty) {
      this.queue = List<Track>.from(queue);
      currentIndex = this.queue.indexWhere((t) => t.id == track.id);
      if (currentIndex == -1) {
        this.queue.insert(0, track);
        currentIndex = 0;
      }
    } else if (this.queue.isEmpty) {
      this.queue = [track];
      currentIndex = 0;
    } else {
      final idx = this.queue.indexWhere((t) => t.id == track.id);
      if (idx != -1) {
        currentIndex = idx;
      } else {
        this.queue = [track];
        currentIndex = 0;
      }
    }

    currentTrack = track;
    if (_trackStartedAt != null && currentTrack != null) {
      final elapsed = DateTime.now().difference(_trackStartedAt!).inSeconds;
      if (elapsed >= 3 && elapsed < 20) {
        _recordTrackOutcome(currentTrack, skippedEarly: true);
        SonicDjEngine.instance.recordSignal(track: currentTrack!, delta: -2.5, reasonHint: 'Noted — steering away from that vibe');
      } else if (elapsed >= 45) {
        _recordTrackOutcome(currentTrack, skippedEarly: false);
        SonicDjEngine.instance.recordSignal(track: currentTrack!, delta: 1.8, reasonHint: 'Boosting more tracks like "${currentTrack!.artist}"');
      }
    }
    _trackStartedAt = DateTime.now();
    _errorGraceTimer?.cancel();
    _setSilentOrDelayedError( null);
    currentLyrics = [];
    lyricsOffsetMs = 0;
    isLoadingTrack = true;
    isLoadingLyrics = true;
    _setSilentOrDelayedError( null);
    notifyListeners();

    LibraryManager.instance.recordPlay(track);
    _djService.markPlayed(track.id);
    ThemeManager.instance.updateArtworkColor(track.thumbnailUrl);

    final lyricsFuture = _lyricsService.fetchSyncedLyrics(
      track.title,
      track.artist,
      duration: track.duration,
    );

    try {
      await _ensureProxyServer();
      if (player.speed != 1.0) await player.setSpeed(1.0);

      final offlineAudio = DownloadManager.instance.localAudioPath(track.id);
      final isOffline = offlineAudio != null;

      _audioHandler?.setNowPlayingTrack(
        track,
        artUri: _buildSafeArtUri(track.id, track.thumbnailUrl),
        isOffline: isOffline,
      );

      if (isOffline) {
        await player.setAudioSource(AudioSource.file(offlineAudio));
        if (requestId != _loadRequestId) return;
        player.play();
        _prebufferUpcoming();
      } else {
        final playable = await musicService.getPlayableStream(track.id);
        if (currentTrack != null && currentTrack!.id != track.id) return;
        if (requestId != _loadRequestId) return;

        try {
          await _loadIntoPlayer(track, playable, requestId);
          _prefetchQueueNeighbors();
        } catch (firstErr) {
          if (firstErr is PlayerInterruptedException) rethrow;
          if (requestId != _loadRequestId) return;
          InnerTubeStreamClient.markClientFailed(track.id, playable.qualityInfo);
          musicService.invalidateStream(track.id);
          final verified = await musicService.getPlayableStream(
            track.id,
            forceRefresh: true,
          );
          if (requestId != _loadRequestId) return;
          try {
            await _loadIntoPlayer(track, verified, requestId);
            _prefetchQueueNeighbors();
          } catch (secondErr) {
            if (secondErr is PlayerInterruptedException) rethrow;
            if (requestId != _loadRequestId) return;
            InnerTubeStreamClient.markClientFailed(track.id, verified.qualityInfo);
            musicService.invalidateStream(track.id);
            final third = await musicService.getPlayableStream(
              track.id,
              forceRefresh: true,
            );
            if (requestId != _loadRequestId) return;
            await _loadIntoPlayer(track, third, requestId);
            _prefetchQueueNeighbors();
          }
        }

        if (requestId != _loadRequestId) return;
        player.play();
        _prebufferUpcoming();
      }
    } on PlayerInterruptedException {
      return;
    } on PlayerException catch (e) {
      if (requestId == _loadRequestId) {
        _setSilentOrDelayedError(e.message ?? e.toString());
      }
    } catch (e) {
      if (requestId == _loadRequestId) {
        _setSilentOrDelayedError(e.toString());
      }
    } finally {
      if (requestId == _loadRequestId) {
        isLoadingTrack = false;
        notifyListeners();
      }
    }

    try {
      final lyrics = await lyricsFuture;
      if (requestId == _loadRequestId && currentTrack?.id == track.id) {
        currentLyrics = lyrics;
        isLoadingLyrics = false;
        notifyListeners();
      }
    } catch (_) {
      if (requestId == _loadRequestId) {
        isLoadingLyrics = false;
        notifyListeners();
      }
    }
  }

  Future<void> playNext() async {
    if (isPodcastMode) {
      await playNextEpisode();
      return;
    }
    if (currentIndex >= 0 && currentIndex + 1 < queue.length) {
      currentIndex++;
      await playTrack(queue[currentIndex], keepDjState: isDjMode);
    } else if (repeatMode == SonicRepeatMode.all && queue.isNotEmpty) {
      currentIndex = 0;
      await playTrack(queue[0], keepDjState: isDjMode);
    }
  }

  Future<void> playPrevious() async {
    if (isPodcastMode) {
      await playPreviousEpisode();
      return;
    }
    if (player.position.inSeconds > 3) {
      await player.seek(Duration.zero);
      return;
    }
    if (!hasPrevious) return;
    currentIndex--;
    await playTrack(queue[currentIndex], keepDjState: isDjMode);
  }

  Future<void> startPersonalizedDj({String? moodId, Track? seed}) async {
    if (isLoadingDj) return;
    isLoadingDj = true;
    notifyListeners();
    try {
      if (moodId != null) {
        await SonicDjEngine.instance.setMood(moodId);
      }
      final result = await SonicDjEngine.instance.buildPersonalizedQueue(
        searchFn: (q) => musicService.searchTracks(q),
        seedTrack: seed ?? currentTrack,
        moodOverride: moodId,
      );
      if (result.tracks.isNotEmpty) {
        isDjMode = true;
        djVibeTitle = result.vibeLabel;
        djReason = result.reason;
        final seedNow = seed ?? currentTrack;
        if (seedNow != null && currentIndex >= 0 && queue.isNotEmpty) {
          queue.replaceRange(currentIndex + 1, queue.length, result.tracks);
        } else {
          await playTrack(result.tracks.first, queue: result.tracks);
        }
      }
    } finally {
      isLoadingDj = false;
      notifyListeners();
    }
  }

  void setCrossfadeSeconds(int seconds) {
    crossfadeSeconds = seconds.clamp(0, 12);
    notifyListeners();
  }

  void setBlendStyle(String style) {
    blendStyle = style;
    notifyListeners();
  }

  /// Interleaves upcoming tracks so consecutive songs blend smoothly by artist & energy
  void blendQueue() {
    if (currentIndex < 0 || queue.length - currentIndex <= 2) return;
    final upcoming = queue.sublist(currentIndex + 1);
    final byArtist = <String, List<Track>>{};
    for (final t in upcoming) {
      final key = t.artist.toLowerCase().trim();
      byArtist.putIfAbsent(key, () => []).add(t);
    }

    final blended = <Track>[];
    String lastArtist = currentTrack?.artist.toLowerCase().trim() ?? '';
    while (byArtist.isNotEmpty) {
      final candidates = byArtist.keys.toList()
        ..sort((a, b) {
          final affB = _artistAffinity[b] ?? 0.0;
          final affA = _artistAffinity[a] ?? 0.0;
          return affB.compareTo(affA);
        });
      final pickKey = candidates.firstWhere(
        (k) => k != lastArtist,
        orElse: () => candidates.first,
      );
      final bucket = byArtist[pickKey]!;
      blended.add(bucket.removeAt(0));
      lastArtist = pickKey;
      if (bucket.isEmpty) byArtist.remove(pickKey);
    }

    queue.replaceRange(currentIndex + 1, queue.length, blended);
    _prebufferUpcoming();
    notifyListeners();
  }

  void _recordTrackOutcome(Track? track, {required bool skippedEarly}) {
    if (track == null) return;
    final key = track.artist.toLowerCase().trim();
    if (key.isEmpty) return;
    final current = _artistAffinity[key] ?? 0.0;
    _artistAffinity[key] =
        (current + (skippedEarly ? -1.5 : 1.2)).clamp(-5.0, 10.0);
  }

  bool _recoveringTrack = false;

  Future<bool> _tryRecoverWithMirrorTrack(Track failed) async {
    if (_recoveringTrack) return false;
    if (player.playing ||
        player.processingState == ProcessingState.buffering ||
        player.processingState == ProcessingState.loading) {
      return true;
    }
    _recoveringTrack = true;
    final resumePos = player.position;
    final startPos = resumePos > const Duration(seconds: 2) ? resumePos : null;
    try {
      final directUrl = await InnerTubeStreamClient.getPlayableUrl(
        failed.id,
        forceRefresh: true,
      );
      if (directUrl != null && currentTrack?.id == failed.id) {
        await player.setAudioSource(
          AudioSource.uri(Uri.parse(directUrl)),
          initialPosition: startPos,
        );
        await player.play();
      _prefetchQueueNeighbors();
        return true;
      }

      if (startPos == null) {
        final candidates = await musicService.searchTracks(
          '${failed.title} ${failed.artist} official audio',
        );
        final alt = SearchPrecision.pickOfficialAudioAlternate(failed, candidates);
        if (alt != null && currentTrack?.id == failed.id) {
          final altUrl = await InnerTubeStreamClient.getPlayableUrl(
            alt.id,
            forceRefresh: true,
          );
          if (altUrl != null) {
            await player.setAudioSource(AudioSource.uri(Uri.parse(altUrl)));
            await player.play();
      _prefetchQueueNeighbors();
            return true;
          }
        }
      }
    } catch (_) {
    } finally {
      _recoveringTrack = false;
    }
    return false;
  }


void _setSilentOrDelayedError(String? message) {
    _errorGraceTimer?.cancel();
    if (lastError != null) {
      lastError = null;
      notifyListeners();
    }
    if (message == null) return;

    final failed = currentTrack;
    final looksUnplayable = message.toLowerCase().contains('no playable') ||
        message.toLowerCase().contains('exception') ||
        message.toLowerCase().contains('403') ||
        message.toLowerCase().contains('stream');

    if (failed != null && !isPodcastMode && looksUnplayable && !_recoveringTrack) {
      final failedId = failed.id;
      _errorGraceTimer = Timer(const Duration(seconds: 3), () async {
        if (currentTrack?.id != failedId) return;
        if (player.playing ||
            player.processingState == ProcessingState.ready ||
            player.processingState == ProcessingState.buffering ||
            player.processingState == ProcessingState.loading) {
          return;
        }
        await _tryRecoverWithMirrorTrack(failed);
      });
    }
  }

  List<Track> get upcomingTracks {
    if (currentIndex < 0 || currentIndex + 1 >= queue.length) return const [];
    return List<Track>.unmodifiable(queue.sublist(currentIndex + 1));
  }

  void nudgeLyricsOffset(int deltaMs) {
    lyricsOffsetMs = (lyricsOffsetMs + deltaMs).clamp(-15000, 15000);
    notifyListeners();
  }

  void resetLyricsOffset() {
    if (lyricsOffsetMs == 0) return;
    lyricsOffsetMs = 0;
    notifyListeners();
  }

  void togglePlayPause() {
    if (player.playing) {
      persistCurrentPodcastPosition();
      player.pause();
    } else {
      player.play();
    }
  }
}
