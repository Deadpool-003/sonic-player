class Track {
  final String id;
  final String title;
  final String artist;
  final Duration duration;
  final String thumbnailUrl;

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.duration,
    required this.thumbnailUrl,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'durationMs': duration.inMilliseconds,
        'thumbnailUrl': thumbnailUrl,
      };

  factory Track.fromJson(Map json) {
    return Track(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Unknown Title',
      artist: (json['artist'] as String?) ?? 'Unknown Artist',
      duration: Duration(milliseconds: (json['durationMs'] as int?) ?? 180000),
      thumbnailUrl: (json['thumbnailUrl'] as String?) ?? '',
    );
  }
}

class Artist {
  final String id;
  final String name;
  final String subtitle;
  final String thumbnailUrl;

  const Artist({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.thumbnailUrl,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'subtitle': subtitle,
        'thumbnailUrl': thumbnailUrl,
      };

  factory Artist.fromJson(Map json) {
    return Artist(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Unknown Artist',
      subtitle: (json['subtitle'] as String?) ?? 'Artist',
      thumbnailUrl: (json['thumbnailUrl'] as String?) ?? '',
    );
  }
}

class SearchResults {
  final List<Artist> artists;
  final List<Track> tracks;

  const SearchResults({
    required this.artists,
    required this.tracks,
  });
}

class SonicPlaylist {
  final String id;
  final String name;
  final List<Track> tracks;
  final DateTime createdAt;

  SonicPlaylist({
    required this.id,
    required this.name,
    required this.tracks,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tracks': tracks.map((t) => t.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory SonicPlaylist.fromJson(Map json) {
    final rawTracks = (json['tracks'] as List?) ?? [];
    return SonicPlaylist(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Playlist',
      tracks: rawTracks
          .whereType()
          .map((item) => Track.fromJson(item))
          .toList(),
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class TrackStat {
  final Track track;
  int playCount;
  int skipCount;
  DateTime lastPlayedAt;

  TrackStat({
    required this.track,
    required this.playCount,
    required this.skipCount,
    required this.lastPlayedAt,
  });

  double get affinityScore => (playCount * 2.0) - (skipCount * 1.5);

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'playCount': playCount,
        'skipCount': skipCount,
        'lastPlayedAt': lastPlayedAt.toIso8601String(),
      };

  factory TrackStat.fromJson(Map json) {
    return TrackStat(
      track: Track.fromJson((json['track'] as Map?) ?? {}),
      playCount: (json['playCount'] as int?) ?? 0,
      skipCount: (json['skipCount'] as int?) ?? 0,
      lastPlayedAt:
          DateTime.tryParse((json['lastPlayedAt'] as String?) ?? '') ??
              DateTime.now(),
    );
  }
}

class DownloadedTrack {
  final Track track;
  final String localAudioPath;
  final String? localArtPath;
  final int fileSizeBytes;
  final DateTime downloadedAt;

  const DownloadedTrack({
    required this.track,
    required this.localAudioPath,
    this.localArtPath,
    required this.fileSizeBytes,
    required this.downloadedAt,
  });

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'localAudioPath': localAudioPath,
        'localArtPath': localArtPath,
        'fileSizeBytes': fileSizeBytes,
        'downloadedAt': downloadedAt.toIso8601String(),
      };

  factory DownloadedTrack.fromJson(Map json) {
    return DownloadedTrack(
      track: Track.fromJson((json['track'] as Map?) ?? {}),
      localAudioPath: (json['localAudioPath'] as String?) ?? '',
      localArtPath: json['localArtPath'] as String?,
      fileSizeBytes: (json['fileSizeBytes'] as int?) ?? 0,
      downloadedAt:
          DateTime.tryParse((json['downloadedAt'] as String?) ?? '') ??
              DateTime.now(),
    );
  }
}
