import 'package:drift/drift.dart';

import '../db/database.dart';

/// The listening history, for the yearly recap ("Wrapped").
class PlaysRepository {
  PlaysRepository(this._db);
  final AppDatabase _db;

  /// Notes that [song] is being listened to; returns the row id, to update
  /// [listenedMs] while it keeps playing.
  Future<int> start(Song song, {required DateTime at, required int listenedMs}) => _db
      .into(_db.plays)
      .insert(
        PlaysCompanion.insert(
          songId: Value(song.id),
          title: song.title,
          artist: song.artist,
          album: Value(song.album),
          playedAt: at,
          listenedMs: listenedMs,
          uid: Value(newUid()),
        ),
      );

  Future<void> setListened(int id, int listenedMs) =>
      (_db.update(_db.plays)..where((p) => p.id.equals(id))).write(
        PlaysCompanion(listenedMs: Value(listenedMs), synced: const Value(false)),
      );

  // -- sync with the other devices of the account -------------------------------

  /// Listens the server does not have yet (or has with less time).
  Future<List<Play>> unsynced({int limit = 2000}) =>
      (_db.select(_db.plays)
            ..where((p) => p.synced.equals(false) & p.uid.isNotNull())
            ..orderBy([(p) => OrderingTerm.asc(p.id)])
            ..limit(limit))
          .get();

  /// [play] reached the server, unless it grew in the meantime.
  Future<void> markSynced(Play play) =>
      (_db.update(_db.plays)
            ..where((p) => p.id.equals(play.id) & p.listenedMs.equals(play.listenedMs)))
          .write(const PlaysCompanion(synced: Value(true)));

  /// The server lost its data: everything goes again.
  Future<void> markAllUnsynced() =>
      _db.update(_db.plays).write(const PlaysCompanion(synced: Value(false)));

  /// A listen from another device: added, or its time brought up to date.
  Future<void> applyRemote({
    required String uid,
    required int? songId,
    required String title,
    required String artist,
    required String? album,
    required DateTime playedAt,
    required int listenedMs,
  }) async {
    final current = await (_db.select(
      _db.plays,
    )..where((p) => p.uid.equals(uid))).getSingleOrNull();
    if (current == null) {
      await _db
          .into(_db.plays)
          .insert(
            PlaysCompanion.insert(
              songId: Value(songId),
              title: title,
              artist: artist,
              album: Value(album),
              playedAt: playedAt,
              listenedMs: listenedMs,
              uid: Value(uid),
              synced: const Value(true),
            ),
          );
    } else if (listenedMs > current.listenedMs) {
      await (_db.update(_db.plays)..where((p) => p.id.equals(current.id))).write(
        PlaysCompanion(listenedMs: Value(listenedMs)),
      );
    }
  }

  /// The listens of [year], oldest first.
  Future<List<Play>> ofYear(int year) =>
      (_db.select(_db.plays)
            ..where(
              (p) =>
                  p.playedAt.isBiggerOrEqualValue(DateTime(year)) &
                  p.playedAt.isSmallerThanValue(DateTime(year + 1)),
            )
            ..orderBy([(p) => OrderingTerm.asc(p.playedAt)]))
          .get();

  /// The years with at least one listen, latest first.
  Future<List<int>> years() async {
    final first = await (_db.selectOnly(_db.plays)..addColumns([_db.plays.playedAt.min()]))
        .map((r) => r.read(_db.plays.playedAt.min()))
        .getSingleOrNull();
    if (first == null) return const [];
    final now = DateTime.now().year;
    return [for (var y = now; y >= first.year; y--) y];
  }
}
