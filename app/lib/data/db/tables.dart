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

  /// Primary artist credited on the album, separate from track featuring credits.
  TextColumn get albumArtist => text().nullable()();

  /// Catalog album id (Deezer), used to group songs and share the cover.
  TextColumn get albumId => text().nullable()();
  IntColumn get trackNumber => integer().nullable()();
  IntColumn get year => integer().nullable()();

  /// Original YouTube title ("Moonlight (Official Audio)"). Kept so that a
  /// cleaned or edited title never makes a song impossible to find.
  TextColumn get sourceTitle => text().nullable()();

  // -- since schema v4 (sync) ---------------------------------------------------

  /// Last change of the synced fields (title, artist, album, ...); null =
  /// never changed since [addedAt]. Used for last-writer-wins between devices.
  DateTimeColumn get updatedAt => dateTime().nullable()();

  /// Catalog cover URL, so other devices can download the same cover.
  TextColumn get artworkUrl => text().nullable()();

  // -- since schema v5 ----------------------------------------------------------

  /// Other albums the same recording is on (JSON list, see AlbumLink): the
  /// same YouTube video is track 3 of "Rockstar" and of "Rockstar
  /// (International Version)". The file is downloaded once.
  TextColumn get otherAlbums => text().nullable()();

  // -- since schema v6 ----------------------------------------------------------

  /// When the song got a like; null = not liked. Synced.
  DateTimeColumn get likedAt => dateTime().nullable()();

  // -- since schema v10 ---------------------------------------------------------

  /// Whether the catalog gave the full credit list of this track (every
  /// guest). Only when it is known on both sides does a different guest
  /// mean another recording: with it unknown, "Bancomat" and "Bancomat"
  /// feat. Tinie Tempah are the same song, and it is not downloaded twice.
  /// Synced.
  BoolColumn get creditsResolved => boolean().withDefault(const Constant(false))();
}

class Playlists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Picture chosen by the user, relative path inside covers/ (v3).
  TextColumn get coverPath => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  /// Random id shared by the copies of this playlist on every device (v4).
  /// Always set by the app; nullable only because SQLite cannot add a
  /// NOT NULL column without a constant default.
  TextColumn get uid => text().nullable()();
}

/// Things deleted on this device, so the deletion reaches the other devices
/// of the account (v4). [kind] is 'song' (key = YouTube id) or 'playlist'
/// (key = playlist uid).
class SyncTombstones extends Table {
  TextColumn get kind => text()();
  TextColumn get key => text()();
  DateTimeColumn get deletedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {kind, key};
}

/// Ordered playlist entries. Positions are kept contiguous (0..n-1) per
/// playlist. The same song may appear more than once, so entries have their
/// own id.
@TableIndex(name: 'playlist_songs_order', columns: {#playlistId, #position})
class PlaylistSongs extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get playlistId => integer().references(Playlists, #id, onDelete: KeyAction.cascade)();
  IntColumn get songId => integer().references(Songs, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
}

/// Persisted play queue (restored after restart).
class QueueItems extends Table {
  /// Index in play order.
  IntColumn get position => integer()();
  IntColumn get songId => integer().references(Songs, #id, onDelete: KeyAction.cascade)();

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

/// Songs listened to, for the yearly recap (schema v7). A row is written once
/// a song has played for 30 seconds (or half of it, if shorter); [listenedMs]
/// grows while it keeps playing. Title, artist and album are copied, so the
/// recap still knows them after the song is deleted.
class Plays extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The song in the library (no foreign key: it may be deleted later).
  IntColumn get songId => integer().nullable()();
  TextColumn get title => text()();
  TextColumn get artist => text()();
  TextColumn get album => text().nullable()();
  DateTimeColumn get playedAt => dateTime()();
  IntColumn get listenedMs => integer()();

  /// The same listen on every device of the account (schema v9).
  TextColumn get uid => text().nullable()();

  /// Already on the server as it is now.
  BoolColumn get synced => boolean().withDefault(const Constant(false))();
}
