import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'remote_models.dart';

/// Why a server call failed, in terms the UI can explain.
enum ApiErrorKind {
  /// Server URL or API key missing in the settings.
  notConfigured,

  /// Server not reachable (offline, wrong address, Tailscale off, timeout).
  unreachable,

  /// Wrong API key.
  unauthorized,

  /// Video/album does not exist or is not available.
  notFound,

  /// Server reached, but YouTube/catalog failed.
  server,

  /// YouTube is refusing the server's requests for a while (too many in a
  /// short time): nothing is wrong with the track, try again later.
  rateLimited,
}

class ApiException implements Exception {
  const ApiException(this.kind, [this.detail]);
  final ApiErrorKind kind;
  final String? detail;

  @override
  String toString() => 'ApiException(${kind.name}${detail == null ? '' : ': $detail'})';
}

/// Result of a completed audio download.
class DownloadedAudio {
  const DownloadedAudio({required this.extension, required this.bytes});

  /// Without the dot, e.g. "m4a".
  final String extension;
  final int bytes;
}

typedef ProgressCallback = void Function(int received, int? total);

/// The home server API. Implemented over HTTP, and by fakes in tests.
abstract class LpApi {
  Future<void> checkConnection();

  /// Songs on YouTube; [officialOnly]: only from verified or "Topic"
  /// channels (no re-uploads, lyric videos, fan channels).
  Future<List<RemoteResult>> search(String query, {int limit = 10, bool officialOnly = false});
  Future<TrackMetadata> metadata(String videoId);

  /// Albums from the music catalog (YouTube has no real albums).
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8});

  /// Tracklist, each track matched to a YouTube video when possible.
  Future<AlbumInfo> album(String albumId);

  /// The tracklist of album [albumId] as the catalog has it, without the
  /// YouTube videos (no video ids): quick, to check the library's albums.
  Future<AlbumInfo> albumTracklist(String albumId);

  /// Who album [albumId] is by: its main artists ("Drake, 21 Savage" for a
  /// joint album), never the guests of a track. Null if unknown.
  Future<String?> albumArtist(String albumId);

  /// The picture of the back of a vinyl edition of the album, or null.
  Future<String?> backCover(String artist, String title);

  Future<List<ArtistSummary>> searchArtists(String query, {int limit = 8});

  /// Albums, EPs and singles of an artist, newest first.
  Future<List<AlbumSummary>> artistAlbums(String artistId);

  /// The avatar of the artist's YouTube channel, or null.
  Future<String?> artistPicture(String name);

  /// Streams the audio of [videoId] into [target].
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  });

  /// Songs whose audio was the wrong version: the video to download instead,
  /// by the song's own video id.
  Future<Map<String, String>> audioReplacements();

  /// The favourite artists of [account], and what they released that the
  /// account has not answered about (server: favorites.py).
  Future<List<ArtistSummary>> favoriteArtists(String account);
  Future<void> setFavoriteArtist(String account, ArtistSummary artist, {required bool favorite});
  Future<List<AlbumSummary>> newReleases(String account);
  Future<void> answerRelease(String account, String albumId);

  /// Downloads a cover image from a public URL into [target].
  Future<void> downloadImage(String url, File target);

  /// Library sync between the devices of an account (server: sync.py).
  Future<Map<String, Object?>> sync(Map<String, Object?> body);

  /// Playlist pictures, stored on the server by SHA-256 ([coverId]).
  Future<void> uploadSyncCover(String coverId, List<int> bytes);
  Future<void> downloadSyncCover(String coverId, File target);
}

/// Used while the server is not configured: every call fails politely.
class UnconfiguredApi implements LpApi {
  const UnconfiguredApi();
  Never _fail() => throw const ApiException(ApiErrorKind.notConfigured);

  @override
  Future<void> checkConnection() async => _fail();
  @override
  Future<List<RemoteResult>> search(
    String query, {
    int limit = 10,
    bool officialOnly = false,
  }) async => _fail();
  @override
  Future<TrackMetadata> metadata(String videoId) async => _fail();
  @override
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8}) async => _fail();
  @override
  Future<AlbumInfo> album(String albumId) async => _fail();
  @override
  Future<AlbumInfo> albumTracklist(String albumId) async => _fail();
  @override
  Future<String?> albumArtist(String albumId) async => _fail();
  @override
  Future<String?> backCover(String artist, String title) async => _fail();
  @override
  Future<List<ArtistSummary>> searchArtists(String query, {int limit = 8}) async => _fail();
  @override
  Future<List<AlbumSummary>> artistAlbums(String artistId) async => _fail();
  @override
  Future<String?> artistPicture(String name) async => _fail();
  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async => _fail();
  @override
  Future<Map<String, String>> audioReplacements() async => _fail();
  @override
  Future<List<ArtistSummary>> favoriteArtists(String account) async => _fail();
  @override
  Future<void> setFavoriteArtist(
    String account,
    ArtistSummary artist, {
    required bool favorite,
  }) async => _fail();
  @override
  Future<List<AlbumSummary>> newReleases(String account) async => _fail();
  @override
  Future<void> answerRelease(String account, String albumId) async => _fail();
  @override
  Future<void> downloadImage(String url, File target) async => _fail();
  @override
  Future<Map<String, Object?>> sync(Map<String, Object?> body) async => _fail();
  @override
  Future<void> uploadSyncCover(String coverId, List<int> bytes) async => _fail();
  @override
  Future<void> downloadSyncCover(String coverId, File target) async => _fail();
}

class HttpLpApi implements LpApi {
  HttpLpApi({required String baseUrl, required this.apiKey, http.Client? client})
    : baseUri = Uri.parse(normalizeBaseUrl(baseUrl)),
      _client = client ?? http.Client();

  final Uri baseUri;
  final String apiKey;
  final http.Client _client;

  static const _shortTimeout = Duration(seconds: 30);

  // Album resolution searches YouTube once per track.
  static const _longTimeout = Duration(minutes: 2);

  // Max silence while streaming audio (the server may first need to fetch
  // the file from YouTube).
  static const _idleTimeout = Duration(minutes: 3);

  /// "192.168.1.5:8787" → "http://192.168.1.5:8787" (no trailing slash).
  static String normalizeBaseUrl(String input) {
    var url = input.trim();
    if (url.isEmpty) return url;
    if (!url.contains('://')) url = 'http://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Uri _uri(String path, [Map<String, String>? query]) =>
      baseUri.replace(path: '${baseUri.path}$path', queryParameters: query);

  Map<String, String> get _headers => {'X-Api-Key': apiKey};

  Future<Object?> _getJson(
    Uri uri, {
    Duration timeout = _shortTimeout,
    Map<String, String> headers = const {},
  }) async {
    final http.Response res;
    try {
      res = await _client.get(uri, headers: {..._headers, ...headers}).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.unreachable, 'timeout');
    } on SocketException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    } on http.ClientException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    }
    _checkStatus(res.statusCode, res.body);
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  Future<http.Response> _send(Future<http.Response> Function() request, Duration timeout) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.unreachable, 'timeout');
    } on SocketException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    } on http.ClientException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    }
  }

  static void _checkStatus(int status, [String? body]) {
    if (status >= 200 && status < 300) return;
    throw ApiException(switch (status) {
      401 || 403 => ApiErrorKind.unauthorized,
      404 => ApiErrorKind.notFound,
      429 => ApiErrorKind.rateLimited,
      _ => ApiErrorKind.server,
    }, 'HTTP $status ${body ?? ''}'.trim());
  }

  @override
  Future<void> checkConnection() async {
    // /health is public: it only proves the server is up. A tiny search
    // also proves the API key is right.
    await _getJson(_uri('/health'));
    await search('test', limit: 1);
  }

  @override
  Future<List<RemoteResult>> search(
    String query, {
    int limit = 10,
    bool officialOnly = false,
  }) async {
    final json = await _getJson(
      _uri('/search', {'q': query, 'limit': '$limit', if (officialOnly) 'official': 'true'}),
    );
    return [
      for (final item in json! as List<Object?>)
        RemoteResult.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<TrackMetadata> metadata(String videoId) async =>
      TrackMetadata.fromJson((await _getJson(_uri('/metadata/$videoId')))! as Map<String, Object?>);

  @override
  Future<List<AlbumSummary>> searchAlbums(String query, {int limit = 8}) async {
    final json = await _getJson(_uri('/search/albums', {'q': query, 'limit': '$limit'}));
    return [
      for (final item in json! as List<Object?>)
        AlbumSummary.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<List<ArtistSummary>> searchArtists(String query, {int limit = 8}) async {
    final json = await _getJson(_uri('/search/artists', {'q': query, 'limit': '$limit'}));
    return [
      for (final item in json! as List<Object?>)
        ArtistSummary.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<List<AlbumSummary>> artistAlbums(String artistId) async {
    final json = await _getJson(_uri('/artist/$artistId/albums'));
    return [
      for (final item in json! as List<Object?>)
        AlbumSummary.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<String?> artistPicture(String name) async {
    final json = await _getJson(_uri('/artist/picture', {'name': name}));
    return (json! as Map<String, Object?>)['pictureUrl'] as String?;
  }

  @override
  Future<String?> albumArtist(String albumId) async {
    final json = await _getJson(_uri('/album/$albumId/artist'));
    return (json! as Map<String, Object?>)['artist'] as String?;
  }

  @override
  Future<Map<String, String>> audioReplacements() async =>
      ((await _getJson(_uri('/audio-replacements')))! as Map<String, Object?>)
          .cast<String, String>();

  /// Percent-encoded: headers are ASCII, names are not.
  static Map<String, String> _account(String name) => {'X-LP-Account': Uri.encodeComponent(name)};

  @override
  Future<List<ArtistSummary>> favoriteArtists(String account) async {
    final json = await _getJson(_uri('/favorites/artists'), headers: _account(account));
    return [
      for (final item in json! as List<Object?>)
        ArtistSummary.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<void> setFavoriteArtist(
    String account,
    ArtistSummary artist, {
    required bool favorite,
  }) async {
    final uri = _uri('/favorites/artists/${artist.artistId}');
    final headers = {..._headers, ..._account(account)};
    final res = await _send(
      () => favorite
          ? _client.put(
              uri,
              headers: {...headers, 'Content-Type': 'application/json'},
              body: jsonEncode({
                'artistId': artist.artistId,
                'name': artist.name,
                'pictureUrl': artist.pictureUrl,
              }),
            )
          : _client.delete(uri, headers: headers),
      _shortTimeout,
    );
    _checkStatus(res.statusCode, res.body);
  }

  @override
  Future<List<AlbumSummary>> newReleases(String account) async {
    // The catalog is asked artist by artist: more time than a search.
    final json = await _getJson(
      _uri('/favorites/releases'),
      timeout: _longTimeout,
      headers: _account(account),
    );
    return [
      for (final item in json! as List<Object?>)
        AlbumSummary.fromJson(item! as Map<String, Object?>),
    ];
  }

  @override
  Future<void> answerRelease(String account, String albumId) async {
    final res = await _send(
      () => _client.put(
        _uri('/favorites/releases/$albumId/answered'),
        headers: {..._headers, ..._account(account)},
      ),
      _shortTimeout,
    );
    _checkStatus(res.statusCode, res.body);
  }

  @override
  Future<String?> backCover(String artist, String title) async {
    // MusicBrainz is slow (one request a second): more time than a search.
    final json = await _getJson(
      _uri('/back-cover', {'artist': artist, 'title': title}),
      timeout: _longTimeout,
    );
    return (json! as Map<String, Object?>)['url'] as String?;
  }

  @override
  Future<AlbumInfo> album(String albumId) async => AlbumInfo.fromJson(
    (await _getJson(_uri('/album/$albumId'), timeout: _longTimeout))! as Map<String, Object?>,
  );

  @override
  Future<AlbumInfo> albumTracklist(String albumId) async => AlbumInfo.fromJson(
    (await _getJson(_uri('/album/$albumId/tracklist')))! as Map<String, Object?>,
  );

  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async {
    final request = http.Request('GET', _uri('/download/$videoId'))..headers.addAll(_headers);
    final http.StreamedResponse res;
    try {
      // The server answers only once it has the file: allow a long wait.
      res = await _client.send(request).timeout(_idleTimeout);
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.unreachable, 'timeout');
    } on SocketException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    } on http.ClientException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    }
    if (res.statusCode != 200) {
      final body = await res.stream.bytesToString().catchError((_) => '');
      _checkStatus(res.statusCode, body);
    }

    final total = res.contentLength;
    var received = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in res.stream.timeout(_idleTimeout)) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } on TimeoutException {
      throw const ApiException(ApiErrorKind.unreachable, 'download stalled');
    } on SocketException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    } on http.ClientException catch (e) {
      throw ApiException(ApiErrorKind.unreachable, e.message);
    } finally {
      await sink.close();
    }
    if (total != null && received != total) {
      throw ApiException(ApiErrorKind.unreachable, 'incomplete: $received/$total');
    }

    final ext = Uri.decodeComponent(res.headers['x-lp-ext'] ?? '').trim();
    return DownloadedAudio(
      extension: ext.isNotEmpty ? ext : _extFromContentType(res.headers['content-type']),
      bytes: received,
    );
  }

  static String _extFromContentType(String? type) => switch (type?.split(';').first) {
    'audio/webm' => 'webm',
    'audio/ogg' => 'opus',
    'audio/mpeg' => 'mp3',
    _ => 'm4a',
  };

  @override
  Future<void> downloadImage(String url, File target) async {
    final http.Response res;
    try {
      res = await _client.get(Uri.parse(url)).timeout(_shortTimeout);
    } on Exception catch (e) {
      throw ApiException(ApiErrorKind.unreachable, '$e');
    }
    _checkStatus(res.statusCode);
    await target.writeAsBytes(res.bodyBytes, flush: true);
  }

  @override
  Future<Map<String, Object?>> sync(Map<String, Object?> body) async {
    final res = await _send(
      () => _client.post(
        _uri('/sync'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
      _longTimeout,
    );
    _checkStatus(res.statusCode, res.body);
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>;
  }

  @override
  Future<void> uploadSyncCover(String coverId, List<int> bytes) async {
    final res = await _send(
      () => _client.put(_uri('/sync/covers/$coverId'), headers: _headers, body: bytes),
      _longTimeout,
    );
    _checkStatus(res.statusCode, res.body);
  }

  @override
  Future<void> downloadSyncCover(String coverId, File target) async {
    final res = await _send(
      () => _client.get(_uri('/sync/covers/$coverId'), headers: _headers),
      _longTimeout,
    );
    _checkStatus(res.statusCode);
    await target.writeAsBytes(res.bodyBytes, flush: true);
  }
}
