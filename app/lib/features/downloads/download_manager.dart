import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../library/library_logic.dart';
import '../search/search_logic.dart';
import '../settings/settings.dart';

enum DownloadStatus {
  queued,
  downloading,
  saving,
  done,
  failed,

  /// Not downloaded: the same song (title + artist) is already in the library.
  duplicate,
}

@immutable
class DownloadJob {
  const DownloadJob({
    required this.meta,
    this.status = DownloadStatus.queued,
    this.received = 0,
    this.total,
    this.error,
    this.findArtwork = false,
  });

  final TrackMetadata meta;

  /// Song added on another device without a known cover URL: ask the server
  /// for it before downloading (unless the album cover is already here).
  final bool findArtwork;
  final DownloadStatus status;
  final int received;
  final int? total;
  final ApiException? error;

  String get videoId => meta.videoId;

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.saving;

  /// 0..1, or null while the size is unknown.
  double? get progress =>
      (total == null || total == 0) ? null : (received / total!).clamp(0.0, 1.0);

  DownloadJob copyWith({DownloadStatus? status, int? received, int? total, ApiException? error}) =>
      DownloadJob(
        meta: meta,
        status: status ?? this.status,
        received: received ?? this.received,
        total: total ?? this.total,
        error: error,
        findArtwork: findArtwork,
      );
}

final downloadManagerProvider = NotifierProvider<DownloadManager, List<DownloadJob>>(
  DownloadManager.new,
);

/// Downloads songs from the home server one at a time and adds them to the
/// library (audio in songs/, one shared cover per album in covers/).
class DownloadManager extends Notifier<List<DownloadJob>> {
  bool _running = false;

  @override
  List<DownloadJob> build() => const [];

  DownloadJob? jobFor(String videoId) {
    for (final j in state) {
      if (j.videoId == videoId) return j;
    }
    return null;
  }

  /// The library song that [meta] would duplicate: same video, or the same
  /// song uploaded again (see [SongIdentities]).
  Future<Song?> findInLibrary(TrackMetadata meta) async {
    for (final s in await ref.read(songsRepositoryProvider).getAll()) {
      if (s.youtubeId == meta.videoId || _same(s, meta)) return s;
    }
    return null;
  }

  /// [s] is [meta]'s song (also when uploaded again as another video).
  ///
  /// A different guest makes it another recording only when the catalog
  /// gave the full credits of both: an album track whose credits it did
  /// not resolve is the song already in the library ("Bancomat" and
  /// "Bancomat" feat. Tinie Tempah, with only one of them credited), not a
  /// second copy to download. This is the same test the online album page
  /// uses, so its "download the missing ones" count is what gets queued.
  static bool _same(Song s, TrackMetadata meta) => sameTrack(
    s.title,
    s.artist,
    meta.title,
    meta.artist,
    creditsKnown: s.creditsResolved && meta.creditsResolved,
  );

  /// One batch at a time: two callers (an album page and the sync engine)
  /// must not both decide from the same library snapshot, or the same song
  /// is queued twice and a running download is dropped from the queue.
  Future<void> _turn = Future<void>.value();

  /// Queues the tracks that are not in the library or already queued
  /// (same video, or same title + artist). Returns how many were added.
  Future<int> enqueueAll(Iterable<TrackMetadata> tracks, {bool findArtwork = false}) {
    final result = _turn.then((_) => _enqueueAll(tracks, findArtwork: findArtwork));
    _turn = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<int> _enqueueAll(Iterable<TrackMetadata> tracks, {bool findArtwork = false}) async {
    final library = await ref.read(songsRepositoryProvider).getAll();
    final videos = <String>{
      for (final s in library)
        if (s.youtubeId != null) s.youtubeId!,
      for (final j in state)
        if (j.status != DownloadStatus.failed && j.status != DownloadStatus.duplicate) j.videoId,
    };
    final byVideo = {
      for (final s in library)
        if (s.youtubeId != null) s.youtubeId!: s,
    };
    // Already queued: the same song (with the same guests, when known).
    final queued = <TrackMetadata>[
      for (final j in state)
        if (j.status != DownloadStatus.failed && j.status != DownloadStatus.duplicate) j.meta,
    ];
    bool isQueued(TrackMetadata m) => queued.any(
      (q) => sameTrack(
        q.title,
        q.artist,
        m.title,
        m.artist,
        creditsKnown: q.creditsResolved && m.creditsResolved,
      ),
    );
    final added = <DownloadJob>[];
    var linked = 0;
    for (final meta in tracks) {
      final existing = byVideo[meta.videoId] ?? library.where((s) => _same(s, meta)).firstOrNull;
      if (existing != null) {
        if (meta.album != null && await _linkAlbum(existing, meta)) linked++;
        continue;
      }
      if (videos.contains(meta.videoId) || isQueued(meta)) continue;
      videos.add(meta.videoId);
      queued.add(meta);
      added.add(DownloadJob(meta: meta, findArtwork: findArtwork));
    }
    if (added.isEmpty) return linked;
    final ids = {for (final j in added) j.videoId};
    state = [...state.where((j) => !ids.contains(j.videoId)), ...added];
    unawaited(_pump());
    return added.length + linked;
  }

  /// Puts [song] also on the album of [meta]. False if it already was.
  Future<bool> _linkAlbum(Song song, TrackMetadata meta) async {
    final link = AlbumLink(
      album: meta.album!,
      albumId: meta.albumId,
      albumArtist: meta.albumArtist,
      trackNumber: meta.trackNumber,
      year: meta.year,
      artworkUrl: meta.artworkUrl,
    );
    if (addAlbumLink(song, link) == null) return false;
    String? cover;
    try {
      cover = await _ensureCover(ref.read(apiProvider), ref.read(appPathsProvider), meta);
    } catch (e) {
      debugPrint('No cover for ${meta.album}: $e'); // the album still shows
    }
    final repo = ref.read(songsRepositoryProvider);
    final fresh = await repo.getById(song.id); // may have changed meanwhile
    final links = fresh == null ? null : addAlbumLink(fresh, link.withCover(cover));
    if (links == null) return false;
    await repo.setOtherAlbums(song.id, encodeAlbumLinks(links));
    return true;
  }

  Future<bool> enqueue(TrackMetadata meta) async => await enqueueAll([meta]) == 1;

  void retry(String videoId) {
    _update(videoId, (j) => DownloadJob(meta: j.meta, findArtwork: j.findArtwork));
    unawaited(_pump());
  }

  /// Removes a queued, finished or failed job (a running one finishes first).
  void remove(String videoId) {
    state = [
      for (final j in state)
        if (j.videoId != videoId ||
            j.status == DownloadStatus.downloading ||
            j.status == DownloadStatus.saving)
          j,
    ];
  }

  void clearFinished() => state = [
    for (final j in state)
      if (j.status != DownloadStatus.done && j.status != DownloadStatus.duplicate) j,
  ];

  // -- worker -------------------------------------------------------------------

  void _update(String videoId, DownloadJob Function(DownloadJob) change) {
    state = [for (final j in state) j.videoId == videoId ? change(j) : j];
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final next = state.where((j) => j.status == DownloadStatus.queued).firstOrNull;
        if (next == null) break;
        await _process(next);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _process(DownloadJob job) async {
    final api = ref.read(apiProvider);
    final paths = ref.read(appPathsProvider);
    final songs = ref.read(songsRepositoryProvider);
    var meta = job.meta;
    final id = meta.videoId;

    // Checked again right before downloading: the library may have changed
    // since the job was queued.
    if (await findInLibrary(meta) != null) {
      _update(id, (j) => j.copyWith(status: DownloadStatus.duplicate));
      return;
    }

    _update(id, (j) => j.copyWith(status: DownloadStatus.downloading, received: 0));
    final partial = File(paths.absolute(AppPaths.relative(AppPaths.songsDir, 'yt_$id.part')));
    String? finalRelative;
    var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final audio = await api.downloadAudio(
        id,
        partial,
        onProgress: (received, total) {
          final now = DateTime.now();
          if (now.difference(lastUpdate) < const Duration(milliseconds: 200) && received != total) {
            return;
          }
          lastUpdate = now;
          _update(id, (j) => j.copyWith(received: received, total: total));
        },
      );

      _update(id, (j) => j.copyWith(status: DownloadStatus.saving));
      finalRelative = AppPaths.relative(AppPaths.songsDir, 'yt_$id.${audio.extension}');
      // Replaces the file in one step (never left without it).
      await partial.rename(paths.absolute(finalRelative));

      if (job.findArtwork && meta.artworkUrl == null) meta = await _withArtwork(api, paths, meta);
      final cover = await _ensureCover(api, paths, meta);
      await songs.insert(
        SongsCompanion.insert(
          youtubeId: Value(id),
          title: meta.title,
          artist: meta.artist,
          durationMs: Value(meta.durationSec == null ? null : meta.durationSec! * 1000),
          filePath: finalRelative,
          coverPath: Value(cover),
          album: Value(meta.album),
          albumArtist: Value(meta.albumArtist),
          albumId: Value(meta.albumId),
          trackNumber: Value(meta.trackNumber),
          year: Value(meta.year),
          sourceTitle: Value(meta.rawTitle),
          artworkUrl: Value(meta.artworkUrl),
          creditsResolved: Value(meta.creditsResolved),
        ),
      );
      _update(id, (j) => j.copyWith(status: DownloadStatus.done));
    } catch (e) {
      debugPrint('Download of $id failed: $e');
      await _deleteQuietly(partial);
      // The file is removed only if no song of the library plays it.
      if (finalRelative != null && !await songs.isFileUsed(finalRelative)) {
        await _deleteQuietly(File(paths.absolute(finalRelative)));
      }
      final error = e is ApiException ? e : ApiException(ApiErrorKind.server, '$e');
      _update(id, (j) => j.copyWith(status: DownloadStatus.failed, error: error));
    }
  }

  /// [meta] with the cover URL the server finds for the video, unless the
  /// album cover is already on this device. Never fails.
  Future<TrackMetadata> _withArtwork(LpApi api, AppPaths paths, TrackMetadata meta) async {
    if (await _existingAlbumCover(paths, meta.albumId, meta.album) != null) return meta;
    try {
      final found = (await api.metadata(meta.videoId)).artworkUrl;
      return found == null ? meta : meta.copyWithArtwork(found);
    } catch (e) {
      debugPrint('No cover found for ${meta.videoId}: $e');
      return meta;
    }
  }

  /// One cover per album (shared by its songs), else one per video.
  /// A missing cover never fails the download.
  Future<String?> _ensureCover(LpApi api, AppPaths paths, TrackMetadata meta) async {
    final url = meta.artworkUrl;
    if (url == null) return _existingAlbumCover(paths, meta.albumId, meta.album);
    final ext = switch (Uri.tryParse(url)?.path.split('.').last.toLowerCase()) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
    final stem = meta.albumId != null && meta.album != null
        ? albumCoverStem(meta.albumId!, meta.album!)
        : 'yt_${meta.videoId}';
    final name = '$stem.$ext';
    final relative = AppPaths.relative(AppPaths.coversDir, name);
    final file = File(paths.absolute(relative));
    if (await file.exists() && await file.length() > 0) return relative;
    try {
      await api.downloadImage(url, file);
      return relative;
    } catch (e) {
      debugPrint('Cover not downloaded ($url): $e');
      await _deleteQuietly(file);
      return null;
    }
  }

  /// The cover already downloaded for album [albumId], whatever its format:
  /// the one of this edition, else the one saved before editions had their
  /// own (`album_<id>`).
  static Future<String?> _existingAlbumCover(AppPaths paths, String? albumId, String? album) async {
    if (albumId == null || album == null) return null;
    for (final stem in [albumCoverStem(albumId, album), 'album_$albumId']) {
      for (final ext in const ['jpg', 'png', 'webp']) {
        final relative = AppPaths.relative(AppPaths.coversDir, '$stem.$ext');
        final file = File(paths.absolute(relative));
        if (await file.exists() && await file.length() > 0) return relative;
      }
    }
    return null;
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
