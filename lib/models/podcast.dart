class PodcastShow {
  final String id;
  final String title;
  final String author;
  final String feedUrl;
  final String artworkUrl;
  final String genre;
  final String description;

  const PodcastShow({
    required this.id,
    required this.title,
    required this.author,
    required this.feedUrl,
    required this.artworkUrl,
    this.genre = 'Podcast',
    this.description = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'feedUrl': feedUrl,
        'artworkUrl': artworkUrl,
        'genre': genre,
        'description': description,
      };

  factory PodcastShow.fromJson(Map json) {
    return PodcastShow(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Podcast',
      author: (json['author'] as String?) ?? 'Unknown Host',
      feedUrl: (json['feedUrl'] as String?) ?? '',
      artworkUrl: (json['artworkUrl'] as String?) ?? '',
      genre: (json['genre'] as String?) ?? 'Podcast',
      description: (json['description'] as String?) ?? '',
    );
  }
}

class PodcastEpisode {
  final String id;
  final String showId;
  final String showTitle;
  final String author;
  final String title;
  final String description;
  final String audioUrl;
  final String artworkUrl;
  final Duration duration;
  final DateTime? pubDate;

  const PodcastEpisode({
    required this.id,
    required this.showId,
    required this.showTitle,
    required this.author,
    required this.title,
    required this.description,
    required this.audioUrl,
    required this.artworkUrl,
    required this.duration,
    this.pubDate,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'showId': showId,
        'showTitle': showTitle,
        'author': author,
        'title': title,
        'description': description,
        'audioUrl': audioUrl,
        'artworkUrl': artworkUrl,
        'durationMs': duration.inMilliseconds,
        'pubDate': pubDate?.toIso8601String(),
      };

  factory PodcastEpisode.fromJson(Map json) {
    return PodcastEpisode(
      id: (json['id'] as String?) ?? '',
      showId: (json['showId'] as String?) ?? '',
      showTitle: (json['showTitle'] as String?) ?? 'Podcast',
      author: (json['author'] as String?) ?? 'Unknown Host',
      title: (json['title'] as String?) ?? 'Untitled Episode',
      description: (json['description'] as String?) ?? '',
      audioUrl: (json['audioUrl'] as String?) ?? '',
      artworkUrl: (json['artworkUrl'] as String?) ?? '',
      duration: Duration(
        milliseconds: (json['durationMs'] as int?) ?? 1800000,
      ),
      pubDate: DateTime.tryParse((json['pubDate'] as String?) ?? ''),
    );
  }
}
