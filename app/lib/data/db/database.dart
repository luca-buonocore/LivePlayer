import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../core/app_paths.dart';
import 'tables.dart';

part 'database.g.dart';

/// Random URL-safe id (playlist uids, device id).
String newUid() {
  final random = Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(20, (_) => chars[random.nextInt(chars.length)]).join();
}

@DriftDatabase(
  tables: [Songs, Playlists, PlaylistSongs, QueueItems, PlayerSnapshots, SyncTombstones, Plays],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the on-device database inside the app storage root.
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'liveplayer',
      native: const DriftNativeOptions(databaseDirectory: AppPaths.resolveRootDirectory),
    ),
  );

  @override
  int get schemaVersion => 10;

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
      if (from < 4) {
        await m.addColumn(songs, songs.updatedAt);
        await m.addColumn(songs, songs.artworkUrl);
        await m.addColumn(playlists, playlists.uid);
        await m.createTable(syncTombstones);
        for (final p in await select(playlists).get()) {
          await (update(
            playlists,
          )..where((t) => t.id.equals(p.id))).write(PlaylistsCompanion(uid: Value(newUid())));
        }
      }
      if (from < 5) {
        await m.addColumn(songs, songs.otherAlbums);
      }
      if (from < 6) {
        await m.addColumn(songs, songs.likedAt);
      }
      if (from < 7) {
        await m.createTable(plays);
      }
      if (from < 8) {
        await m.addColumn(songs, songs.albumArtist);
      }
      if (from < 9) {
        // A table made above (from < 7) already has them.
        if (from >= 7) {
          await m.addColumn(plays, plays.uid);
          await m.addColumn(plays, plays.synced);
        }
        for (final p in await select(plays).get()) {
          await (update(
            plays,
          )..where((t) => t.id.equals(p.id))).write(PlaysCompanion(uid: Value(newUid())));
        }
      }
      if (from < 10) {
        await m.addColumn(songs, songs.creditsResolved);
        // A song already credited to more than one artist carries the
        // guests the catalog knows: its credit list is complete.
        await customStatement("UPDATE songs SET credits_resolved = 1 WHERE artist LIKE '%,%'");
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
