import 'dart:io';

import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';

/// In-memory server: no network.
class FakeLpApi implements LpApi {
  final failingVideos = <String>{};
  final downloadCalls = <String>[];
  int imageCalls = 0;
  List<ArtistSummary> artists = const [];
  List<AlbumSummary> albums = const [];

  /// Thrown by the catalog calls (e.g. an outdated server: notFound).
  ApiException? catalogError;
  bool imagesFail = false;

  @override
  Future<void> checkConnection() async {}

  @override
  Future<List<RemoteResult>> search(String query, {int limit = 10}) async => [
    RemoteResult(videoId: 'vid00000001', title: '$query (Official Audio)', channel: 'Artista'),
  ];

  @override
  Future<TrackMetadata> metadata(String videoId) async => meta(videoId);

  @override
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8}) async {
    if (catalogError != null) throw catalogError!;
    return albums;
  }

  @override
  Future<AlbumInfo> album(String albumId) async => throw UnimplementedError();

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

  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async {
    downloadCalls.add(videoId);
    if (failingVideos.contains(videoId)) {
      throw const ApiException(ApiErrorKind.unreachable, 'offline');
    }
    await target.writeAsBytes(List.filled(1000, 7));
    onProgress?.call(500, 1000);
    onProgress?.call(1000, 1000);
    return const DownloadedAudio(extension: 'm4a', bytes: 1000);
  }

  @override
  Future<void> downloadImage(String url, File target) async {
    imageCalls++;
    if (imagesFail) throw const ApiException(ApiErrorKind.unreachable);
    await target.writeAsBytes([1, 2, 3]);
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
