import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../downloads/audio_repair.dart';
import '../downloads/download_flow.dart' show apiErrorMessage;
import '../downloads/download_manager.dart';
import '../player/player_controller.dart';
import '../search/search_logic.dart';
import '../settings/settings.dart' show apiProvider;
import 'album_check.dart';
import 'audio_length.dart';
import 'library_logic.dart';

/// One album, checked.
@immutable
class AlbumReport {
  const AlbumReport({
    required this.album,
    this.catalog,
    this.catalogError,
    this.issues = const [],
    this.resolved,
    this.busy = false,
  });

  final AlbumGroup album;

  /// Its tracklist (null: not from the catalog, or not readable).
  final AlbumInfo? catalog;

  /// Why the tracklist could not be read ([ApiErrorKind.notFound]: the
  /// album is no longer in the catalog).
  final ApiErrorKind? catalogError;
  final List<AlbumIssue> issues;

  /// The album with its YouTube videos, once something had to be
  /// downloaded.
  final AlbumInfo? resolved;

  /// A fix is running.
  final bool busy;

  String get key => album.key;

  AlbumReport copyWith({
    AlbumGroup? album,
    List<AlbumIssue>? issues,
    AlbumInfo? resolved,
    bool? busy,
  }) => AlbumReport(
    album: album ?? this.album,
    catalog: catalog,
    catalogError: catalogError,
    issues: issues ?? this.issues,
    resolved: resolved ?? this.resolved,
    busy: busy ?? this.busy,
  );
}

@immutable
class AlbumCheckState {
  const AlbumCheckState({
    this.running = false,
    this.finished = false,
    this.done = 0,
    this.total = 0,
    this.reports = const [],
    this.error,
  });

  final bool running;

  /// Every album was checked.
  final bool finished;
  final int done;
  final int total;

  /// In the order they were checked.
  final List<AlbumReport> reports;

  /// What stopped the check (the server away, YouTube's limit...).
  final ApiException? error;

  List<AlbumReport> get withIssues => [
    for (final r in reports)
      if (r.issues.isNotEmpty) r,
  ];

  int get safeIssues => reports.fold(0, (n, r) => n + r.issues.where((i) => i.safe).length);

  AlbumCheckState copyWith({
    bool? running,
    bool? finished,
    int? done,
    int? total,
    List<AlbumReport>? reports,
    ApiException? error,
    bool clearError = false,
  }) => AlbumCheckState(
    running: running ?? this.running,
    finished: finished ?? this.finished,
    done: done ?? this.done,
    total: total ?? this.total,
    reports: reports ?? this.reports,
    error: clearError ? null : error ?? this.error,
  );
}

final albumCheckProvider = NotifierProvider.autoDispose<AlbumChecker, AlbumCheckState>(
  AlbumChecker.new,
);

/// Checks the albums of the library against their tracklists, and fixes
/// what it finds. The reports follow the library: a fix (or a download
/// finishing) updates them by itself.
class AlbumChecker extends Notifier<AlbumCheckState> {
  /// Audio file → on the device; its length in ms (m4a only).
  final _audio = <String, bool>{};
  final _length = <String, int?>{};

  /// Cover file → on the device.
  final _covers = <String, bool>{};

  /// The server has no quick tracklist: the full album instead (slower).
  bool _oldServer = false;
  int _run = 0;
  Timer? _refresh;

  @override
  AlbumCheckState build() {
    ref.listen(songsProvider, (_, next) {
      if (next.hasValue) _refreshSoon();
    });
    ref.onDispose(() {
      _refresh?.cancel();
      _run++;
    });
    return const AlbumCheckState();
  }

  /// Checks every album of the library, or only the album [only].
  Future<void> start({String? only}) async {
    final run = ++_run;
    _audio.clear();
    _length.clear();
    _covers.clear();
    final api = ref.read(apiProvider);
    final songs = await ref.read(songsRepositoryProvider).getAll();
    if (!_current(run)) return;
    var albums = groupAlbums(songs);
    if (only != null) albums = [...albums.where((a) => a.key == only)];
    state = AlbumCheckState(running: true, total: albums.length);

    // A few albums at once: each one waits mostly for the server.
    final reports = List<AlbumReport?>.filled(albums.length, null);
    var next = 0;
    ApiException? stop;
    Future<void> worker(int number) async {
      // An old server looks every track up on YouTube: one album at a time.
      while (stop == null && _current(run) && next < albums.length) {
        if (number > 0 && _oldServer) return;
        final index = next++;
        final album = albums[index];
        AlbumInfo? catalog;
        ApiErrorKind? catalogError;
        final id = catalogAlbumId(album.key);
        if (id != null) {
          try {
            catalog = await _tracklist(api, id);
          } on ApiException catch (e) {
            if (e.kind == ApiErrorKind.notFound || e.kind == ApiErrorKind.server) {
              catalogError = e.kind; // this album only
            } else {
              stop ??= e;
              return;
            }
          } catch (e) {
            catalogError = ApiErrorKind.server;
          }
        }
        await _inspect(album.songs);
        if (!_current(run)) return;
        reports[index] = AlbumReport(
          album: album,
          catalog: catalog,
          catalogError: catalogError,
          issues: _issuesOf(album, catalog),
        );
        // In the order of the library, whichever finishes first.
        state = state.copyWith(done: state.done + 1, reports: [...reports.nonNulls]);
      }
    }

    await Future.wait([for (var w = 0; w < checksAtOnce; w++) worker(w)]);
    if (!_current(run)) return;
    if (stop != null) {
      state = state.copyWith(running: false, error: stop);
      return;
    }
    state = state.copyWith(running: false, finished: true, clearError: true);
  }

  /// Albums checked at the same time.
  static const checksAtOnce = 4;

  bool _current(int run) => ref.mounted && run == _run;

  Future<AlbumInfo> _tracklist(LpApi api, String id) async {
    if (_oldServer) return api.album(id);
    try {
      return await api.albumTracklist(id);
    } on ApiException catch (e) {
      // The server does not know the address at all (not the album).
      if (e.kind != ApiErrorKind.notFound || !(e.detail?.contains('"Not Found"') ?? false)) {
        rethrow;
      }
      _oldServer = true;
      return api.album(id);
    }
  }

  /// Looks at the files of [songs] not looked at yet.
  Future<void> _inspect(Iterable<Song> songs) async {
    final paths = ref.read(appPathsProvider);
    for (final s in songs) {
      if (!_audio.containsKey(s.filePath)) {
        final file = File(paths.absolute(s.filePath));
        final there = await file.exists();
        _audio[s.filePath] = there;
        final lower = s.filePath.toLowerCase();
        if (there && (lower.endsWith('.m4a') || lower.endsWith('.mp4'))) {
          _length[s.filePath] = await m4aDurationMs(file);
        }
      }
      final cover = s.coverPath;
      if (cover != null && !_covers.containsKey(cover)) {
        _covers[cover] = await File(paths.absolute(cover)).exists();
      }
    }
  }

  List<AlbumIssue> _issuesOf(AlbumGroup album, AlbumInfo? catalog) => findAlbumIssues(
    album,
    catalog,
    hasAudio: (s) => _audio[s.filePath] ?? true,
    hasCover: (s) => s.coverPath != null && (_covers[s.coverPath] ?? true),
    lengthMs: (s) => _length[s.filePath],
  );

  void _refreshSoon() {
    if (state.reports.isEmpty) return;
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 300), () => unawaited(_refreshNow()));
  }

  /// The reports again, from the library as it is now (the tracklists are
  /// kept).
  Future<void> _refreshNow() async {
    _refresh?.cancel();
    final songs = await ref.read(songsRepositoryProvider).getAll();
    if (!ref.mounted) return;
    final albums = {for (final a in groupAlbums(songs)) a.key: a};
    for (final r in state.reports) {
      final album = albums[r.key];
      if (album != null) await _inspect(album.songs);
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      reports: [
        for (final r in state.reports)
          if (albums[r.key] case final album?)
            r.copyWith(album: album, issues: _issuesOf(album, r.catalog)),
      ],
    );
  }

  void _setReport(String key, AlbumReport Function(AlbumReport r) change) {
    if (!ref.mounted) return;
    state = state.copyWith(reports: [for (final r in state.reports) r.key == key ? change(r) : r]);
  }

  AlbumReport? _report(String key) => state.reports.where((r) => r.key == key).firstOrNull;

  // -- fixes ----------------------------------------------------------------------

  /// Fixes [issue] of the album [key]; returns what to tell the user.
  Future<String> fix(String key, AlbumIssue issue) => _busy(key, () => _fix(key, [issue]));

  /// Fixes the safe problems of the album [key] (see [AlbumIssue.safe]).
  Future<String> fixAll(String key) => _busy(key, () {
    final r = _report(key);
    return _fix(key, [...?r?.issues.where((i) => i.safe)]);
  });

  /// The safe problems of every album.
  Future<String> fixEverything() async {
    var queued = 0;
    var failed = 0;
    for (final r in state.withIssues) {
      if (!r.issues.any((i) => i.safe)) continue;
      final message = await fixAll(r.key);
      if (!ref.mounted) break;
      final m = RegExp(r'(\d+) brani? in arrivo').firstMatch(message);
      queued += int.tryParse(m?.group(1) ?? '') ?? 0;
      if (message.startsWith('Non ')) failed++;
    }
    return [
      'Album sistemati.',
      if (queued == 1) '1 brano in arrivo.',
      if (queued > 1) '$queued brani in arrivo.',
      if (failed > 0) '$failed album non sistemati del tutto: riprova più tardi.',
    ].join(' ');
  }

  Future<String> _busy(String key, Future<String> Function() action) async {
    _setReport(key, (r) => r.copyWith(busy: true));
    try {
      return await action();
    } on ApiException catch (e) {
      return 'Non sistemato: ${apiErrorMessage(e)}';
    } catch (e) {
      debugPrint('Album check fix failed: $e');
      return 'Non sistemato: $e';
    } finally {
      _setReport(key, (r) => r.copyWith(busy: false));
      await _refreshNow();
    }
  }

  Future<String> _fix(String key, List<AlbumIssue> issues) async {
    final report = _report(key);
    if (report == null || issues.isEmpty) return 'Niente da sistemare.';
    final notes = <String>[];
    final toDownload = <AlbumTrack>[];
    // Numbers first, then what takes songs away, then what adds them.
    for (final issue in [...issues]..sort((a, b) => _order(a.kind) - _order(b.kind))) {
      switch (issue.kind) {
        case AlbumIssueKind.wrongNumber:
          await _setTrackNumber(issue.song!, key, issue.track!.trackNumber);
        case AlbumIssueKind.duplicate:
          if (issue.song!.id != issue.keep?.id) await _removeFromAlbum(issue.song!, key);
        case AlbumIssueKind.notInTracklist:
          await _removeFromAlbum(issue.song!, key);
        case AlbumIssueKind.wrongLength:
          await _removeFromAlbum(issue.song!, key);
          toDownload.add(issue.track!);
        case AlbumIssueKind.missing:
          toDownload.add(issue.track!);
        case AlbumIssueKind.noAudio:
          if (!await _restoreAudio(issue.song!)) {
            notes.add('Non ho riscaricato "${issue.song!.title}".');
          }
        case AlbumIssueKind.noCover:
          if (!await _restoreCover(report)) notes.add('Copertina non trovata.');
      }
    }
    if (toDownload.isNotEmpty) notes.add(await _download(key, toDownload));
    return notes.isEmpty ? 'Sistemato.' : notes.join(' ');
  }

  static int _order(AlbumIssueKind k) => switch (k) {
    AlbumIssueKind.wrongNumber => 0,
    AlbumIssueKind.duplicate || AlbumIssueKind.notInTracklist => 1,
    AlbumIssueKind.wrongLength => 2,
    AlbumIssueKind.noAudio || AlbumIssueKind.noCover => 3,
    AlbumIssueKind.missing => 4,
  };

  Future<void> _removeFromAlbum(Song song, String key) async {
    final player = ref.read(playerControllerProvider.notifier);
    await ref
        .read(libraryServiceProvider)
        .removeFromAlbum(song, key, beforeDelete: (s) => player.removeSong(s.id));
  }

  /// [song]'s number on the album [key]: its own album or one of its others.
  Future<void> _setTrackNumber(Song song, String key, int? number) async {
    final repo = ref.read(songsRepositoryProvider);
    final fresh = await repo.getById(song.id);
    if (fresh == null) return;
    if (albumKey(fresh) == key) return repo.setTrackNumber(fresh.id, number);
    final links = [
      for (final l in otherAlbumsOf(fresh))
        albumKey(l.applyTo(fresh)) == key
            ? AlbumLink(
                album: l.album,
                albumId: l.albumId,
                albumArtist: l.albumArtist,
                trackNumber: number,
                year: l.year,
                artworkUrl: l.artworkUrl,
                coverPath: l.coverPath,
              )
            : l,
    ];
    await repo.setOtherAlbums(fresh.id, encodeAlbumLinks(links));
  }

  Future<bool> _restoreAudio(Song song) async {
    final missing =
        ref.read(missingAudioProvider) ??
        MissingAudio(api: () => ref.read(apiProvider), paths: ref.read(appPathsProvider));
    final ok = await missing.restore(song);
    _audio.remove(song.filePath);
    _length.remove(song.filePath);
    return ok;
  }

  /// The album's cover from the catalog, for every song of the album.
  Future<bool> _restoreCover(AlbumReport report) async {
    final id = catalogAlbumId(report.key);
    final url = (report.resolved ?? report.catalog)?.artworkUrl;
    if (id == null || url == null) return false;
    final ext = switch (Uri.tryParse(url)?.path.split('.').last.toLowerCase()) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
    final relative = AppPaths.relative(
      AppPaths.coversDir,
      '${albumCoverStem(id, report.album.name)}.$ext',
    );
    final file = File(ref.read(appPathsProvider).absolute(relative));
    if (!await file.exists() || await file.length() == 0) {
      await ref.read(apiProvider).downloadImage(url, file);
    }
    _covers[relative] = true;
    final repo = ref.read(songsRepositoryProvider);
    for (final id in {for (final s in report.album.songs) s.id}) {
      final fresh = await repo.getById(id);
      if (fresh == null) continue;
      if (albumKey(fresh) == report.key) {
        await repo.setCatalogCover(fresh.id, relative);
        continue;
      }
      final links = [
        for (final l in otherAlbumsOf(fresh))
          albumKey(l.applyTo(fresh)) == report.key ? l.withCover(relative) : l,
      ];
      await repo.setOtherAlbums(fresh.id, encodeAlbumLinks(links));
    }
    return true;
  }

  /// Queues [tracks] of the album [key]: their videos come from the full
  /// album (one YouTube search per track, on the server: only now).
  Future<String> _download(String key, List<AlbumTrack> tracks) async {
    final report = _report(key);
    final id = catalogAlbumId(key);
    if (report == null || id == null) return '';
    final resolved = report.resolved ?? await ref.read(apiProvider).album(id);
    _setReport(key, (r) => r.copyWith(resolved: resolved));
    final metas = <TrackMetadata>[];
    var notOnYouTube = 0;
    for (final t in tracks) {
      final match =
          resolved.tracks
              .where((r) => r.trackNumber == t.trackNumber && _sameTitle(r, t))
              .firstOrNull ??
          resolved.tracks.where((r) => _sameTitle(r, t)).firstOrNull;
      if (match?.videoId == null) {
        notOnYouTube++;
      } else {
        metas.add(TrackMetadata.fromAlbumTrack(resolved, match!));
      }
    }
    final result = await ref.read(downloadManagerProvider.notifier).enqueueAll(metas);
    return [
      if (result.queued == 1) '1 brano in arrivo.',
      if (result.queued > 1) '${result.queued} brani in arrivo.',
      if (result.linked == 1) '1 brano era già nella libreria: ora è anche in questo album.',
      if (result.linked > 1) '${result.linked} brani erano già nella libreria: ora anche qui.',
      if (notOnYouTube == 1) '1 brano non è su YouTube.',
      if (notOnYouTube > 1) '$notOnYouTube brani non sono su YouTube.',
    ].join(' ');
  }

  /// How long [song]'s audio file is (ms), as far as it is known.
  int? lengthMs(Song song) => _length[song.filePath] ?? song.durationMs;

  static bool _sameTitle(AlbumTrack a, AlbumTrack b) =>
      normalizeForSearch(a.title) == normalizeForSearch(b.title);

  /// The video of [track] of album [key], once the album was resolved.
  String? videoOf(String key, AlbumTrack track) {
    final resolved = _report(key)?.resolved;
    if (resolved == null) return null;
    return resolved.tracks
        .where((r) => r.trackNumber == track.trackNumber && _sameTitle(r, track))
        .firstOrNull
        ?.videoId;
  }
}
