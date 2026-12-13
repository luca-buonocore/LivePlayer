import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../downloads/download_manager.dart';
import '../settings/settings.dart' show apiProvider;
import 'album_check.dart';
import 'library_logic.dart';

/// The catalog tracklist of album [albumId] (no YouTube lookups; a server
/// from before /album/{id}/tracklist gives the full album instead).
Future<AlbumInfo> fetchAlbumTracklist(LpApi api, String albumId) async {
  try {
    return await api.albumTracklist(albumId);
  } on ApiException catch (e) {
    // The server does not know the address at all (not the album).
    if (e.kind != ApiErrorKind.notFound || !(e.detail?.contains('"Not Found"') ?? false)) {
      rethrow;
    }
    return api.album(albumId);
  }
}

/// The tracklist of a library album, to show the tracks it is missing.
/// Null when the server cannot be asked: the album shows its songs only.
final albumTracklistProvider = FutureProvider.autoDispose.family<AlbumInfo?, String>((
  ref,
  albumId,
) async {
  try {
    final info = await fetchAlbumTracklist(ref.read(apiProvider), albumId);
    ref.keepAlive(); // the tracklist does not change
    return info;
  } catch (_) {
    return null;
  }
});

/// The album with its tracks looked up on YouTube: which ones are not
/// there. Asked only for albums with tracks missing (the server keeps it).
final resolvedAlbumProvider = FutureProvider.autoDispose.family<AlbumInfo?, String>((
  ref,
  albumId,
) async {
  try {
    final info = await ref.read(apiProvider).album(albumId);
    ref.keepAlive();
    return info;
  } catch (_) {
    return null;
  }
});

enum MissingTrackState {
  /// Being downloaded.
  coming,

  /// Not on YouTube, or its download failed for good.
  unavailable,

  /// Never downloaded (it can be).
  notDownloaded,
}

/// A track of the album that is not in the library.
class MissingTrack {
  const MissingTrack(this.track, this.state, {this.album});
  final AlbumTrack track;
  final MissingTrackState state;

  /// The album with the track's video, to download it (null if unknown).
  final AlbumInfo? album;

  bool get canDownload => album != null && track.videoId != null;
}

/// The tracks of [tracklist] that no song of [album] is, with why:
/// [resolved] (tracks looked up on YouTube, if known) and [jobs] (the
/// download queue) tell a track that could not be found from one never
/// downloaded.
List<MissingTrack> missingTracks(
  AlbumGroup album,
  AlbumInfo tracklist, {
  AlbumInfo? resolved,
  List<DownloadJob> jobs = const [],
}) {
  final missing = [
    for (final issue in findAlbumIssues(
      album,
      tracklist,
      hasAudio: (_) => true,
      hasCover: (_) => true,
    ))
      if (issue.kind == AlbumIssueKind.missing && issue.track != null) issue.track!,
  ];
  final withVideos = resolved ?? (hasVideos(tracklist) ? tracklist : null);
  return [for (final t in missing) _stateOf(t, tracklist, withVideos, jobs)]
    ..sort((a, b) => (a.track.trackNumber ?? 0) - (b.track.trackNumber ?? 0));
}

/// Whether the tracks of [info] were looked up on YouTube.
bool hasVideos(AlbumInfo info) => info.tracks.any((t) => t.videoId != null);

MissingTrack _stateOf(
  AlbumTrack track,
  AlbumInfo tracklist,
  AlbumInfo? withVideos,
  List<DownloadJob> jobs,
) {
  final resolved = withVideos?.tracks
      .where((t) => t.trackNumber == track.trackNumber && t.title == track.title)
      .firstOrNull;
  final videoId = resolved?.videoId;
  final job = videoId == null
      ? jobs
            .where(
              (j) =>
                  j.meta.albumId == tracklist.albumId &&
                  j.meta.trackNumber == track.trackNumber &&
                  j.meta.title == track.title,
            )
            .firstOrNull
      : DownloadManager.jobCovering(jobs, videoId);
  if (job != null && job.isActive) return MissingTrack(track, MissingTrackState.coming);
  if (job?.status == DownloadStatus.failed) {
    return MissingTrack(
      resolved ?? track,
      MissingTrackState.unavailable,
      album: videoId == null ? null : withVideos,
    );
  }
  if (withVideos != null && resolved != null && videoId == null) {
    return MissingTrack(track, MissingTrackState.unavailable);
  }
  return MissingTrack(
    resolved ?? track,
    MissingTrackState.notDownloaded,
    album: videoId == null ? null : withVideos,
  );
}

/// The songs of [album] with its [missing] tracks in their places (by track
/// number): a song, or a missing track.
List<Object> withMissingTracks(List<Song> songs, List<MissingTrack> missing) {
  final rest = [...missing];
  final out = <Object>[];
  for (final s in songs) {
    final n = s.trackNumber;
    if (n != null) {
      while (rest.isNotEmpty && (rest.first.track.trackNumber ?? 0) < n) {
        out.add(rest.removeAt(0));
      }
    }
    out.add(s);
  }
  return [...out, ...rest];
}
