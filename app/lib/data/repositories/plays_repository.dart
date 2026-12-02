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
        ),
      );

  Future<void> setListened(int id, int listenedMs) => (_db.update(
    _db.plays,
  )..where((p) => p.id.equals(id))).write(PlaysCompanion(listenedMs: Value(listenedMs)));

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
