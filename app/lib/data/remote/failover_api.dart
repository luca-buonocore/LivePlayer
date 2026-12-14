import 'dart:async';
import 'dart:io';

import 'lp_api.dart';
import 'remote_models.dart';

/// The servers of several PCs (desktop, laptop...): searches and downloads
/// go to whichever is on, so a phone can get songs while at least one PC is
/// on. The library of the account (sync) stays on the first one only, so
/// it is never split in two.
class FailoverLpApi implements LpApi {
  FailoverLpApi(this.servers) : assert(servers.isNotEmpty);

  final List<LpApi> servers;

  LpApi get primary => servers.first;

  /// The server that answered last, for a while.
  int? _working;
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);

  static const probeTimeout = Duration(seconds: 4);
  static const remember = Duration(minutes: 2);

  /// The first server, in order, that answers. Every server is asked at
  /// once, so an unreachable one costs [probeTimeout] at most.
  Future<LpApi> _pick({bool fresh = false}) async {
    final known = _working;
    if (!fresh && known != null && DateTime.now().difference(_checkedAt) < remember) {
      return servers[known];
    }
    final probes = [
      for (final s in servers)
        s.checkConnection().timeout(probeTimeout).then((_) => true, onError: (Object _) => false),
    ];
    for (var i = 0; i < probes.length; i++) {
      if (await probes[i]) {
        _working = i;
        _checkedAt = DateTime.now();
        return servers[i];
      }
    }
    _working = null;
    throw const ApiException(ApiErrorKind.unreachable, 'nessun PC raggiungibile');
  }

  /// [call] on a server that is on; if it goes away meanwhile, once more on
  /// another.
  Future<T> _any<T>(Future<T> Function(LpApi api) call) async {
    final api = await _pick();
    try {
      return await call(api);
    } on ApiException catch (e) {
      if (e.kind != ApiErrorKind.unreachable) rethrow;
      final other = await _pick(fresh: true);
      if (identical(other, api)) rethrow;
      return call(other);
    }
  }

  @override
  Future<void> checkConnection() async => _pick(fresh: true);

  @override
  Future<List<RemoteResult>> search(String query, {int limit = 10, bool officialOnly = false}) =>
      _any((a) => a.search(query, limit: limit, officialOnly: officialOnly));

  @override
  Future<TrackMetadata> metadata(String videoId) => _any((a) => a.metadata(videoId));

  @override
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8}) =>
      _any((a) => a.searchAlbums(query, limit: limit));

  @override
  Future<AlbumInfo> album(String albumId) => _any((a) => a.album(albumId));

  @override
  Future<AlbumInfo> albumTracklist(String albumId) => _any((a) => a.albumTracklist(albumId));

  @override
  Future<String?> albumArtist(String albumId) => _any((a) => a.albumArtist(albumId));

  @override
  Future<String?> backCover(String artist, String title) => _any((a) => a.backCover(artist, title));

  @override
  Future<List<ArtistSummary>> searchArtists(String query, {int limit = 8}) =>
      _any((a) => a.searchArtists(query, limit: limit));

  @override
  Future<List<AlbumSummary>> artistAlbums(String artistId) => _any((a) => a.artistAlbums(artistId));

  @override
  Future<String?> artistPicture(String name) => _any((a) => a.artistPicture(name));

  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) => _any((a) => a.downloadAudio(videoId, target, onProgress: onProgress));

  @override
  Future<Map<String, String>> audioReplacements() => primary.audioReplacements();

  @override
  Future<void> downloadImage(String url, File target) => _any((a) => a.downloadImage(url, target));

  // The library of the account and its favourites: on the first server only.

  @override
  Future<List<ArtistSummary>> favoriteArtists(String account) => primary.favoriteArtists(account);

  @override
  Future<void> setFavoriteArtist(String account, ArtistSummary artist, {required bool favorite}) =>
      primary.setFavoriteArtist(account, artist, favorite: favorite);

  @override
  Future<List<AlbumSummary>> newReleases(String account) => primary.newReleases(account);

  @override
  Future<void> answerRelease(String account, String albumId) =>
      primary.answerRelease(account, albumId);

  @override
  Future<Map<String, Object?>> sync(Map<String, Object?> body) => primary.sync(body);

  @override
  Future<void> uploadSyncCover(String coverId, List<int> bytes) =>
      primary.uploadSyncCover(coverId, bytes);

  @override
  Future<void> downloadSyncCover(String coverId, File target) =>
      primary.downloadSyncCover(coverId, target);
}

/// "a, b c;d" → the normalized addresses, the first one first.
List<String> serverList(String input) => [
  for (final part in input.split(RegExp(r'[\s,;]+')))
    if (part.trim().isNotEmpty) HttpLpApi.normalizeBaseUrl(part),
];
