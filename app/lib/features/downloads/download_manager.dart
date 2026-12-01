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

  /// The library song that [meta] would duplicate: same video, or same
  /// title and artist (another upload of the same song).
  Future<Song?> findInLibrary(TrackMetadata meta) async {
    final key = songIdentity(meta.title, meta.artist);
    for (final s in await ref.read(songsRepositoryProvider).getAll()) {
      if (s.youtubeId == meta.videoId || songIdentity(s.title, s.artist) == key) return s;
    }
    return null;
  }

  /// Queues the tracks that are not in the library or already queued
  /// (same video, or same title + artist). Returns how many were added.
  Future<int> enqueueAll(Iterable<TrackMetadata> tracks, {bool findArtwork = false}) async {
    final library = await ref.read(songsRepositoryProvider).getAll();
    final taken = <String>{
      for (final s in library) ...[
        if (s.youtubeId != null) 'v:${s.youtubeId}',
        'k:${songIdentity(s.title, s.artist)}',
      ],
      for (final j in state)
        if (j.status != DownloadStatus.failed && j.status != DownloadStatus.duplicate) ...[
          'v:${j.videoId}',
          'k:${songIdentity(j.meta.title, j.meta.artist)}',
        ],
    };
    final added = <DownloadJob>[];
    for (final meta in tracks) {
      final v = 'v:${meta.videoId}';
      final k = 'k:${songIdentity(meta.title, meta.artist)}';
      if (taken.contains(v) || taken.contains(k)) continue;
      taken
        ..add(v)
        ..add(k);
      added.add(DownloadJob(meta: meta, findArtwork: findArtwork));
    }
    if (added.isEmpty) return 0;
    final ids = {for (final j in added) j.videoId};
    state = [...state.where((j) => !ids.contains(j.videoId)), ...added];
    unawaited(_pump());
    return added.length;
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
      final target = File(paths.absolute(finalRelative));
      if (await target.exists()) await target.delete();
      await partial.rename(target.path);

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
          albumId: Value(meta.albumId),
          trackNumber: Value(meta.trackNumber),
          year: Value(meta.year),
          sourceTitle: Value(meta.rawTitle),
          artworkUrl: Value(meta.artworkUrl),
        ),
      );
      _update(id, (j) => j.copyWith(status: DownloadStatus.done));
    } catch (e) {
      debugPrint('Download of $id failed: $e');
      await _deleteQuietly(partial);
      if (finalRelative != null) await _deleteQuietly(File(paths.absolute(finalRelative)));
      final error = e is ApiException ? e : ApiException(ApiErrorKind.server, '$e');
      _update(id, (j) => j.copyWith(status: DownloadStatus.failed, error: error));
    }
  }

  /// [meta] with the cover URL the server finds for the video, unless the
  /// album cover is already on this device. Never fails.
  Future<TrackMetadata> _withArtwork(LpApi api, AppPaths paths, TrackMetadata meta) async {
    if (await _existingAlbumCover(paths, meta.albumId) != null) return meta;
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
    if (url == null) return _existingAlbumCover(paths, meta.albumId);
    final ext = switch (Uri.tryParse(url)?.path.split('.').last.toLowerCase()) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
    final name = meta.albumId != null ? 'album_${meta.albumId}.$ext' : 'yt_${meta.videoId}.$ext';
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

  /// The cover already downloaded for album [albumId], whatever its format.
  static Future<String?> _existingAlbumCover(AppPaths paths, String? albumId) async {
    if (albumId == null) return null;
    for (final ext in const ['jpg', 'png', 'webp']) {
      final relative = AppPaths.relative(AppPaths.coversDir, 'album_$albumId.$ext');
      final file = File(paths.absolute(relative));
      if (await file.exists() && await file.length() > 0) return relative;
    }
    return null;
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
