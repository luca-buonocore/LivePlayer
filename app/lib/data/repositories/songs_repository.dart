import 'package:drift/drift.dart';

import '../db/database.dart';
import 'playlists_repository.dart';

class SongsRepository {
  SongsRepository(this._db, this._playlists);
  final AppDatabase _db;
  final PlaylistsRepository _playlists;

  Stream<List<Song>> watchAll() => (_db.select(_db.songs)
        ..orderBy([
          (t) => OrderingTerm.desc(t.addedAt),
          (t) => OrderingTerm.desc(t.id),
        ]))
      .watch();

  Future<List<Song>> getAll() => _db.select(_db.songs).get();

  Future<Song?> getById(int id) =>
      (_db.select(_db.songs)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<Song?> findByYoutubeId(String youtubeId) =>
      (_db.select(_db.songs)..where((t) => t.youtubeId.equals(youtubeId)))
          .getSingleOrNull();

  Future<List<Song>> getByIds(Iterable<int> ids) =>
      (_db.select(_db.songs)..where((t) => t.id.isIn(ids))).get();

  /// Fills in a duration that was unknown at import time.
  Future<void> setDurationIfMissing(int songId, int durationMs) =>
      (_db.update(_db.songs)
            ..where((t) => t.id.equals(songId) & t.durationMs.isNull()))
          .write(SongsCompanion(durationMs: Value(durationMs)));

  /// Manual edit of the displayed info. The original YouTube title
  /// (sourceTitle) is never touched, so the song stays findable by it.
  ///
  /// Renaming the album detaches the song from its catalog album, so it is
  /// grouped under the new name.
  Future<void> updateInfo(
    int songId, {
    required String title,
    required String artist,
    String? album,
  }) async {
    final current = await getById(songId);
    if (current == null) return;
    await (_db.update(_db.songs)..where((t) => t.id.equals(songId))).write(
      SongsCompanion(
        title: Value(title),
        artist: Value(artist),
        album: Value(album),
        albumId: album == current.album ? const Value.absent() : const Value(null),
      ),
    );
  }

  /// Whether a song other than [exceptSongId] uses [coverPath]
  /// (songs of the same album share the cover file).
  Future<bool> isCoverShared(String coverPath, {required int exceptSongId}) async {
    final row = await (_db.select(_db.songs)
          ..where((t) => t.coverPath.equals(coverPath) & t.id.equals(exceptSongId).not())
          ..limit(1))
        .getSingleOrNull();
    return row != null;
  }

  Future<Song> insert(SongsCompanion song) =>
      _db.into(_db.songs).insertReturning(song);

  /// Deletes the record, its playlist entries and any persisted queue items.
  /// Files on disk are handled by the caller (LibraryService).
  Future<void> delete(int songId) => _db.transaction(() async {
    await _playlists.removeSongEverywhere(songId);
    await (_db.delete(_db.queueItems)..where((t) => t.songId.equals(songId)))
        .go();
    await (_db.delete(_db.songs)..where((t) => t.id.equals(songId))).go();
  });
}
