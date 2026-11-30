import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import 'music_service.dart';

class DownloadManager extends ChangeNotifier {
  static final DownloadManager instance = DownloadManager._internal();
  DownloadManager._internal();

  static const String _prefsKey = 'sonic_downloads_v3';

  final HttpClient _ioClient = HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 25)
    ..connectionTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = 4;

  final Map<String, DownloadedTrack> _downloads = {};
  final Map<String, double> _progress = {};
  final Map<String, Future<bool>> _inFlight = {};

  Directory? _audioDir;
  Directory? _artDir;

  List<DownloadedTrack> get downloads {
    final list = _downloads.values.toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return list;
  }

  List<Track> get downloadedTracks => downloads.map((d) => d.track).toList();

  int get totalBytes =>
      _downloads.values.fold(0, (sum, d) => sum + d.fileSizeBytes);

  String get formattedTotalSize => formatBytes(totalBytes);

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const mb = 1024 * 1024;
    const gb = 1024 * 1024 * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} GB';
    }
    return '${(bytes / mb).toStringAsFixed(1)} MB';
  }

  bool isDownloaded(String trackId) => _downloads.containsKey(trackId);
  bool isDownloading(String trackId) => _progress.containsKey(trackId);
  double? progressFor(String trackId) => _progress[trackId];
  DownloadedTrack? getDownloadedTrack(String trackId) => _downloads[trackId];

  String? localAudioPath(String trackId) {
    final entry = _downloads[trackId];
    if (entry == null || entry.localAudioPath.isEmpty) return null;
    if (File(entry.localAudioPath).existsSync()) return entry.localAudioPath;
    return null;
  }

  String? localArtPath(String trackId) {
    final entry = _downloads[trackId];
    final path = entry?.localArtPath;
    if (path == null || path.isEmpty) return null;
    if (File(path).existsSync()) return path;
    return null;
  }

  String? findLocalArtByUrl(String url) {
    if (url.isEmpty) return null;
    for (final entry in _downloads.values) {
      if (entry.track.thumbnailUrl == url &&
          entry.localArtPath != null &&
          File(entry.localArtPath!).existsSync()) {
        return entry.localArtPath;
      }
    }
    return null;
  }

  Future<void> _ensureDirs() async {
    if (_audioDir != null && _artDir != null) return;
    final docs = await getApplicationDocumentsDirectory();
    _audioDir = Directory('${docs.path}/sonic_offline/audio');
    _artDir = Directory('${docs.path}/sonic_offline/art');
    if (!await _audioDir!.exists()) {
      await _audioDir!.create(recursive: true);
    }
    if (!await _artDir!.exists()) {
      await _artDir!.create(recursive: true);
    }
  }

  Future<void> init() async {
    await _ensureDirs();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;

    try {
      final List decoded = jsonDecode(raw) as List;
      bool pruned = false;
      _downloads.clear();

      for (final item in decoded.whereType()) {
        final dl = DownloadedTrack.fromJson(item);
        if (dl.track.id.isNotEmpty &&
            dl.localAudioPath.isNotEmpty &&
            File(dl.localAudioPath).existsSync()) {
          _downloads[dl.track.id] = dl;
        } else {
          pruned = true;
        }
      }

      if (pruned) {
        await _persist();
      }
    } catch (_) {}

    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(_downloads.values.map((d) => d.toJson()).toList()),
    );
  }

  /// Downloads .m4a audio (in 512 KB chunks) + HD cover art permanently to storage
  Future<bool> downloadTrack(Track track, MusicService musicService) {
    if (isDownloaded(track.id)) return Future.value(true);
    final existing = _inFlight[track.id];
    if (existing != null) return existing;

    final future = _performDownload(track, musicService).whenComplete(() {
      _inFlight.remove(track.id);
      _progress.remove(track.id);
      notifyListeners();
    });

    _inFlight[track.id] = future;
    return future;
  }

  Future<bool> _performDownload(Track track, MusicService musicService) async {
    await _ensureDirs();
    _progress[track.id] = 0.02;
    notifyListeners();

    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final finalAudioFile = File('${_audioDir!.path}/$safeId.m4a');
    final tempAudioFile = File('${_audioDir!.path}/$safeId.m4a.part');

    try {
      // Download HD cover art in parallel
      final artFuture = _downloadArtwork(safeId, track.thumbnailUrl);

      PlayableStream stream = await musicService.getPlayableStream(track.id);
      bool ok = await _streamToFile(track.id, stream, tempAudioFile);

      if (!ok) {
        musicService.invalidateStream(track.id);
        stream = await musicService.getPlayableStream(
          track.id,
          forceRefresh: true,
        );
        ok = await _streamToFile(track.id, stream, tempAudioFile);
      }

      if (!ok || !await tempAudioFile.exists()) {
        if (await tempAudioFile.exists()) await tempAudioFile.delete();
        return false;
      }

      final fileSize = await tempAudioFile.length();
      if (fileSize < 16 * 1024) {
        await tempAudioFile.delete();
        return false;
      }

      if (await finalAudioFile.exists()) {
        await finalAudioFile.delete();
      }
      await tempAudioFile.rename(finalAudioFile.path);

      final savedArtPath = await artFuture;

      _downloads[track.id] = DownloadedTrack(
        track: track,
        localAudioPath: finalAudioFile.path,
        localArtPath: savedArtPath,
        fileSizeBytes: fileSize,
        downloadedAt: DateTime.now(),
      );

      await _persist();
      return true;
    } catch (e) {
      debugPrint('Download error for ${track.title}:$e');
      if (await tempAudioFile.exists()) {
        try {
          await tempAudioFile.delete();
        } catch (_) {}
      }
      return false;
    }
  }

  Future<bool> _streamToFile(
    String trackId,
    PlayableStream stream,
    File targetFile,
  ) async {
    IOSink? sink;
    try {
      if (await targetFile.exists()) await targetFile.delete();
      sink = targetFile.openWrite();

      const int chunkSize = 512 * 1024;
      int offset = 0;
      int? totalLength;
      DateTime lastUiTick = DateTime.now();

      while (totalLength == null || offset < totalLength) {
        final chunkEnd = totalLength != null
            ? (offset + chunkSize - 1 < totalLength - 1
                ? offset + chunkSize - 1
                : totalLength - 1)
            : (offset + chunkSize - 1);

        final req = await _ioClient.getUrl(Uri.parse(stream.url));
        stream.headers.forEach((k, v) => req.headers.set(k, v));
        req.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-$chunkEnd');

        final res = await req.close().timeout(const Duration(seconds: 12));
        if (res.statusCode != 200 && res.statusCode != 206) {
          await res.drain<void>();
          await sink.close();
          return false;
        }

        if (totalLength == null) {
          final cr = res.headers.value(HttpHeaders.contentRangeHeader);
          if (cr != null && cr.contains('/')) {
            totalLength = int.tryParse(cr.split('/').last);
          } else if (res.statusCode == 200 && res.contentLength > 0) {
            totalLength = res.contentLength;
          }
        }

        int chunkBytes = 0;
        await for (final data in res) {
          sink.add(data);
          chunkBytes += data.length;
          offset += data.length;

          if (totalLength != null && totalLength > 0) {
            final now = DateTime.now();
            if (now.difference(lastUiTick).inMilliseconds >= 120) {
              lastUiTick = now;
              _progress[trackId] = (offset / totalLength).clamp(0.03, 0.99);
              notifyListeners();
            }
          }
        }

        if (res.statusCode == 200 ||
            chunkBytes == 0 ||
            (totalLength == null && chunkBytes < chunkSize)) {
          break;
        }
      }

      await sink.flush();
      await sink.close();
      return offset > 0;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      return false;
    }
  }

  Future<String?> _downloadArtwork(String safeId, String url) async {
    if (url.isEmpty) return null;
    final artFile = File('${_artDir!.path}/$safeId.jpg');

    final candidates = <String>[url];
    if (url.contains('maxresdefault.jpg')) {
      candidates.add(url.replaceAll('maxresdefault.jpg', 'hqdefault.jpg'));
    }

    for (final candidate in candidates) {
      try {
        final req = await _ioClient.getUrl(Uri.parse(candidate));
        final res = await req.close().timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final sink = artFile.openWrite();
          await res.pipe(sink);
          if (await artFile.exists() && await artFile.length() > 1024) {
            return artFile.path;
          }
        } else {
          await res.drain<void>();
        }
      } catch (_) {}
    }
    return null;
  }

  /// Batch downloads up to 2 tracks concurrently (for "Download All" on playlists)
  Future<int> downloadBatch(
    List<Track> tracks,
    MusicService musicService,
  ) async {
    final pending = tracks
        .where((t) => !isDownloaded(t.id) && !isDownloading(t.id))
        .toList();
    if (pending.isEmpty) return 0;

    int saved = 0;
    for (int i = 0; i < pending.length; i += 2) {
      final slice = pending.skip(i).take(2).toList();
      final results = await Future.wait(
        slice.map((t) => downloadTrack(t, musicService)),
      );
      for (final ok in results) {
        if (ok) saved++;
      }
    }
    return saved;
  }

  Future<void> deleteDownload(String trackId) async {
    final removed = _downloads.remove(trackId);
    notifyListeners();
    if (removed != null) {
      try {
        final audioFile = File(removed.localAudioPath);
        if (await audioFile.exists()) await audioFile.delete();
      } catch (_) {}
      if (removed.localArtPath != null) {
        try {
          final artFile = File(removed.localArtPath!);
          if (await artFile.exists()) await artFile.delete();
        } catch (_) {}
      }
      await _persist();
    }
  }
}
