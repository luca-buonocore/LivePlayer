import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../library/library_logic.dart';
import '../search/search_logic.dart';
import '../settings/settings.dart';
import '../usage/usage.dart';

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
    this.alsoOn = const [],
    this.attempts = 0,
  });

  final TrackMetadata meta;

  /// Song added on another device without a known cover URL: ask the server
  /// for it before downloading (unless the album cover is already here).
  final bool findArtwork;
  final DownloadStatus status;
  final int received;
  final int? total;

  /// Why it failed; on a queued job, why it is waiting to be tried again.
  final ApiException? error;

  /// The same song on other albums (another edition queued while this one
  /// was already coming): once downloaded, it is put on these too.
  final List<TrackMetadata> alsoOn;

  /// Failed tries of this track so far (not counting the times the server
  /// or YouTube were away, which are not the track's fault).
  final int attempts;

  String get videoId => meta.videoId;

  /// Whether this job brings the track of [videoId]: its own video, or the
  /// same song on another album ([alsoOn]).
  bool covers(String videoId) => this.videoId == videoId || alsoOn.any((m) => m.videoId == videoId);

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.saving;

  /// Queued again after a failure: it is tried again by itself.
  bool get isWaiting => status == DownloadStatus.queued && error != null;

  /// 0..1, or null while the size is unknown.
  double? get progress =>
      (total == null || total == 0) ? null : (received / total!).clamp(0.0, 1.0);

  DownloadJob copyWith({
    DownloadStatus? status,
    int? received,
    int? total,
    ApiException? error,
    List<TrackMetadata>? alsoOn,
    int? attempts,
  }) => DownloadJob(
    meta: meta,
    status: status ?? this.status,
    received: received ?? this.received,
    total: total ?? this.total,
    error: error,
    findArtwork: findArtwork,
    alsoOn: alsoOn ?? this.alsoOn,
    attempts: attempts ?? this.attempts,
  );

  Map<String, Object?> toJson() => {
    'meta': meta.toJson(),
    if (findArtwork) 'findArtwork': true,
    if (alsoOn.isNotEmpty) 'alsoOn': [for (final m in alsoOn) m.toJson()],
    if (status == DownloadStatus.failed) 'failed': error?.kind.name ?? ApiErrorKind.server.name,
  };

  /// A job saved by [toJson], as it starts again: queued, unless YouTube
  /// does not have the video at all.
  static DownloadJob? fromJson(Object? json) {
    if (json is! Map) return null;
    final j = json.cast<String, Object?>();
    final meta = j['meta'];
    if (meta is! Map) return null;
    final unavailable = j['failed'] == ApiErrorKind.notFound.name;
    return DownloadJob(
      meta: TrackMetadata.fromJson(meta.cast<String, Object?>()),
      findArtwork: j['findArtwork'] == true,
      alsoOn: [
        for (final m in (j['alsoOn'] as List?) ?? const [])
          if (m is Map) TrackMetadata.fromJson(m.cast<String, Object?>()),
      ],
      status: unavailable ? DownloadStatus.failed : DownloadStatus.queued,
      error: unavailable ? const ApiException(ApiErrorKind.notFound) : null,
    );
  }
}

/// What [DownloadManager.enqueueAll] did: [queued] songs will arrive
/// (downloaded, or put on the album once the same song queued from another
/// edition is here), [linked] were already in the library and are now on
/// the album too, without downloading anything.
typedef Enqueued = ({int queued, int linked});

/// Saves the download queue between launches; null file = memory only (tests).
class DownloadQueueStore {
  DownloadQueueStore(this.file);
  final File? file;

  Future<List<DownloadJob>> load() async {
    final f = file;
    if (f == null || !await f.exists()) return const [];
    try {
      return [for (final j in jsonDecode(await f.readAsString()) as List) ?DownloadJob.fromJson(j)];
    } catch (e) {
      debugPrint('downloads.json not readable, starting with an empty queue: $e');
      return const [];
    }
  }

  Future<void> save(List<DownloadJob> jobs) async {
    final f = file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final j in jobs) j.toJson()]), flush: true);
    await tmp.rename(f.path);
  }
}

/// Overridden in main() with downloads.json in the app storage.
final downloadQueueStoreProvider = Provider<DownloadQueueStore>((ref) => DownloadQueueStore(null));

/// Whether the queue starts again by itself when the app comes back to the
/// foreground (true in the app, false in tests).
final downloadsResumeOnForegroundProvider = Provider<bool>((ref) => false);

final downloadManagerProvider = NotifierProvider<DownloadManager, List<DownloadJob>>(
  DownloadManager.new,
);

/// Downloads songs from the home server, a few at a time
/// ([parallelDownloads]), and adds them to the library (audio in songs/,
/// one shared cover per album in covers/).
///
/// The queue is saved, so it goes on after the app is closed. When the
/// server is off or YouTube refuses it for a while, the queue waits and
/// tries again by itself (and when the app comes back to the foreground);
/// a track that fails for its own reasons is tried again a few times,
/// after the others.
class DownloadManager extends Notifier<List<DownloadJob>> {
  /// Songs downloaded at the same time. The server asks YouTube for each in
  /// its own thread, so an album arrives two or three times faster; with
  /// more, YouTube starts asking whether it is talking to a bot.
  static const parallelDownloads = 3;

  /// The downloads running now, by video.
  final _runs = <String, _Run>{};

  /// Whether the last download arrived: only then several go at once. The
  /// first one after a start or a wait goes alone, so a server that is off
  /// or a YouTube that refuses it costs one try, not one per song.
  bool _flowing = false;

  /// Covers being downloaded, by file: songs of the same album arriving
  /// together download their shared cover once.
  final _coverDownloads = <String, Future<String?>>{};

  /// Set while the queue waits for the server or YouTube.
  Timer? _resumeTimer;
  ApiErrorKind? _pausedFor;
  int _pauseStep = 0;

  Timer? _saveTimer;
  Future<void> _saving = Future<void>.value();

  /// Tries of a track before it is left as failed.
  static const maxAttempts = 3;

  static const _waitForServer = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  /// YouTube's limit lasts "up to an hour".
  static const _waitForYouTube = [
    Duration(minutes: 2),
    Duration(minutes: 5),
    Duration(minutes: 10),
    Duration(minutes: 15),
    Duration(minutes: 30),
  ];

  @override
  List<DownloadJob> build() {
    if (ref.read(downloadsResumeOnForegroundProvider)) {
      final lifecycle = AppLifecycleListener(onResume: resume);
      ref.onDispose(lifecycle.dispose);
    }
    ref.onDispose(() {
      _resumeTimer?.cancel();
      _saveTimer?.cancel();
    });
    // Batches wait for the saved queue to be back.
    _turn = _restore();
    return const [];
  }

  DownloadJob? jobFor(String videoId) {
    for (final j in state) {
      if (j.videoId == videoId) return j;
    }
    return null;
  }

  /// The job that brings the track of [videoId]: its own, else the one of
  /// the same song from another video (see [DownloadJob.covers]).
  static DownloadJob? jobCovering(List<DownloadJob> jobs, String videoId) =>
      jobs.where((j) => j.videoId == videoId).firstOrNull ??
      jobs.where((j) => j.isActive && j.covers(videoId)).firstOrNull;

  /// Whether the queue is waiting for the server or YouTube.
  bool get isWaiting => _resumeTimer != null;

  /// The library song that [meta] would duplicate: same video, or the same
  /// song uploaded again (see [TrackKey.sameSongAs]).
  Future<Song?> findInLibrary(TrackMetadata meta) async {
    final library = await ref.read(songsRepositoryProvider).getAll();
    for (final s in library) {
      if (s.youtubeId == meta.videoId) return s;
    }
    final key = trackKey(meta);
    for (final s in library) {
      // The cheap part first: most songs have another title.
      if (songIdentity(s.title, s.artist) != key.identity) continue;
      if (songKey(s).sameSongAs(key)) return s;
    }
    return null;
  }

  /// One batch at a time: two callers (an album page and the sync engine)
  /// must not both decide from the same library snapshot, or the same song
  /// is queued twice and a running download is dropped from the queue.
  Future<void> _turn = Future<void>.value();

  /// Queues the tracks that are not in the library or already coming.
  ///
  /// A track already in the library from another album is put on this
  /// album too ([Enqueued.linked]); one already coming from another edition
  /// is put on this album once it is here ([Enqueued.queued]).
  Future<Enqueued> enqueueAll(Iterable<TrackMetadata> tracks, {bool findArtwork = false}) {
    final result = _turn.then((_) => _enqueueAll(tracks.toList(), findArtwork: findArtwork));
    _turn = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Enqueued> _enqueueAll(List<TrackMetadata> tracks, {bool findArtwork = false}) async {
    final library = await ref.read(songsRepositoryProvider).getAll();
    final byVideo = {
      for (final s in library)
        if (s.youtubeId != null) s.youtubeId!: s,
    };
    final inLibrary = indexSongs(library);

    // What is coming: the active jobs, then the ones of this batch. A
    // finished job's song is in the library, or was deleted since and may
    // be downloaded again.
    final coming = <String, DownloadJob>{
      for (final j in state)
        if (j.isActive) j.videoId: j,
    };
    final comingSongs = TrackIndex<String>();
    for (final j in coming.values) {
      comingSongs.add(trackKey(j.meta), j.videoId);
    }
    final added = <String>{};
    // Other albums for jobs that were already in the queue.
    final extra = <String, List<TrackMetadata>>{};
    var queued = 0;
    var linked = 0;
    for (final meta in tracks) {
      final key = trackKey(meta);
      final existing = byVideo[meta.videoId] ?? inLibrary.find(key);
      if (existing != null) {
        if (meta.album != null && await _linkAlbum(existing, meta)) linked++;
        continue;
      }
      final owner = coming.containsKey(meta.videoId) ? meta.videoId : comingSongs.find(key);
      if (owner != null) {
        // The same song is already coming, maybe from another edition: it
        // goes on this album too once it is here.
        final job = coming[owner]!;
        if (meta.album != null &&
            !_onAlbum(job.meta, meta) &&
            !job.alsoOn.any((m) => _onAlbum(m, meta))) {
          coming[owner] = job.copyWith(error: job.error, alsoOn: [...job.alsoOn, meta]);
          if (!added.contains(owner)) (extra[owner] ??= []).add(meta);
          queued++;
        }
        continue;
      }
      final old = jobFor(meta.videoId); // failed, or finished and deleted since
      coming[meta.videoId] = DownloadJob(
        meta: meta,
        findArtwork: findArtwork,
        alsoOn: old?.alsoOn ?? const [],
      );
      comingSongs.add(key, meta.videoId);
      added.add(meta.videoId);
      queued++;
    }
    if (queued == 0) return (queued: 0, linked: linked);
    // The jobs as they are now (they went on while this batch was looked
    // at): only the new albums are added to them.
    final jobs = <DownloadJob>[];
    final finished = <DownloadJob>[];
    for (final j in state) {
      if (added.contains(j.videoId)) continue; // replaced by the new job
      final more = extra[j.videoId];
      if (more == null) {
        jobs.add(j);
      } else if (j.isActive) {
        jobs.add(j.copyWith(error: j.error, alsoOn: [...j.alsoOn, ...more]));
      } else {
        jobs.add(j);
        finished.add(j.copyWith(error: j.error, alsoOn: more));
      }
    }
    _setJobs([...jobs, for (final id in added) coming[id]!]);
    // Done meanwhile: the song is in the library, put it there now.
    for (final j in finished) {
      final song = await findInLibrary(j.meta);
      if (song != null) await _linkAll(song, j.alsoOn);
    }
    // A new song is worth a try at once, unless YouTube asked to wait.
    if (added.isNotEmpty && _pausedFor != ApiErrorKind.rateLimited) resume();
    return (queued: queued, linked: linked);
  }

  /// The same album (by catalog id, else by name).
  static bool _onAlbum(TrackMetadata a, TrackMetadata b) {
    final x = a.album, y = b.album;
    if (x == null || y == null || normalizeForSearch(x) != normalizeForSearch(y)) return false;
    return a.albumId == null || b.albumId == null || a.albumId == b.albumId;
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

  /// Puts [song] on the albums of [metas] it is not on yet.
  Future<void> _linkAll(Song song, Iterable<TrackMetadata> metas) async {
    for (final meta in metas) {
      if (meta.album == null) continue;
      try {
        await _linkAlbum(song, meta);
      } catch (e) {
        debugPrint('${song.title} not put on ${meta.album}: $e');
      }
    }
  }

  /// True if [meta] was queued, or put on its album (already in the library).
  Future<bool> enqueue(TrackMetadata meta) async {
    final r = await enqueueAll([meta]);
    return r.queued + r.linked > 0;
  }

  void retry(String videoId) {
    _update(
      videoId,
      (j) => DownloadJob(meta: j.meta, findArtwork: j.findArtwork, alsoOn: j.alsoOn),
    );
    resume();
  }

  /// Removes a job, whatever its state. A running download stops: nothing
  /// of it is kept, unless the song was already saved in the library.
  void remove(String videoId) {
    _runs[videoId]?.cancelled = true;
    _setJobs([
      for (final j in state)
        if (j.videoId != videoId) j,
    ]);
  }

  void clearFinished() => _setJobs([
    for (final j in state)
      if (j.status != DownloadStatus.done && j.status != DownloadStatus.duplicate) j,
  ]);

  /// Tries the queue now (also when it was waiting for the server).
  void resume() {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _pump();
  }

  /// Writes the queue to disk now (normally a second after a change).
  @visibleForTesting
  Future<void> saveNow() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final jobs = [
      for (final j in state)
        if (j.isActive || j.status == DownloadStatus.failed) j,
    ];
    final store = ref.read(downloadQueueStoreProvider);
    return _saving = _saving.then((_) => store.save(jobs)).catchError((Object e) {
      debugPrint('Download queue not saved: $e');
    });
  }

  // -- saved queue ---------------------------------------------------------------

  Future<void> _restore() async {
    try {
      await _restoreSaved();
    } catch (e) {
      debugPrint('Download queue not restored: $e');
    }
  }

  Future<void> _restoreSaved() async {
    await _deleteLeftovers();
    final saved = await ref.read(downloadQueueStoreProvider).load();
    if (!ref.mounted || saved.isEmpty) return;
    final known = {for (final j in state) j.videoId};
    state = [
      ...state,
      for (final j in saved)
        if (!known.contains(j.videoId)) j,
    ];
    _pump();
  }

  /// Partial downloads of a previous launch (the app was closed meanwhile).
  Future<void> _deleteLeftovers() async {
    final paths = ref.read(appPathsProvider);
    final dir = Directory(paths.absolute(AppPaths.songsDir));
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        final name = entity.uri.pathSegments.last;
        if (entity is File && name.startsWith('yt_') && name.endsWith('.part')) {
          await _deleteQuietly(entity);
        }
      }
    } catch (e) {
      debugPrint('Partial downloads not cleaned up: $e');
    }
  }

  // -- worker -------------------------------------------------------------------

  void _setJobs(List<DownloadJob> jobs) {
    if (!ref.mounted) return; // the app is closing
    state = jobs;
    _saveSoon();
  }

  void _saveSoon() {
    if (ref.read(downloadQueueStoreProvider).file == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () => unawaited(saveNow()));
  }

  /// [save]: false for the progress, which is not saved.
  void _update(String videoId, DownloadJob Function(DownloadJob) change, {bool save = true}) {
    if (!ref.mounted) return; // the app is closing
    state = [for (final j in state) j.videoId == videoId ? change(j) : j];
    if (save) _saveSoon();
  }

  /// Starts queued downloads up to [parallelDownloads]; each one that ends
  /// starts the next.
  void _pump() {
    while (ref.mounted &&
        _resumeTimer == null &&
        _runs.length < (_flowing ? parallelDownloads : 1)) {
      final next = state
          .where((j) => j.status == DownloadStatus.queued && !_runs.containsKey(j.videoId))
          .firstOrNull;
      if (next == null) return;
      final run = _runs[next.videoId] = _Run();
      unawaited(
        _process(next, run)
            .catchError((Object e) => debugPrint('Download of ${next.videoId} broke: $e'))
            .whenComplete(() {
              _runs.remove(next.videoId);
              if (ref.mounted) _pump();
            }),
      );
    }
  }

  /// The queue waits for the server (or YouTube), longer each time in a row.
  void _pause(ApiErrorKind reason) {
    _flowing = false;
    // Downloads running together all fail when the server goes away: the
    // wait gets longer once, not once for each of them.
    if (_resumeTimer != null && _pausedFor == reason) return;
    final steps = reason == ApiErrorKind.rateLimited ? _waitForYouTube : _waitForServer;
    final wait = steps[_pauseStep.clamp(0, steps.length - 1)];
    _pauseStep++;
    _pausedFor = reason;
    _resumeTimer?.cancel();
    debugPrint('Downloads wait ${wait.inSeconds} s (${reason.name})');
    _resumeTimer = Timer(wait, resume);
  }

  /// Whether the server answers at all (a failure was then the track's).
  Future<bool> _serverAnswers(LpApi api) async {
    try {
      await api.checkConnection().timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _process(DownloadJob job, _Run run) async {
    final api = ref.read(apiProvider);
    final paths = ref.read(appPathsProvider);
    final songs = ref.read(songsRepositoryProvider);
    var meta = job.meta;
    final id = meta.videoId;

    // Checked again right before downloading: the library may have changed
    // since the job was queued (the same song from another video).
    final existing = await findInLibrary(meta);
    if (!ref.mounted || run.cancelled) return;
    if (existing != null) {
      final current = jobFor(id) ?? job;
      _update(id, (j) => j.copyWith(status: DownloadStatus.duplicate));
      await _linkAll(existing, [meta, ...current.alsoOn]);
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
          // Stops the transfer (the user removed the job).
          if (run.cancelled) throw const _Cancelled();
          final now = DateTime.now();
          if (now.difference(lastUpdate) < const Duration(milliseconds: 200) && received != total) {
            return;
          }
          lastUpdate = now;
          _update(id, (j) => j.copyWith(received: received, total: total), save: false);
        },
      );

      if (run.cancelled) throw const _Cancelled();
      _update(id, (j) => j.copyWith(status: DownloadStatus.saving));
      finalRelative = AppPaths.relative(AppPaths.songsDir, 'yt_$id.${audio.extension}');
      // Replaces the file in one step (never left without it).
      await partial.rename(paths.absolute(finalRelative));

      if (job.findArtwork && meta.artworkUrl == null) meta = await _withArtwork(api, paths, meta);
      final cover = await _ensureCover(api, paths, meta);
      // The last moment to give up: from here on the song is in the library.
      if (run.cancelled) throw const _Cancelled();
      final song = await songs.insert(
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
      _pauseStep = 0;
      _pausedFor = null;
      _flowing = true;
      // Read and marked done together: an edition queued from now on finds
      // the song in the library and puts it on its album itself.
      final alsoOn = jobFor(id)?.alsoOn ?? job.alsoOn;
      _update(id, (j) => j.copyWith(status: DownloadStatus.done));
      await _linkAll(song, alsoOn);
    } catch (e) {
      final removed = e is _Cancelled || run.cancelled;
      debugPrint(removed ? 'Download of $id removed' : 'Download of $id failed: $e');
      await _deleteQuietly(partial);
      // The file is removed only if no song of the library plays it.
      if (finalRelative != null && !await songs.isFileUsed(finalRelative)) {
        await _deleteQuietly(File(paths.absolute(finalRelative)));
      }
      if (removed) return; // not a failure
      final error = e is ApiException ? e : ApiException(ApiErrorKind.server, '$e');
      await _failed(id, api, error);
    }
  }

  /// What a failure means for the queue: wait for the server or YouTube
  /// (the track keeps its place), try the track again later, or give up on
  /// it.
  Future<void> _failed(String id, LpApi api, ApiException error) async {
    final waitForAll = switch (error.kind) {
      ApiErrorKind.rateLimited || ApiErrorKind.notConfigured || ApiErrorKind.unauthorized => true,
      // Away (PC off, no network, the app suspended mid-download), or only
      // this download broke off?
      ApiErrorKind.unreachable => !await _serverAnswers(api),
      ApiErrorKind.notFound || ApiErrorKind.server => false,
    };
    if (!ref.mounted) return;
    if (waitForAll) {
      _update(id, (j) => j.copyWith(status: DownloadStatus.queued, error: error));
      _pause(error.kind);
      return;
    }
    final job = jobFor(id);
    if (job == null) return; // removed meanwhile
    final attempts = job.attempts + 1;
    if (error.kind == ApiErrorKind.notFound || attempts >= maxAttempts) {
      ref.read(usageProvider).downloadFailed(error.kind.name);
      _update(
        id,
        (j) => j.copyWith(status: DownloadStatus.failed, error: error, attempts: attempts),
      );
      return;
    }
    // Again after the others.
    _setJobs([
      for (final j in state)
        if (j.videoId != id) j,
      job.copyWith(status: DownloadStatus.queued, error: error, attempts: attempts),
    ]);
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
    final pending = _coverDownloads[relative];
    if (pending != null) return pending;
    final download = () async {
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
    }();
    _coverDownloads[relative] = download;
    // Started here, awaited below (and by the songs of the same album).
    try {
      return await download;
    } finally {
      _coverDownloads.removeWhere((file, _) => file == relative);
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

/// One running download, and whether the user removed it meanwhile.
class _Run {
  bool cancelled = false;
}

/// A download the user removed while it was running.
class _Cancelled implements Exception {
  const _Cancelled();
}
