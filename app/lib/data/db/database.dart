import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../core/app_paths.dart';
import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [Songs, Playlists, PlaylistSongs, QueueItems, PlayerSnapshots],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the on-device database inside the app storage root.
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'liveplayer',
      native: const DriftNativeOptions(
        databaseDirectory: AppPaths.resolveRootDirectory,
      ),
    ),
  );

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(songs, songs.album);
        await m.addColumn(songs, songs.albumId);
        await m.addColumn(songs, songs.trackNumber);
        await m.addColumn(songs, songs.year);
        await m.addColumn(songs, songs.sourceTitle);
      }
      if (from < 3) {
        await m.addColumn(playlists, playlists.coverPath);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
