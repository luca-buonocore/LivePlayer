import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../downloads/download_manager.dart';
import '../library/library_logic.dart';
import '../search/search_logic.dart';
import '../settings/settings.dart';
import '../sync/sync_engine.dart' show syncAutoStartProvider;
import 'release_notifier.dart';

/// Whose favourites: the account, so they are the same on every device; not
/// signed in, this device alone.
final favoritesAccountProvider = Provider<String>(
  (ref) => ref.watch(
    settingsProvider.select(
      (s) => s.isSignedIn
          ? s.accountName
          : s.deviceId.isEmpty
          ? 'device'
          : 'device-${s.deviceId}',
    ),
  ),
);

/// The artists with the heart, as the server has them.
final favoriteArtistsProvider =
    AsyncNotifierProvider<FavoriteArtistsController, List<ArtistSummary>>(
      FavoriteArtistsController.new,
      retry: (_, _) => null,
    );

class FavoriteArtistsController extends AsyncNotifier<List<ArtistSummary>> {
  @override
  Future<List<ArtistSummary>> build() =>
      ref.watch(apiProvider).favoriteArtists(ref.watch(favoritesAccountProvider));

  /// Gives the heart to an artist, or takes it away. [artist] is looked for
  /// in the catalog by [name] when not known. Throws [ApiException].
  Future<void> toggle(String name, {ArtistSummary? artist}) async {
    final api = ref.read(apiProvider);
    final account = ref.read(favoritesAccountProvider);
    final now = await future;
    final wanted = normalizeForSearch(name);
    final old = now.where((a) => normalizeForSearch(a.name) == wanted).firstOrNull;
    if (old != null) {
      await api.setFavoriteArtist(account, old, favorite: false);
      state = AsyncData([
        for (final a in now)
          if (a.artistId != old.artistId) a,
      ]);
    } else {
      final found =
          artist ??
          (await api.searchArtists(
            name,
            limit: 5,
          )).where((a) => normalizeForSearch(a.name) == wanted).firstOrNull;
      if (found == null) throw const ApiException(ApiErrorKind.notFound);
      await api.setFavoriteArtist(account, found, favorite: true);
      state = AsyncData([...now, found]);
      unawaited(ref.read(releaseNotifierProvider)?.askPermission());
    }
    if (ref.mounted) unawaited(ref.read(newReleasesProvider.notifier).check());
  }
}

/// What the favourite artists released and the user has not answered about,
/// without what is already in the library.
final newReleasesProvider = NotifierProvider<NewReleasesController, List<AlbumSummary>>(
  NewReleasesController.new,
);

/// What became of a "yes".
enum ReleaseDownload { queued, notOnYouTube, failed }

class NewReleasesController extends Notifier<List<AlbumSummary>> {
  static const every = Duration(hours: 3);
  static const _atLeast = Duration(minutes: 10);

  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _checking = false;

  /// Put off with a tap outside: asked again at the next start.
  final _later = <String>{};

  @override
  List<AlbumSummary> build() {
    ref.watch(favoritesAccountProvider);
    if (ref.read(syncAutoStartProvider)) {
      // Not among the first things of the start.
      final first = Timer(const Duration(seconds: 12), () => unawaited(check()));
      final timer = Timer.periodic(every, (_) => unawaited(check()));
      final lifecycle = AppLifecycleListener(
        onResume: () {
          if (DateTime.now().difference(_checkedAt) > _atLeast) unawaited(check());
        },
      );
      ref.onDispose(() {
        first.cancel();
        timer.cancel();
        lifecycle.dispose();
      });
    }
    return const [];
  }

  Future<void> check() async {
    final api = ref.read(apiProvider);
    if (_checking || api is UnconfiguredApi) return;
    _checking = true;
    _checkedAt = DateTime.now();
    try {
      final account = ref.read(favoritesAccountProvider);
      final releases = await api.newReleases(account);
      if (!ref.mounted) return;
      final songs = await ref.read(songsRepositoryProvider).getAll();
      if (!ref.mounted) return;
      final pending = <AlbumSummary>[];
      for (final r in releases) {
        if (inLibrary(r, songs)) {
          unawaited(_answer(api, account, r)); // nor on the other devices
        } else if (!_later.contains(r.albumId)) {
          pending.add(r);
        }
      }
      state = pending;
      final notifier = ref.read(releaseNotifierProvider);
      // In front of the app there is the question itself.
      final looking = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (notifier != null) {
        unawaited(notifier.update(pending, quiet: looking));
      }
    } on ApiException catch (e) {
      debugPrint('New releases not known: $e');
    } finally {
      _checking = false;
    }
  }

  /// The album is there, or (a single) its song is.
  static bool inLibrary(AlbumSummary r, List<Song> songs) =>
      findAlbum(songs, 'id:${r.albumId}') != null ||
      songs.any((s) => s.albumId == r.albumId) ||
      (r.trackCount == 1 && songs.any((s) => sameTrack(s.title, s.artist, r.name, r.artist)));

  Future<void> _answer(LpApi api, String account, AlbumSummary r) async {
    try {
      await api.answerRelease(account, r.albumId);
    } on ApiException catch (e) {
      debugPrint('Answer about ${r.name} not sent: $e'); // asked again, then
    }
  }

  void _remove(AlbumSummary r) => state = [
    for (final other in state)
      if (other.albumId != r.albumId) other,
  ];

  /// "No": never asked again, on any device.
  Future<void> refuse(AlbumSummary r) {
    _remove(r);
    return _answer(ref.read(apiProvider), ref.read(favoritesAccountProvider), r);
  }

  void later(AlbumSummary r) {
    _later.add(r.albumId);
    _remove(r);
  }

  /// "Yes": all of it goes to the download queue.
  Future<ReleaseDownload> download(AlbumSummary r) async {
    final api = ref.read(apiProvider);
    final account = ref.read(favoritesAccountProvider);
    later(r); // one question, whatever happens
    final AlbumInfo album;
    try {
      album = await api.album(r.albumId);
    } on ApiException {
      return ReleaseDownload.failed;
    }
    final tracks = [
      for (final t in album.tracks)
        if (t.videoId != null) TrackMetadata.fromAlbumTrack(album, t),
    ];
    // Out today, its audio may not be there yet: asked again another time.
    if (tracks.isEmpty) return ReleaseDownload.notOnYouTube;
    await ref.read(downloadManagerProvider.notifier).enqueueAll(tracks);
    await _answer(api, account, r);
    return ReleaseDownload.queued;
  }
}
