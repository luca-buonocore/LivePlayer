import 'package:drift/drift.dart';

import '../../core/list_utils.dart';
import '../db/database.dart';

class PlaylistSummary {
  const PlaylistSummary(this.playlist, this.songCount);
  final Playlist playlist;
  final int songCount;
}

class PlaylistEntry {
  const PlaylistEntry({
    required this.entryId,
    required this.position,
    required this.song,
  });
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
    final query = _db.select(_playlists).join([
      leftOuterJoin(_entries, _entries.playlistId.equalsExp(_playlists.id)),
    ])
      ..addColumns([count])
      ..groupBy([_playlists.id])
      ..orderBy([OrderingTerm.desc(_playlists.updatedAt)]);
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          PlaylistSummary(row.readTable(_playlists), row.read(count) ?? 0),
      ],
    );
  }

  Stream<Playlist?> watchPlaylist(int id) =>
      (_db.select(_playlists)..where((t) => t.id.equals(id)))
          .watchSingleOrNull();

  Future<int> create(String name) => _db
      .into(_playlists)
      .insert(PlaylistsCompanion.insert(name: name.trim()));

  Future<void> rename(int id, String name) =>
      (_db.update(_playlists)..where((t) => t.id.equals(id))).write(
        PlaylistsCompanion(
          name: Value(name.trim()),
          updatedAt: Value(DateTime.now()),
        ),
      );

  /// Sets (or with null removes) the playlist picture.
  Future<void> setCover(int id, String? coverPath) =>
      (_db.update(_playlists)..where((t) => t.id.equals(id))).write(
        PlaylistsCompanion(coverPath: Value(coverPath)),
      );

  Future<void> delete(int id) => _db.transaction(() async {
    await (_db.delete(_entries)..where((t) => t.playlistId.equals(id))).go();
    await (_db.delete(_playlists)..where((t) => t.id.equals(id))).go();
  });

  // -- entries -----------------------------------------------------------------

  Stream<List<PlaylistEntry>> watchEntries(int playlistId) =>
      _entriesQuery(playlistId).watch().map(_mapEntries);

  Future<List<PlaylistEntry>> getEntries(int playlistId) async =>
      _mapEntries(await _entriesQuery(playlistId).get());

  JoinedSelectStatement<HasResultSet, dynamic> _entriesQuery(int playlistId) =>
      _db.select(_entries).join([
        innerJoin(_db.songs, _db.songs.id.equalsExp(_entries.songId)),
      ])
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
  Future<void> addSong(int playlistId, int songId) => _db.transaction(() async {
    final count = _entries.id.count();
    final current = await (_db.selectOnly(_entries)
          ..addColumns([count])
          ..where(_entries.playlistId.equals(playlistId)))
        .map((r) => r.read(count) ?? 0)
        .getSingle();
    await _db.into(_entries).insert(
      PlaylistSongsCompanion.insert(
        playlistId: playlistId,
        songId: songId,
        position: current,
      ),
    );
    await _touch(playlistId);
  });

  /// Removes one entry and closes the gap in positions.
  Future<void> removeEntry(int entryId) => _db.transaction(() async {
    final entry = await (_db.select(_entries)
          ..where((t) => t.id.equals(entryId)))
        .getSingleOrNull();
    if (entry == null) return;
    await (_db.delete(_entries)..where((t) => t.id.equals(entryId))).go();
    await _db.customUpdate(
      'UPDATE playlist_songs SET position = position - 1 '
      'WHERE playlist_id = ? AND position > ?',
      variables: [
        Variable.withInt(entry.playlistId),
        Variable.withInt(entry.position),
      ],
      updates: {_entries},
    );
    await _touch(entry.playlistId);
  });

  /// Moves the entry at position [from] so that it ends up at position [to].
  Future<void> moveEntry(int playlistId, int from, int to) =>
      _db.transaction(() async {
        if (from == to) return;
        final ids = await _orderedEntryIds(playlistId);
        await _writePositions(ids, moveItem(ids, from, to));
        await _touch(playlistId);
      });

  /// Removes [songId] from every playlist (used when deleting a song).
  Future<void> removeSongEverywhere(int songId) => _db.transaction(() async {
    final affected = await (_db.selectOnly(_entries, distinct: true)
          ..addColumns([_entries.playlistId])
          ..where(_entries.songId.equals(songId)))
        .map((r) => r.read(_entries.playlistId)!)
        .get();
    await (_db.delete(_entries)..where((t) => t.songId.equals(songId))).go();
    for (final playlistId in affected) {
      final ids = await _orderedEntryIds(playlistId);
      await _writePositions(null, ids);
      await _touch(playlistId);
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
      await (_db.update(_entries)..where((t) => t.id.equals(newOrder[i])))
          .write(PlaylistSongsCompanion(position: Value(i)));
    }
  }

  Future<void> _touch(int playlistId) =>
      (_db.update(_playlists)..where((t) => t.id.equals(playlistId)))
          .write(PlaylistsCompanion(updatedAt: Value(DateTime.now())));
}
