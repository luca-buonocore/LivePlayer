import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';

/// In-memory server: no network.
class FakeLpApi implements LpApi {
  final failingVideos = <String>{};

  /// Videos whose download fails with this kind of error.
  final failures = <String, ApiErrorKind>{};

  /// The server does not answer at all ([checkConnection] fails too).
  bool serverDown = false;

  /// While set, a download waits on it: before any byte ([holdBeforeData])
  /// or halfway ([holdHalfway]).
  Completer<void>? holdBeforeData;
  Completer<void>? holdHalfway;
  final downloadCalls = <String>[];
  int imageCalls = 0;
  Duration? imageDelay;
  List<ArtistSummary> artists = const [];
  List<AlbumSummary> albums = const [];

  /// Thrown by the catalog calls (e.g. an outdated server: notFound).
  ApiException? catalogError;
  bool imagesFail = false;

  @override
  Future<void> checkConnection() async {
    if (serverDown) throw const ApiException(ApiErrorKind.unreachable, 'off');
  }

  int searchCalls = 0;

  /// What YouTube has besides the official upload (fan channels).
  List<RemoteResult> unofficial = const [];

  @override
  Future<List<RemoteResult>> search(
    String query, {
    int limit = 10,
    bool officialOnly = false,
  }) async {
    searchCalls++;
    return [
      RemoteResult(videoId: 'vid00000001', title: '$query (Official Audio)', channel: 'Artista'),
      if (!officialOnly) ...unofficial,
    ];
  }

  @override
  Future<TrackMetadata> metadata(String videoId) async => meta(videoId);

  Map<String, String> replacements = {};

  @override
  Future<Map<String, String>> audioReplacements() async => replacements;

  /// The favourites of every account, what they released, and the answers.
  final favorites = <ArtistSummary>[];
  List<AlbumSummary> releases = const [];
  final answered = <String>[];

  @override
  Future<List<ArtistSummary>> favoriteArtists(String account) async => [...favorites];

  @override
  Future<void> setFavoriteArtist(
    String account,
    ArtistSummary artist, {
    required bool favorite,
  }) async {
    if (serverDown) throw const ApiException(ApiErrorKind.unreachable, 'off');
    favorites.removeWhere((a) => a.artistId == artist.artistId);
    if (favorite) favorites.add(artist);
  }

  @override
  Future<List<AlbumSummary>> newReleases(String account) async => [
    for (final r in releases)
      if (!answered.contains(r.albumId)) r,
  ];

  @override
  Future<void> answerRelease(String account, String albumId) async => answered.add(albumId);

  @override
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8}) async {
    if (catalogError != null) throw catalogError!;
    return albums;
  }

  /// The catalog: albums with their videos ([album]); [albumTracklist]
  /// gives them without.
  final catalogAlbums = <String, AlbumInfo>{};
  int albumCalls = 0;
  int tracklistCalls = 0;

  @override
  Future<AlbumInfo> album(String albumId) async {
    albumCalls++;
    return catalogAlbums[albumId] ?? (throw const ApiException(ApiErrorKind.notFound));
  }

  /// A server from before /album/{id}/tracklist.
  bool noTracklist = false;

  @override
  Future<AlbumInfo> albumTracklist(String albumId) async {
    tracklistCalls++;
    tracklistsRunning++;
    if (tracklistsRunning > tracklistsAtOnce) tracklistsAtOnce = tracklistsRunning;
    try {
      if (tracklistDelay != null) await Future<void>.delayed(tracklistDelay!);
      return await _albumTracklist(albumId);
    } finally {
      tracklistsRunning--;
    }
  }

  int tracklistsRunning = 0;
  int tracklistsAtOnce = 0;
  Duration? tracklistDelay;

  Future<AlbumInfo> _albumTracklist(String albumId) async {
    if (serverDown) throw const ApiException(ApiErrorKind.unreachable, 'off');
    if (noTracklist) {
      throw const ApiException(ApiErrorKind.notFound, 'HTTP 404 {"detail":"Not Found"}');
    }
    final a = catalogAlbums[albumId];
    if (a == null) throw const ApiException(ApiErrorKind.notFound);
    return AlbumInfo(
      albumId: a.albumId,
      name: a.name,
      artist: a.artist,
      year: a.year,
      artworkUrl: a.artworkUrl,
      tracks: [
        for (final t in a.tracks)
          AlbumTrack(
            title: t.title,
            artist: t.artist,
            trackNumber: t.trackNumber,
            durationSec: t.durationSec,
            creditsResolved: t.creditsResolved,
          ),
      ],
    );
  }

  @override
  Future<List<ArtistSummary>> searchArtists(String query, {int limit = 8}) async {
    if (catalogError != null) throw catalogError!;
    return artists;
  }

  @override
  Future<List<AlbumSummary>> artistAlbums(String artistId) async => const [];

  final pictures = <String, String>{};

  @override
  Future<String?> artistPicture(String name) async => pictures[name];

  /// Album artists by album id ([albumArtist]).
  final albumArtists = <String, String>{};

  @override
  Future<String?> albumArtist(String albumId) async => albumArtists[albumId];

  /// Back covers by "artist|title" ([backCover]).
  final backCovers = <String, String>{};

  @override
  Future<String?> backCover(String artist, String title) async => backCovers['$artist|$title'];

  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async {
    downloadCalls.add(videoId);
    running++;
    try {
      if (running > mostAtOnce) mostAtOnce = running;
      if (downloadDelay != null) await Future<void>.delayed(downloadDelay!);
      return await _downloadAudio(videoId, target, onProgress: onProgress);
    } finally {
      running--;
    }
  }

  /// Downloads running now, and the most at the same time so far.
  int running = 0;
  int mostAtOnce = 0;
  Duration? downloadDelay;

  Future<DownloadedAudio> _downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async {
    if (serverDown) throw const ApiException(ApiErrorKind.unreachable, 'off');
    final kind = failures[videoId];
    if (kind != null) throw ApiException(kind);
    if (failingVideos.contains(videoId)) {
      throw const ApiException(ApiErrorKind.unreachable, 'offline');
    }
    await holdBeforeData?.future;
    await target.writeAsBytes(List.filled(1000, 7));
    onProgress?.call(500, 1000);
    await holdHalfway?.future;
    onProgress?.call(1000, 1000);
    return const DownloadedAudio(extension: 'm4a', bytes: 1000);
  }

  @override
  Future<void> downloadImage(String url, File target) async {
    imageCalls++;
    if (imageDelay != null) await Future<void>.delayed(imageDelay!);
    if (imagesFail) throw const ApiException(ApiErrorKind.unreachable);
    await target.writeAsBytes([1, 2, 3]);
  }

  /// Shared by the fake devices of a sync test.
  FakeSyncServer syncServer = FakeSyncServer();
  bool syncFails = false;
  bool coversFail = false;

  @override
  Future<Map<String, Object?>> sync(Map<String, Object?> body) async {
    if (syncFails) throw const ApiException(ApiErrorKind.unreachable);
    return syncServer.sync(jsonDecode(jsonEncode(body)) as Map<String, Object?>);
  }

  @override
  Future<void> uploadSyncCover(String coverId, List<int> bytes) async {
    if (coversFail) throw const ApiException(ApiErrorKind.server, 'picture too large');
    syncServer.covers[coverId] = bytes;
  }

  @override
  Future<void> downloadSyncCover(String coverId, File target) async {
    final bytes = syncServer.covers[coverId];
    if (bytes == null) throw const ApiException(ApiErrorKind.notFound);
    await target.writeAsBytes(bytes);
  }
}

/// Same rules as server/liveplayer_server/sync.py (one account).
class FakeSyncServer {
  int rev = 0;
  final songs = <String, Map<String, Object?>>{};
  final playlists = <String, Map<String, Object?>>{};
  Map<String, Object?>? history;
  final devices = <String, Map<String, Object?>>{};
  final covers = <String, List<int>>{};
  int calls = 0;

  Map<String, Object?> sync(Map<String, Object?> body) {
    calls++;
    final since = (body['since']! as num).toInt();
    final reset = since > rev;
    final from = reset ? 0 : since;
    final next = rev + 1;
    var changed = false;
    bool merge(Map<String, Map<String, Object?>> table, Object? incoming) {
      var any = false;
      for (final e in ((incoming as Map?) ?? const {}).entries) {
        final item = Map<String, Object?>.from(e.value as Map);
        final current = table[e.key];
        if (current != null && (item['updatedAt']! as num) <= (current['updatedAt']! as num)) {
          continue;
        }
        table[e.key as String] = {'deleted': false, ...item, 'rev': next};
        any = true;
      }
      return any;
    }

    changed = merge(songs, body['songs']) | merge(playlists, body['playlists']);
    final h = body['searchHistory'] as Map?;
    if (h != null &&
        (history == null || (h['updatedAt'] as num) > (history!['updatedAt']! as num))) {
      history = {...h.cast<String, Object?>(), 'rev': next};
      changed = true;
    }
    if (changed) rev = next;
    final device = (body['device']! as Map).cast<String, Object?>();
    devices[device['id']! as String] = {
      ...device,
      'lastSync': DateTime.now().millisecondsSinceEpoch,
    };
    Map<String, Object?> after(Map<String, Map<String, Object?>> table) => {
      for (final e in table.entries)
        if ((e.value['rev']! as num) > from) e.key: e.value,
    };
    return {
      'account': body['account'],
      'rev': rev,
      'reset': reset,
      'songs': after(songs),
      'playlists': after(playlists),
      'searchHistory': history != null && (history!['rev']! as num) > from ? history : null,
      'devices': devices.values.toList(),
    };
  }
}

TrackMetadata meta(String videoId, {String? albumId = '500', int track = 1}) => TrackMetadata(
  videoId: videoId,
  title: 'Brano $videoId',
  artist: 'Artista',
  rawTitle: 'Artista - Brano $videoId (Official Audio)',
  durationSec: 200,
  album: albumId == null ? null : 'Disco',
  albumId: albumId,
  trackNumber: track,
  trackCount: 10,
  year: 2026,
  artworkUrl: 'https://cdn.example/cover.jpg',
  matched: albumId != null,
);
