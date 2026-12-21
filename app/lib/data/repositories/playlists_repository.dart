import 'package:drift/drift.dart';

import '../../core/list_utils.dart';
import '../db/database.dart';
import 'songs_repository.dart' show SyncKind;

class PlaylistSummary {
  const PlaylistSummary(this.playlist, this.songCount);
  final Playlist playlist;
  final int songCount;
}

class PlaylistEntry {
  const PlaylistEntry({required this.entryId, required this.position, required this.song});
  final int entryId;
  final int position;
  final Song song;
}

/// Playlists and their ordered entries.
///
/// Invariant: for every playlist the entry positions are exactly 0..n-1.
/// Every mutation runs in a transaction to keep it that way.
class PlaylistsRepository {
  PlaylistsRepository(this._db);
  final AppDatabase _db;

  $PlaylistsTable get _playlists => _db.playlists;
  $PlaylistSongsTable get _entries => _db.playlistSongs;

  // -- playlists --------------------------------------------------------------

  Stream<List<PlaylistSummary>> watchPlaylists() {
    final count = _entries.id.count();
    final query =
        _db.select(_playlists).join([
            leftOuterJoin(_entries, _entries.playlistId.equalsExp(_playlists.id)),
          ])
          ..addColumns([count])
          ..groupBy([_playlists.id])
          ..orderBy([OrderingTerm.desc(_playlists.updatedAt)]);
    return query.watch().map(
      (rows) => [
        for (final row in rows) PlaylistSummary(row.readTable(_playlists), row.read(count) ?? 0),
      ],
    );
  }

  Stream<Playlist?> watchPlaylist(int id) =>
      (_db.select(_playlists)..where((t) => t.id.equals(id))).watchSingleOrNull();

  Future<int> create(String name) => _db
      .into(_playlists)
      .insert(PlaylistsCompanion.insert(name: name.trim(), uid: Value(newUid())));

  Future<List<Playlist>> getAll() => _db.select(_playlists).get();

  Future<void> rename(int id, String name) =>
      (_db.update(_playlists)..where((t) => t.id.equals(id))).write(
        PlaylistsCompanion(name: Value(name.trim()), updatedAt: Value(DateTime.now())),
      );

  /// Sets (or with null removes) the playlist picture.
  Future<void> setCover(int id, String? coverPath) =>
      (_db.update(_playlists)..where((t) => t.id.equals(id))).write(
        PlaylistsCompanion(coverPath: Value(coverPath), updatedAt: Value(DateTime.now())),
      );

  /// Deletes the playlist. It leaves a tombstone so the deletion reaches the
  /// other devices; [deletedAt] is the time of a deletion made on another one.
  Future<void> delete(int id, {DateTime? deletedAt}) => _db.transaction(() async {
    final playlist = await (_db.select(
      _playlists,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    final uid = playlist?.uid;
    if (uid != null) {
      await _db
          .into(_db.syncTombstones)
          .insertOnConflictUpdate(
            SyncTombstonesCompanion.insert(
              kind: SyncKind.playlist,
              key: uid,
              deletedAt: deletedAt ?? DateTime.now(),
            ),
          );
    }
    await (_db.delete(_entries)..where((t) => t.playlistId.equals(id))).go();
    await (_db.delete(_playlists)..where((t) => t.id.equals(id))).go();
  });

  /// Creates or overwrites the playlist [uid] as it is on another device,
  /// with its time (so it is not sent back as a new change). Returns its id.
  Future<int> applyRemote({
    required String uid,
    required String name,
    required List<int> songIds,
    required DateTime updatedAt,
    Value<String?> coverPath = const Value.absent(),
  }) => _db.transaction(() async {
    final existing = await (_db.select(
      _playlists,
    )..where((t) => t.uid.equals(uid))).getSingleOrNull();
    final int id;
    if (existing == null) {
      id = await _db
          .into(_playlists)
          .insert(
            PlaylistsCompanion.insert(
              name: name,
              uid: Value(uid),
              coverPath: coverPath,
              updatedAt: Value(updatedAt),
            ),
          );
    } else {
      id = existing.id;
      await (_db.update(_playlists)..where((t) => t.id.equals(id))).write(
        PlaylistsCompanion(name: Value(name), coverPath: coverPath, updatedAt: Value(updatedAt)),
      );
      await (_db.delete(_entries)..where((t) => t.playlistId.equals(id))).go();
    }
    for (var i = 0; i < songIds.length; i++) {
      await _db
          .into(_entries)
          .insert(PlaylistSongsCompanion.insert(playlistId: id, songId: songIds[i], position: i));
    }
    return id;
  });

  // -- entries -----------------------------------------------------------------

  Stream<List<PlaylistEntry>> watchEntries(int playlistId) =>
      _entriesQuery(playlistId).watch().map(_mapEntries);

  Future<List<PlaylistEntry>> getEntries(int playlistId) async =>
      _mapEntries(await _entriesQuery(playlistId).get());

  /// The covers of the first albums in the playlist, at most [limit], each
  /// album once (its songs may have a file each).
  Stream<List<String>> watchCovers(int playlistId, {int limit = 4}) {
    final query =
        _db.selectOnly(_entries).join([
            innerJoin(_db.songs, _db.songs.id.equalsExp(_entries.songId), useColumns: false),
          ])
          ..addColumns([_db.songs.coverPath, _db.songs.album, _db.songs.albumId])
          ..where(_entries.playlistId.equals(playlistId) & _db.songs.coverPath.isNotNull())
          ..orderBy([OrderingTerm.asc(_entries.position)])
          ..limit(200);
    return query.watch().map((rows) {
      final byAlbum = <String, String>{};
      for (final row in rows) {
        final cover = row.read(_db.songs.coverPath)!;
        final album = row.read(_db.songs.albumId) ?? row.read(_db.songs.album) ?? cover;
        byAlbum.putIfAbsent(album, () => cover);
        if (byAlbum.length == limit) break;
      }
      return byAlbum.values.toList();
    });
  }

  JoinedSelectStatement<HasResultSet, dynamic> _entriesQuery(int playlistId) =>
      _db.select(_entries).join([innerJoin(_db.songs, _db.songs.id.equalsExp(_entries.songId))])
        ..where(_entries.playlistId.equals(playlistId))
        ..orderBy([OrderingTerm.asc(_entries.position)]);

  List<PlaylistEntry> _mapEntries(List<TypedResult> rows) => [
    for (final row in rows)
      PlaylistEntry(
        entryId: row.readTable(_entries).id,
        position: row.readTable(_entries).position,
        song: row.readTable(_db.songs),
      ),
  ];

  /// Appends [songId] at the end of the playlist.
  Future<void> addSong(int playlistId, int songId) => addSongs(playlistId, [songId]);

  /// Appends [songIds] (e.g. a whole album) at the end, in this order.
  Future<void> addSongs(int playlistId, List<int> songIds) => _db.transaction(() async {
    final count = _entries.id.count();
    final current =
        await (_db.selectOnly(_entries)
              ..addColumns([count])
              ..where(_entries.playlistId.equals(playlistId)))
            .map((r) => r.read(count) ?? 0)
            .getSingle();
    for (var i = 0; i < songIds.length; i++) {
      await _db
          .into(_entries)
          .insert(
            PlaylistSongsCompanion.insert(
              playlistId: playlistId,
              songId: songIds[i],
              position: current + i,
            ),
          );
    }
    await touch(playlistId);
  });

  /// Removes one entry and closes the gap in positions.
  Future<void> removeEntry(int entryId) => _db.transaction(() async {
    final entry = await (_db.select(
      _entries,
    )..where((t) => t.id.equals(entryId))).getSingleOrNull();
    if (entry == null) return;
    await (_db.delete(_entries)..where((t) => t.id.equals(entryId))).go();
    await _db.customUpdate(
      'UPDATE playlist_songs SET position = position - 1 '
      'WHERE playlist_id = ? AND position > ?',
      variables: [Variable.withInt(entry.playlistId), Variable.withInt(entry.position)],
      updates: {_entries},
    );
    await touch(entry.playlistId);
  });

  /// Moves the entry at position [from] so that it ends up at position [to].
  Future<void> moveEntry(int playlistId, int from, int to) => _db.transaction(() async {
    if (from == to) return;
    final ids = await _orderedEntryIds(playlistId);
    await _writePositions(ids, moveItem(ids, from, to));
    await touch(playlistId);
  });

  /// Removes [songId] from every playlist (used when deleting a song).
  Future<void> removeSongEverywhere(int songId) => _db.transaction(() async {
    final affected =
        await (_db.selectOnly(_entries, distinct: true)
              ..addColumns([_entries.playlistId])
              ..where(_entries.songId.equals(songId)))
            .map((r) => r.read(_entries.playlistId)!)
            .get();
    await (_db.delete(_entries)..where((t) => t.songId.equals(songId))).go();
    for (final playlistId in affected) {
      final ids = await _orderedEntryIds(playlistId);
      await _writePositions(null, ids);
      await touch(playlistId);
    }
  });

  Future<List<int>> _orderedEntryIds(int playlistId) =>
      (_db.select(_entries)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .map((e) => e.id)
          .get();

  /// Writes position = index for every id in [newOrder] whose index changed.
  Future<void> _writePositions(List<int>? oldOrder, List<int> newOrder) async {
    for (var i = 0; i < newOrder.length; i++) {
      if (oldOrder != null && oldOrder[i] == newOrder[i]) continue;
      await (_db.update(
        _entries,
      )..where((t) => t.id.equals(newOrder[i]))).write(PlaylistSongsCompanion(position: Value(i)));
    }
  }

  /// Marks the playlist as changed now and returns the new time (used by
  /// the sync engine when a picture reaches the server after the playlist
  /// itself was already sent).
  Future<DateTime> touch(int playlistId) async {
    final now = DateTime.now();
    await (_db.update(
      _playlists,
    )..where((t) => t.id.equals(playlistId))).write(PlaylistsCompanion(updatedAt: Value(now)));
    return now;
  }
}
