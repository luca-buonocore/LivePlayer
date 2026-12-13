import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../../data/db/database.dart';
import '../../data/remote/remote_models.dart';
import '../search/search_logic.dart';

enum SongSort {
  /// Newest first, but songs of the same album stay together in track order.
  recent('Aggiunti di recente'),
  title('Titolo'),
  artist('Artista');

  const SongSort(this.label);
  final String label;
}

/// Groups songs of the same album: by catalog id, else by album + artist name.
String? albumKey(Song song) {
  final album = song.album;
  if (album == null || album.trim().isEmpty) return null;
  final exactName = normalizeForSearch(album);
  if (song.albumId != null) return 'id:${song.albumId}|name:$exactName';
  return 'name:$exactName|${normalizeForSearch(mainArtistOf(song.artist))}';
}

/// Track order inside an album: track number, then title.
int compareTracks(Song a, Song b) {
  final ta = a.trackNumber, tb = b.trackNumber;
  if (ta != tb) {
    if (ta == null) return 1;
    if (tb == null) return -1;
    return ta.compareTo(tb);
  }
  return _compareText(a.title, b.title);
}

int _compareText(String a, String b) => normalizeForSearch(a).compareTo(normalizeForSearch(b));

List<Song> sortSongs(List<Song> songs, SongSort sort) {
  switch (sort) {
    case SongSort.title:
      return [...songs]..sort((a, b) {
        final c = _compareText(a.title, b.title);
        return c != 0 ? c : _compareText(a.artist, b.artist);
      });
    case SongSort.artist:
      return [...songs]..sort((a, b) {
        var c = _compareText(a.artist, b.artist);
        if (c != 0) return c;
        c = _compareText(a.album ?? '', b.album ?? '');
        return c != 0 ? c : compareTracks(a, b);
      });
    case SongSort.recent:
      // Each album is a block placed at the time of its latest song.
      final groups = <String, List<Song>>{};
      for (final s in songs) {
        groups.putIfAbsent(albumKey(s) ?? 'song:${s.id}', () => []).add(s);
      }
      final blocks = groups.values.toList();
      for (final b in blocks) {
        b.sort(compareTracks);
      }
      DateTime latest(List<Song> b) =>
          b.map((s) => s.addedAt).reduce((x, y) => x.isAfter(y) ? x : y);
      int newestId(List<Song> b) => b.map((s) => s.id).reduce((x, y) => x > y ? x : y);
      blocks.sort((a, b) {
        final c = latest(b).compareTo(latest(a));
        return c != 0 ? c : newestId(b).compareTo(newestId(a));
      });
      return [for (final b in blocks) ...b];
  }
}

/// Key of the pseudo-album holding the songs without an album.
const looseSongsKey = 'loose';

class AlbumGroup {
  AlbumGroup(this.key, List<Song> songs, {this.displayName})
    : songs = [...songs]..sort(compareTracks);

  final String key;
  final String? displayName;

  /// In track order.
  final List<Song> songs;

  bool get isLoose => key == looseSongsKey;

  Song get _first => songs.first;
  String get name => displayName ?? _first.album ?? '';

  /// The artist of the album: one name, never the featuring of a track
  /// (an intro with a guest does not make the album a duet). The catalog's
  /// album artist most of its songs carry, else the main artist of most of
  /// its songs; a tie goes to the one of the earlier track.
  String get artist {
    String? mostCommon(Iterable<String?> names) {
      final counts = <String, int>{};
      final display = <String, String>{};
      for (final name in names) {
        final n = name?.trim();
        if (n == null || n.isEmpty) continue;
        final key = normalizeForSearch(n);
        display.putIfAbsent(key, () => n);
        counts.update(key, (c) => c + 1, ifAbsent: () => 1);
      }
      if (counts.isEmpty) return null;
      // Songs are in track order and Dart maps keep insertion order: on a
      // tie the first one found wins.
      var best = counts.keys.first;
      for (final e in counts.entries) {
        if (e.value > counts[best]!) best = e.key;
      }
      return display[best];
    }

    return mostCommon(songs.map((s) => s.albumArtist)) ??
        mostCommon(songs.map((s) => mainArtistOf(s.artist))) ??
        mainArtistOf(_first.artist);
  }

  int? get year => songs.map((s) => s.year).firstWhere((y) => y != null, orElse: () => null);

  /// Any song with a cover (they normally share the same file).
  Song get coverSong => songs.firstWhere((s) => s.coverPath != null, orElse: () => _first);

  int get totalDurationMs => songs.fold(0, (sum, s) => sum + (s.durationMs ?? 0));

  DateTime get lastAdded => songs.map((s) => s.addedAt).reduce((a, b) => a.isAfter(b) ? a : b);
}

/// Albums in the library, most recently added first. Albums are told apart
/// by their exact name: "Rockstar" and "Rockstar (Popstar Edition)" are two
/// albums, with their own cover and songs.
/// A song is also in these albums ([otherAlbumsOf]): the same recording
/// appears in each, with that album's track number and cover.
List<AlbumGroup> groupAlbums(List<Song> songs) {
  final groups = <String, List<Song>>{};
  for (final s in songs) {
    final key = albumKey(s);
    if (key != null) groups.putIfAbsent(key, () => []).add(s);
    for (final link in otherAlbumsOf(s)) {
      final copy = link.applyTo(s);
      final other = albumKey(copy);
      if (other != null && other != key) groups.putIfAbsent(other, () => []).add(copy);
    }
  }
  final albums = [for (final e in groups.entries) AlbumGroup(e.key, e.value)];
  albums.sort((a, b) {
    final c = b.lastAdded.compareTo(a.lastAdded);
    return c != 0 ? c : _compareText(a.name, b.name);
  });
  return albums;
}

/// Songs without an album (imported files, singles not in the catalog),
/// or null when there are none.
AlbumGroup? looseSongs(List<Song> songs) {
  final loose = [
    for (final s in songs)
      if (albumKey(s) == null) s,
  ];
  if (loose.isEmpty) return null;
  return AlbumGroup(looseSongsKey, loose, displayName: 'Brani singoli');
}

/// Album (or the loose-songs group) with [key], if it still exists.
AlbumGroup? findAlbum(List<Song> songs, String key) {
  if (key == looseSongsKey) return looseSongs(songs);
  final albums = groupAlbums(songs);
  return albums.where((a) => a.key == key).firstOrNull ??
      (key.startsWith('id:') && !key.contains('|')
          ? albums.where((a) => catalogAlbumId(a.key) == key.substring(3)).firstOrNull
          : null);
}

class ArtistGroup {
  ArtistGroup(this.name, this.songs);
  final String name;
  final List<Song> songs;

  /// Any song with a cover, to give the artist a face.
  Song get coverSong => songs.firstWhere((s) => s.coverPath != null, orElse: () => songs.first);
}

/// Artists in the library (by exact name, accent/case-insensitive). A song
/// with a featuring is under each of its artists, never under the
/// "Lazza, Sfera Ebbasta" pair.
List<ArtistGroup> groupArtists(List<Song> songs) {
  final groups = <String, (String, List<Song>)>{};
  for (final s in songs) {
    for (final name in creditedArtists(s.artist)) {
      groups.putIfAbsent(normalizeForSearch(name), () => (name, [])).$2.add(s);
    }
  }
  final artists = [for (final (name, list) in groups.values) ArtistGroup(name, list)];
  artists.sort((a, b) => _compareText(a.name, b.name));
  return artists;
}

/// Library albums whose name or artist match every word of [query].
List<AlbumGroup> searchLocalAlbums(List<Song> songs, String query) {
  final q = normalizeForSearch(query);
  if (q.isEmpty) return const [];
  final words = q.split(' ');
  return groupAlbums(songs).where((a) {
    final haystack = normalizeForSearch('${a.name} ${a.artist}');
    return words.every(haystack.contains);
  }).toList()..sort((a, b) {
    // Exact album name first ("Sfera Ebbasta" by Sfera Ebbasta).
    final ea = normalizeForSearch(a.name) == q ? 0 : 1;
    final eb = normalizeForSearch(b.name) == q ? 0 : 1;
    return ea - eb;
  });
}

/// Library artists whose name contains every word of [query].
List<ArtistGroup> searchLocalArtists(List<Song> songs, String query) {
  final q = normalizeForSearch(query);
  if (q.isEmpty) return const [];
  final words = q.split(' ');
  return groupArtists(songs)
      .where((a) => words.every(normalizeForSearch(a.name).contains))
      .toList();
}

/// Stable, album-specific cover stem. Catalog ids alone can be shared by
/// differently named editions, so the exact normalized name participates.
String albumCoverStem(String albumId, String album) {
  var hash = 0x811c9dc5;
  for (final unit in normalizeForSearch(album).codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return 'album_${albumId}_${hash.toRadixString(16).padLeft(8, '0')}';
}

/// The catalog id of a library album downloaded from the online catalog;
/// null for albums grouped by name.

String? catalogAlbumId(String albumKey) {
  if (!albumKey.startsWith('id:')) return null;
  final id = albumKey.substring(3).split('|').first;
  return id.isEmpty ? null : id;
}

/// True when the library has fewer songs of the album than the catalog lists:
/// the online page must open, to download the rest.
bool isIncomplete(AlbumGroup local, int catalogTrackCount) =>
    local.songs.length < catalogTrackCount;

/// Position on the record of track [index] (0-based) of an album with
/// [count] tracks: the first half on side A ("A1", "A2", ...), the rest on
/// side B ("B1", ...), like the back of a vinyl.
String vinylSideCode(int index, int count) {
  final sideA = (count + 1) ~/ 2;
  return index < sideA ? 'A${index + 1}' : 'B${index - sideA + 1}';
}

/// Another album a song is on (same recording, same file).
class AlbumLink {
  const AlbumLink({
    required this.album,
    this.albumId,
    this.albumArtist,
    this.trackNumber,
    this.year,
    this.artworkUrl,
    this.coverPath,
  });

  factory AlbumLink.fromJson(Map<String, Object?> j) => AlbumLink(
    album: j['album'] as String? ?? '',
    albumId: j['albumId'] as String?,
    albumArtist: j['albumArtist'] as String?,
    trackNumber: (j['trackNumber'] as num?)?.toInt(),
    year: (j['year'] as num?)?.toInt(),
    artworkUrl: j['artworkUrl'] as String?,
    coverPath: j['coverPath'] as String?,
  );

  final String album;
  final String? albumId;
  final String? albumArtist;
  final int? trackNumber;
  final int? year;
  final String? artworkUrl;

  /// This album's cover on this device (not synced: each device has its own).
  final String? coverPath;

  /// Synced between devices: everything but the local cover file.
  Map<String, Object?> toJson({bool withCover = true}) => {
    'album': album,
    if (albumId != null) 'albumId': albumId,
    if (albumArtist != null) 'albumArtist': albumArtist,
    if (trackNumber != null) 'trackNumber': trackNumber,
    if (year != null) 'year': year,
    if (artworkUrl != null) 'artworkUrl': artworkUrl,
    if (withCover && coverPath != null) 'coverPath': coverPath,
  };

  AlbumLink withCover(String? path) => AlbumLink(
    album: album,
    albumId: albumId,
    albumArtist: albumArtist,
    trackNumber: trackNumber,
    year: year,
    artworkUrl: artworkUrl,
    coverPath: path,
  );

  /// Same album: same catalog id, else same name.
  bool isAlbum(String? otherAlbum, String? otherId) {
    if (otherAlbum == null || normalizeForSearch(otherAlbum) != normalizeForSearch(album)) {
      return false;
    }
    return albumId == null || otherId == null || albumId == otherId;
  }

  /// [song] as a track of this album. Until this album's own cover is on the
  /// device, the song's cover stands in for it.
  Song applyTo(Song song) => song.copyWith(
    album: Value(album),
    albumId: Value(albumId),
    albumArtist: Value(albumArtist),
    trackNumber: Value(trackNumber),
    year: Value(year ?? song.year),
    coverPath: Value(coverPath ?? song.coverPath),
    artworkUrl: Value(artworkUrl ?? song.artworkUrl),
  );
}

/// [fresh] (the song as the library has it now) on the same album as [old]:
/// a song played from one of its other albums keeps that album's cover and
/// track number when the library changes.
Song sameEdition(Song old, Song fresh) {
  if (old.album == fresh.album && old.albumId == fresh.albumId) return fresh;
  final link = otherAlbumsOf(fresh).where((l) => l.isAlbum(old.album, old.albumId)).firstOrNull;
  return link == null ? fresh : link.applyTo(fresh);
}

List<AlbumLink> otherAlbumsOf(Song song) => decodeAlbumLinks(song.otherAlbums);

List<AlbumLink> decodeAlbumLinks(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    return [
      for (final item in jsonDecode(json) as List<Object?>)
        if (item is Map<String, Object?>) AlbumLink.fromJson(item),
    ];
  } catch (_) {
    return const [];
  }
}

String? encodeAlbumLinks(List<AlbumLink> links) =>
    links.isEmpty ? null : jsonEncode([for (final l in links) l.toJson()]);

/// [song] also on the album of [link], unless it is already its album or
/// one of its others. Null: nothing to change.
List<AlbumLink>? addAlbumLink(Song song, AlbumLink link) {
  if (link.isAlbum(song.album, song.albumId)) return null;
  final links = otherAlbumsOf(song);
  if (links.any((l) => l.isAlbum(link.album, link.albumId))) return null;
  return [...links, link];
}

/// A single: a song without an album. An album of one song is still an
/// album ("CHIEF KEEF" holding "CHIEF KEEF"), with its cover in the crate.
bool isSingle(AlbumGroup album) => album.isLoose;

/// The library split in albums and singles.
class LibraryParts {
  LibraryParts(List<Song> songs) {
    final groups = [...groupAlbums(songs), ?looseSongs(songs)];
    final singleIds = <int>{};
    final albums = <AlbumGroup>[];
    final singles = <Song>[];
    for (final g in groups) {
      if (isSingle(g)) {
        for (final s in g.songs) {
          if (singleIds.add(s.id)) singles.add(s);
        }
      } else {
        albums.add(g);
      }
    }
    this.albums = albums;
    this.singles = singles;
  }

  late final List<AlbumGroup> albums;
  late final List<Song> singles;
}

enum AlbumSort {
  recent('Aggiunti di recente'),
  name('Titolo'),
  artist('Artista'),
  year('Anno di uscita');

  const AlbumSort(this.label);
  final String label;

  static AlbumSort parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? recent;
}

List<AlbumGroup> sortAlbums(List<AlbumGroup> albums, AlbumSort sort) {
  int recent(AlbumGroup a, AlbumGroup b) => b.lastAdded.compareTo(a.lastAdded);
  int year(AlbumGroup a, AlbumGroup b) {
    final ya = a.year, yb = b.year;
    if (ya == yb) return 0;
    if (ya == null) return 1;
    if (yb == null) return -1;
    return yb.compareTo(ya);
  }

  return [...albums]..sort((a, b) {
    final c = switch (sort) {
      AlbumSort.recent => recent(a, b),
      AlbumSort.name => _compareText(a.name, b.name),
      // An artist's albums newest first.
      AlbumSort.artist => () {
        final c = _compareText(a.artist, b.artist);
        return c != 0 ? c : year(a, b);
      }(),
      AlbumSort.year => year(a, b),
    };
    return c != 0 ? c : _compareText(a.name, b.name);
  });
}

/// [song] for the duplicate check: its title, credits, length and every
/// album it is on.
TrackKey songKey(Song song) => TrackKey(
  title: song.title,
  artist: song.artist,
  creditsResolved: song.creditsResolved,
  durationSec: song.durationMs == null ? null : song.durationMs! ~/ 1000,
  albumIds: [song.albumId, for (final l in otherAlbumsOf(song)) l.albumId],
);

/// A track about to be downloaded, for the duplicate check.
TrackKey trackKey(TrackMetadata meta) => TrackKey(
  title: meta.title,
  artist: meta.artist,
  creditsResolved: meta.creditsResolved,
  durationSec: meta.durationSec,
  albumIds: [meta.albumId],
);

/// The songs of [songs] by their [songKey].
TrackIndex<Song> indexSongs(Iterable<Song> songs) {
  final index = TrackIndex<Song>();
  for (final s in songs) {
    index.add(songKey(s), s);
  }
  return index;
}
