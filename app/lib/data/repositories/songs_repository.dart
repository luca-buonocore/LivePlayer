import 'package:drift/drift.dart';

import '../../features/library/library_logic.dart' show otherAlbumsOf;
import '../../features/search/search_logic.dart' show mainArtistOf, normalizeForSearch;
import '../db/database.dart';
import 'playlists_repository.dart';

/// Values of [SyncTombstones.kind].
abstract final class SyncKind {
  static const song = 'song';
  static const playlist = 'playlist';
}

/// An album of the catalog, as a song can be put in it.
class CatalogAlbum {
  const CatalogAlbum({
    required this.album,
    required this.albumId,
    this.albumArtist,
    this.coverPath,
    this.artworkUrl,
    this.year,
  });

  final String album;
  final String albumId;
  final String? albumArtist;
  final String? coverPath;
  final String? artworkUrl;
  final int? year;
}

class SongsRepository {
  SongsRepository(this._db, this._playlists);
  final AppDatabase _db;
  final PlaylistsRepository _playlists;

  Stream<List<Song>> watchAll() => (_db.select(
    _db.songs,
  )..orderBy([(t) => OrderingTerm.desc(t.addedAt), (t) => OrderingTerm.desc(t.id)])).watch();

  Future<List<Song>> getAll() => _db.select(_db.songs).get();

  Future<Song?> getById(int id) =>
      (_db.select(_db.songs)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<Song?> findByYoutubeId(String youtubeId) =>
      (_db.select(_db.songs)..where((t) => t.youtubeId.equals(youtubeId))).getSingleOrNull();

  Future<List<Song>> getByIds(Iterable<int> ids) =>
      (_db.select(_db.songs)..where((t) => t.id.isIn(ids))).get();

  /// Fills in a duration that was unknown at import time.
  Future<void> setDurationIfMissing(int songId, int durationMs) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId) & t.durationMs.isNull())).write(
        SongsCompanion(durationMs: Value(durationMs)),
      );

  /// Manual edit of the displayed info. The original YouTube title
  /// (sourceTitle) is never touched, so the song stays findable by it.
  ///
  /// Renaming the album moves the song to the album of the library with
  /// that name (so renaming it back puts it in its album again), else
  /// detaches it from its catalog album and groups it under the new name.
  /// [catalog]: the album as the catalog has it (restoring the original).
  Future<void> updateInfo(
    int songId, {
    required String title,
    required String artist,
    String? album,
    CatalogAlbum? catalog,
  }) async {
    final current = await getById(songId);
    if (current == null) return;
    final keep = album == current.album && current.albumId != null && catalog == null;
    final found = keep || album == null
        ? null
        : catalog ?? await _albumNamed(album, artist, exceptSongId: songId);
    await (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
      SongsCompanion(
        title: Value(title),
        artist: Value(artist),
        album: Value(album),
        albumId: keep ? const Value.absent() : Value(found?.albumId),
        albumArtist: keep ? const Value.absent() : Value(found?.albumArtist),
        coverPath: found?.coverPath == null ? const Value.absent() : Value(found!.coverPath),
        artworkUrl: found?.artworkUrl == null ? const Value.absent() : Value(found!.artworkUrl),
        year: found?.year == null ? const Value.absent() : Value(found!.year),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// A catalog album of the library called [name], the one by [artist]
  /// first.
  Future<CatalogAlbum?> _albumNamed(String name, String artist, {required int exceptSongId}) async {
    final wanted = normalizeForSearch(name);
    final by = normalizeForSearch(mainArtistOf(artist));
    CatalogAlbum? any;
    for (final s in await getAll()) {
      if (s.id == exceptSongId) continue;
      final albums = [
        if (s.album != null && s.albumId != null)
          CatalogAlbum(
            albumId: s.albumId!,
            albumArtist: s.albumArtist,
            coverPath: s.coverPath,
            artworkUrl: s.artworkUrl,
            year: s.year,
            album: s.album!,
          ),
        for (final l in otherAlbumsOf(s))
          if (l.albumId != null)
            CatalogAlbum(
              albumId: l.albumId!,
              albumArtist: l.albumArtist,
              coverPath: l.coverPath,
              artworkUrl: l.artworkUrl,
              year: l.year,
              album: l.album,
            ),
      ];
      for (final a in albums) {
        if (normalizeForSearch(a.album) != wanted) continue;
        if (normalizeForSearch(mainArtistOf(a.albumArtist ?? s.artist)) == by) return a;
        any ??= a;
      }
    }
    return any;
  }

  /// Adds missing catalog credits only while the artist is still the catalog primary.
  /// A different artist value is treated as a user edit and is left untouched.
  Future<void> setCatalogArtistIfUnedited(int songId, String oldArtist, String artist) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId) & t.artist.equals(oldArtist))).write(
        SongsCompanion(artist: Value(artist), updatedAt: Value(DateTime.now())),
      );

  /// Records that the catalog gave every guest credited on this song, so a
  /// track with another guest is known to be another recording.
  /// Credits are never un-resolved, so this only ever sets the flag.
  Future<void> setCreditsResolved(int songId) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId) & t.creditsResolved.not())).write(
        SongsCompanion(creditsResolved: const Value(true), updatedAt: Value(DateTime.now())),
      );

  /// Stores the catalog album credit once, without replacing track-level artists.
  /// Every song of catalog album [albumId] is by [albumArtist] (the album,
  /// not the track: its guests are not in it).
  Future<void> setAlbumArtistOf(String albumId, String albumArtist) =>
      (_db.update(_db.songs)..where(
            (t) => t.albumId.equals(albumId) & t.albumArtist.equalsNullable(albumArtist).not(),
          ))
          .write(SongsCompanion(albumArtist: Value(albumArtist), updatedAt: Value(DateTime.now())));

  Future<void> setCatalogAlbumArtistIfMissing(int songId, String albumArtist) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId) & t.albumArtist.isNull())).write(
        SongsCompanion(albumArtist: Value(albumArtist), updatedAt: Value(DateTime.now())),
      );

  /// Repoints a legacy/shared catalog cover to its edition-specific file.
  Future<void> setCatalogCover(int songId, String coverPath) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
        SongsCompanion(coverPath: Value(coverPath), updatedAt: Value(DateTime.now())),
      );

  /// Applies a change made on another device, keeping its time (so it is
  /// not sent back as a new change).
  Future<void> applyRemote(int songId, SongsCompanion fields) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(fields);

  /// Gives or removes a like, as a change to sync.
  Future<void> setLiked(int songId, bool liked) {
    final now = DateTime.now();
    return (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
      SongsCompanion(likedAt: Value(liked ? now : null), updatedAt: Value(now)),
    );
  }

  /// The song's place on its own album, as a change to sync.
  Future<void> setTrackNumber(int songId, int? trackNumber) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
        SongsCompanion(trackNumber: Value(trackNumber), updatedAt: Value(DateTime.now())),
      );

  /// Sets the other albums of a song ([otherAlbums]: JSON, see AlbumLink),
  /// as a change to sync.
  Future<void> setOtherAlbums(int songId, String? otherAlbums) =>
      (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
        SongsCompanion(otherAlbums: Value(otherAlbums), updatedAt: Value(DateTime.now())),
      );

  /// Makes a linked edition the song's primary album while preserving the audio row.
  Future<void> moveSongToAlbum({
    required int songId,
    required String album,
    required String? albumId,
    required String? albumArtist,
    required int? trackNumber,
    required int? year,
    required String? artworkUrl,
    required String? coverPath,
    required String? otherAlbums,
  }) => (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
    SongsCompanion(
      album: Value(album),
      albumId: Value(albumId),
      albumArtist: Value(albumArtist),
      trackNumber: Value(trackNumber),
      year: Value(year),
      artworkUrl: Value(artworkUrl),
      coverPath: Value(coverPath),
      otherAlbums: Value(otherAlbums),
      updatedAt: Value(DateTime.now()),
    ),
  );

  /// Whether a song (other than [exceptSongId]) plays the audio file
  /// [filePath].
  Future<bool> isFileUsed(String filePath, {int? exceptSongId}) async {
    final row =
        await (_db.select(_db.songs)
              ..where(
                (t) =>
                    t.filePath.equals(filePath) &
                    (exceptSongId == null ? const Constant(true) : t.id.equals(exceptSongId).not()),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Whether a song other than [exceptSongId] uses [coverPath]
  /// (songs of the same album share the cover file, also as another album
  /// of a song).
  Future<bool> isCoverShared(String coverPath, {required int exceptSongId}) async {
    final row =
        await (_db.select(_db.songs)
              ..where(
                (t) =>
                    (t.coverPath.equals(coverPath) | t.otherAlbums.contains(coverPath)) &
                    t.id.equals(exceptSongId).not(),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Adds a song. A downloaded song cancels an earlier deletion of the same
  /// video, so it comes back on the other devices too.
  Future<Song> insert(SongsCompanion song) => _db.transaction(() async {
    final youtubeId = song.youtubeId.present ? song.youtubeId.value : null;
    if (youtubeId != null) {
      await (_db.delete(
        _db.syncTombstones,
      )..where((t) => t.kind.equals(SyncKind.song) & t.key.equals(youtubeId))).go();
    }
    return _db.into(_db.songs).insertReturning(song);
  });

  /// Deletes the record, its playlist entries and any persisted queue items.
  /// Files on disk are handled by the caller (LibraryService).
  ///
  /// A downloaded song leaves a tombstone so the deletion reaches the other
  /// devices; [deletedAt] is the time of a deletion made on another device.
  Future<void> delete(int songId, {DateTime? deletedAt}) => _db.transaction(() async {
    final song = await getById(songId);
    final youtubeId = song?.youtubeId;
    if (youtubeId != null) {
      await _db
          .into(_db.syncTombstones)
          .insertOnConflictUpdate(
            SyncTombstonesCompanion.insert(
              kind: SyncKind.song,
              key: youtubeId,
              deletedAt: deletedAt ?? DateTime.now(),
            ),
          );
    }
    await _playlists.removeSongEverywhere(songId);
    await (_db.delete(_db.queueItems)..where((t) => t.songId.equals(songId))).go();
    await (_db.delete(_db.songs)..where((t) => t.id.equals(songId))).go();
  });
}
