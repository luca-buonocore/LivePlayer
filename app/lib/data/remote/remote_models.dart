/// JSON models returned by the LivePlayer home server.
library;

int? _int(Object? v) => v is num ? v.round() : null;
String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;

/// A YouTube search result.
class RemoteResult {
  const RemoteResult({
    required this.videoId,
    required this.title,
    required this.channel,
    this.durationSec,
    this.thumbnailUrl,
  });

  factory RemoteResult.fromJson(Map<String, Object?> j) => RemoteResult(
    videoId: j['videoId']! as String,
    title: _str(j['title']) ?? j['videoId']! as String,
    channel: _str(j['channel']) ?? '',
    durationSec: _int(j['durationSec']),
    thumbnailUrl: _str(j['thumbnailUrl']),
  );

  final String videoId;
  final String title;
  final String channel;
  final int? durationSec;
  final String? thumbnailUrl;
}

/// Clean metadata of a video, ready to be saved in the library.
class TrackMetadata {
  const TrackMetadata({
    required this.videoId,
    required this.title,
    required this.artist,
    this.mainArtist,
    required this.rawTitle,
    this.durationSec,
    this.album,
    this.albumArtist,
    this.albumId,
    this.trackNumber,
    this.trackCount,
    this.year,
    this.artworkUrl,
    this.matched = false,
    this.creditsResolved = false,
  });

  factory TrackMetadata.fromJson(Map<String, Object?> j) => TrackMetadata(
    videoId: j['videoId']! as String,
    title: _str(j['title']) ?? j['videoId']! as String,
    artist: _str(j['artist']) ?? '',
    mainArtist: _str(j['mainArtist']),
    rawTitle: _str(j['rawTitle']) ?? _str(j['title']) ?? '',
    durationSec: _int(j['durationSec']),
    album: _str(j['album']),
    albumArtist: _str(j['albumArtist']),
    albumId: _str(j['albumId']),
    trackNumber: _int(j['trackNumber']),
    trackCount: _int(j['trackCount']),
    year: _int(j['year']),
    artworkUrl: _str(j['artworkUrl']),
    matched: j['matched'] == true,
    creditsResolved: j['creditsResolved'] == true,
  );

  /// The same fields as [TrackMetadata.fromJson] reads (the download queue
  /// is saved with them between launches).
  Map<String, Object?> toJson() => {
    'videoId': videoId,
    'title': title,
    'artist': artist,
    if (mainArtist != null) 'mainArtist': mainArtist,
    'rawTitle': rawTitle,
    if (durationSec != null) 'durationSec': durationSec,
    if (album != null) 'album': album,
    if (albumArtist != null) 'albumArtist': albumArtist,
    if (albumId != null) 'albumId': albumId,
    if (trackNumber != null) 'trackNumber': trackNumber,
    if (trackCount != null) 'trackCount': trackCount,
    if (year != null) 'year': year,
    if (artworkUrl != null) 'artworkUrl': artworkUrl,
    'matched': matched,
    'creditsResolved': creditsResolved,
  };

  /// Metadata of one track of [album], as resolved by the server.
  factory TrackMetadata.fromAlbumTrack(AlbumInfo album, AlbumTrack t) => TrackMetadata(
    videoId: t.videoId!,
    title: t.title,
    artist: t.artist,
    mainArtist: t.artist.split(',').first.trim(),
    rawTitle: t.youtubeTitle ?? t.title,
    durationSec: t.durationSec,
    album: album.name,
    albumArtist: album.artist,
    albumId: album.albumId,
    trackNumber: t.trackNumber,
    trackCount: album.trackCount,
    year: album.year,
    artworkUrl: album.artworkUrl,
    matched: true,
    creditsResolved: t.creditsResolved,
  );

  final String videoId;
  final String title;
  final String artist;
  final String? mainArtist;

  /// Original YouTube title.
  final String rawTitle;
  final int? durationSec;
  final String? album;
  final String? albumArtist;
  final String? albumId;
  final int? trackNumber;
  final int? trackCount;
  final int? year;
  final String? artworkUrl;

  /// True when the song was found in the music catalog.
  final bool matched;

  /// True only when the server resolved the full catalog credit list.
  final bool creditsResolved;

  /// Worth offering "download the whole album?".
  bool get hasAlbum => albumId != null && (trackCount ?? 0) > 1;

  TrackMetadata copyWithArtwork(String url) => TrackMetadata(
    videoId: videoId,
    title: title,
    artist: artist,
    mainArtist: mainArtist,
    rawTitle: rawTitle,
    durationSec: durationSec,
    album: album,
    albumArtist: albumArtist,
    albumId: albumId,
    trackNumber: trackNumber,
    trackCount: trackCount,
    year: year,
    artworkUrl: url,
    matched: matched,
    creditsResolved: creditsResolved,
  );
}

class AlbumTrack {
  const AlbumTrack({
    required this.title,
    required this.artist,
    this.trackNumber,
    this.durationSec,
    this.videoId,
    this.youtubeTitle,
    this.creditsResolved = false,
  });

  factory AlbumTrack.fromJson(Map<String, Object?> j) => AlbumTrack(
    title: _str(j['title']) ?? '',
    artist: _str(j['artist']) ?? '',
    trackNumber: _int(j['trackNumber']),
    durationSec: _int(j['durationSec']),
    videoId: _str(j['videoId']),
    youtubeTitle: _str(j['youtubeTitle']),
    creditsResolved: j['creditsResolved'] == true,
  );

  final String title;
  final String artist;
  final int? trackNumber;
  final int? durationSec;

  /// Null when no matching YouTube upload was found.
  final String? videoId;
  final String? youtubeTitle;
  final bool creditsResolved;
}

class AlbumInfo {
  const AlbumInfo({
    required this.albumId,
    required this.name,
    required this.artist,
    required this.tracks,
    this.year,
    this.artworkUrl,
  });

  factory AlbumInfo.fromJson(Map<String, Object?> j) => AlbumInfo(
    albumId: j['albumId']! as String,
    name: _str(j['name']) ?? '',
    artist: _str(j['artist']) ?? '',
    year: _int(j['year']),
    artworkUrl: _str(j['artworkUrl']),
    tracks: [
      for (final t in (j['tracks'] as List<Object?>? ?? const []))
        AlbumTrack.fromJson(t! as Map<String, Object?>),
    ],
  );

  final String albumId;
  final String name;
  final String artist;
  final int? year;
  final String? artworkUrl;
  final List<AlbumTrack> tracks;

  int get trackCount => tracks.length;
}

/// Album search result (tracks come from [LpApi.album]).
class AlbumSummary {
  const AlbumSummary({
    required this.albumId,
    required this.name,
    required this.artist,
    required this.trackCount,
    this.year,
    this.artworkUrl,
    this.recordType,
  });

  factory AlbumSummary.fromJson(Map<String, Object?> j) => AlbumSummary(
    albumId: j['albumId']! as String,
    name: _str(j['name']) ?? '',
    artist: _str(j['artist']) ?? '',
    trackCount: _int(j['trackCount']) ?? 0,
    year: _int(j['year']),
    artworkUrl: _str(j['artworkUrl']),
    recordType: _str(j['recordType']),
  );

  final String albumId;
  final String name;
  final String artist;
  final int trackCount;
  final int? year;
  final String? artworkUrl;

  /// "album", "ep", "single", "compile".
  final String? recordType;

  String get kindLabel => switch (recordType) {
    'ep' => 'EP',
    'single' => 'Singolo',
    'compile' => 'Raccolta',
    _ => 'Album',
  };
}

class ArtistSummary {
  const ArtistSummary({
    required this.artistId,
    required this.name,
    this.pictureUrl,
    this.albumCount,
  });

  factory ArtistSummary.fromJson(Map<String, Object?> j) => ArtistSummary(
    artistId: j['artistId']! as String,
    name: _str(j['name']) ?? '',
    pictureUrl: _str(j['pictureUrl']),
    albumCount: _int(j['albumCount']),
  );

  final String artistId;
  final String name;
  final String? pictureUrl;
  final int? albumCount;
}
