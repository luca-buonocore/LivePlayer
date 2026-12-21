import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/app_paths.dart';
import 'data/db/database.dart';
import 'data/library_service.dart';
import 'data/repositories/playlists_repository.dart';
import 'data/repositories/plays_repository.dart';
import 'data/repositories/songs_repository.dart';

/// Overridden in main() once the storage root has been resolved.
final appPathsProvider = Provider<AppPaths>(
  (ref) => throw UnimplementedError('appPathsProvider must be overridden'),
);

/// Overridden in main() (and with an in-memory database in tests).
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('databaseProvider must be overridden'),
);

final playlistsRepositoryProvider = Provider<PlaylistsRepository>(
  (ref) => PlaylistsRepository(ref.watch(databaseProvider)),
);

/// The listening history (the yearly recap).
final playsRepositoryProvider = Provider<PlaysRepository>(
  (ref) => PlaysRepository(ref.watch(databaseProvider)),
);

final songsRepositoryProvider = Provider<SongsRepository>(
  (ref) => SongsRepository(ref.watch(databaseProvider), ref.watch(playlistsRepositoryProvider)),
);

final libraryServiceProvider = Provider<LibraryService>(
  (ref) => LibraryService(ref.watch(appPathsProvider), ref.watch(songsRepositoryProvider)),
);

final songsProvider = StreamProvider<List<Song>>(
  (ref) => ref.watch(songsRepositoryProvider).watchAll(),
);

/// Songs with a like, the latest liked first.
final likedSongsProvider = Provider<List<Song>>((ref) {
  final songs = [
    for (final s in ref.watch(songsProvider).value ?? const <Song>[])
      if (s.likedAt != null) s,
  ];
  return songs..sort((a, b) => b.likedAt!.compareTo(a.likedAt!));
});

final playlistsProvider = StreamProvider<List<PlaylistSummary>>(
  (ref) => ref.watch(playlistsRepositoryProvider).watchPlaylists(),
);

final playlistProvider = StreamProvider.family<Playlist?, int>(
  (ref, id) => ref.watch(playlistsRepositoryProvider).watchPlaylist(id),
);

/// The first covers of a playlist, for its sleeve when it has no picture.
final playlistCoversProvider = StreamProvider.family<List<String>, int>(
  (ref, id) => ref.watch(playlistsRepositoryProvider).watchCovers(id),
);

final playlistEntriesProvider = StreamProvider.family<List<PlaylistEntry>, int>(
  (ref, id) => ref.watch(playlistsRepositoryProvider).watchEntries(id),
);
