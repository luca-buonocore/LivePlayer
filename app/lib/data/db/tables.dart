import 'package:drift/drift.dart';

/// Downloaded or imported tracks.
class Songs extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// YouTube video id; null for files imported from the device.
  TextColumn get youtubeId => text().nullable().unique()();
  TextColumn get title => text()();
  TextColumn get artist => text()();
  IntColumn get durationMs => integer().nullable()();

  /// Relative to the app storage root (see AppPaths). NEVER absolute.
  TextColumn get filePath => text()();

  /// Relative to the app storage root, if a local cover exists. Songs of the
  /// same album share one cover file.
  TextColumn get coverPath => text().nullable()();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();

  // -- since schema v2 ----------------------------------------------------------

  TextColumn get album => text().nullable()();

  /// Catalog album id (Deezer), used to group songs and share the cover.
  TextColumn get albumId => text().nullable()();
  IntColumn get trackNumber => integer().nullable()();
  IntColumn get year => integer().nullable()();

  /// Original YouTube title ("Moonlight (Official Audio)"). Kept so that a
  /// cleaned or edited title never makes a song impossible to find.
  TextColumn get sourceTitle => text().nullable()();
}

class Playlists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Picture chosen by the user, relative path inside covers/ (v3).
  TextColumn get coverPath => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Ordered playlist entries. Positions are kept contiguous (0..n-1) per
/// playlist. The same song may appear more than once, so entries have their
/// own id.
@TableIndex(name: 'playlist_songs_order', columns: {#playlistId, #position})
class PlaylistSongs extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get playlistId =>
      integer().references(Playlists, #id, onDelete: KeyAction.cascade)();
  IntColumn get songId =>
      integer().references(Songs, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
}

/// Persisted play queue (restored after restart).
class QueueItems extends Table {
  /// Index in play order.
  IntColumn get position => integer()();
  IntColumn get songId =>
      integer().references(Songs, #id, onDelete: KeyAction.cascade)();

  /// Index in the unshuffled order.
  IntColumn get originalPosition => integer()();

  @override
  Set<Column> get primaryKey => {position};
}

/// Single-row table (id = 0) with the player state that goes with the queue.
class PlayerSnapshots extends Table {
  IntColumn get id => integer()();
  IntColumn get currentIndex => integer()();
  IntColumn get positionMs => integer()();
  BoolColumn get shuffleEnabled => boolean()();
  TextColumn get repeatMode => text()();

  @override
  Set<Column> get primaryKey => {id};
}
