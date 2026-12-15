import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show TableUpdateQuery, Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../data/repositories/songs_repository.dart' show SyncKind;
import '../../providers.dart';
import '../downloads/download_manager.dart';
import '../player/player_controller.dart';
import '../library/library_logic.dart';
import '../search/search_history.dart';
import '../search/search_logic.dart';
import '../settings/settings.dart';

/// A device signed in to the same account, as the server last saw it.
@immutable
class SyncDevice {
  const SyncDevice({required this.id, required this.name, this.platform = '', this.lastSync});

  factory SyncDevice.fromJson(Map<String, Object?> j) => SyncDevice(
    id: j['id']! as String,
    name: (j['name'] as String?) ?? '',
    platform: (j['platform'] as String?) ?? '',
    lastSync: (j['lastSync'] as num?) == null || j['lastSync'] == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch((j['lastSync']! as num).toInt()),
  );

  final String id;
  final String name;
  final String platform;
  final DateTime? lastSync;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'platform': platform,
    'lastSync': lastSync?.millisecondsSinceEpoch ?? 0,
  };
}

/// What this device knows of its account on the server (saved in sync.json).
class SyncMirror {
  SyncMirror({required this.account});

  factory SyncMirror.fromJson(Map<String, Object?> j) {
    Map<String, Map<String, Object?>> items(Object? raw) => {
      for (final e in ((raw as Map?) ?? const {}).entries)
        e.key as String: Map<String, Object?>.from(e.value as Map),
    };
    return SyncMirror(account: j['account'] as String? ?? '')
      ..displayName = j['displayName'] as String? ?? ''
      ..rev = (j['rev'] as num?)?.toInt() ?? 0
      ..pushedAt = (j['pushedAt'] as num?)?.toInt() ?? 0
      ..songs.addAll(items(j['songs']))
      ..playlists.addAll(items(j['playlists']))
      ..history = (j['history'] as Map?)?.cast<String, Object?>()
      ..devices = [
        for (final d in (j['devices'] as List?) ?? const [])
          SyncDevice.fromJson((d as Map).cast<String, Object?>()),
      ]
      ..uploadedCovers.addAll([for (final c in (j['uploadedCovers'] as List?) ?? const []) '$c']);
  }

  /// Account name as typed on this device (key for "is this the same one").
  final String account;

  /// Account name as stored on the server.
  String displayName = '';

  /// Last server revision received.
  int rev = 0;

  /// Local time (ms): changes made after it have not been sent yet.
  int pushedAt = 0;

  final songs = <String, Map<String, Object?>>{};
  final playlists = <String, Map<String, Object?>>{};
  Map<String, Object?>? history;
  List<SyncDevice> devices = const [];

  /// Playlist pictures the server already has.
  final uploadedCovers = <String>{};

  Map<String, Object?> toJson() => {
    'account': account,
    'displayName': displayName,
    'rev': rev,
    'pushedAt': pushedAt,
    'songs': songs,
    'playlists': playlists,
    'history': history,
    'devices': [for (final d in devices) d.toJson()],
    'uploadedCovers': uploadedCovers.toList(),
  };
}

/// Saves the mirror between launches; null file = memory only (tests).
class SyncMirrorStore {
  SyncMirrorStore(this.file);
  final File? file;

  Future<SyncMirror?> load() async {
    final f = file;
    if (f == null || !await f.exists()) return null;
    try {
      return SyncMirror.fromJson(jsonDecode(await f.readAsString()) as Map<String, Object?>);
    } catch (e) {
      debugPrint('sync.json not readable, starting over: $e');
      return null;
    }
  }

  Future<void> save(SyncMirror mirror) async {
    final f = file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(mirror.toJson()), flush: true);
    await tmp.rename(f.path);
  }
}

@immutable
class SyncStatus {
  const SyncStatus({
    this.running = false,
    this.lastSync,
    this.error,
    this.devices = const [],
    this.missingIds = const [],
    this.accountName = '',
  });

  final bool running;
  final DateTime? lastSync;

  /// Why the last sync failed (in Italian), or null.
  final String? error;
  final List<SyncDevice> devices;

  /// The songs of the account not on this device yet (their videos).
  final List<String> missingIds;

  int get missing => missingIds.length;

  /// The account name as stored on the server.
  final String accountName;

  SyncStatus copyWith({
    bool? running,
    DateTime? lastSync,
    String? Function()? error,
    List<SyncDevice>? devices,
    List<String>? missingIds,
    String? accountName,
  }) => SyncStatus(
    running: running ?? this.running,
    lastSync: lastSync ?? this.lastSync,
    error: error == null ? this.error : error(),
    devices: devices ?? this.devices,
    missingIds: missingIds ?? this.missingIds,
    accountName: accountName ?? this.accountName,
  );
}

/// Overridden in main() with sync.json in the app storage.
final syncMirrorStoreProvider = Provider<SyncMirrorStore>((ref) => SyncMirrorStore(null));

/// The songs of the account not on this device, by what can be done about
/// them: the banner of the account and "Scarica ora" agree on these.
class MissingSongs {
  const MissingSongs({
    this.toDownload = const {},
    this.downloading = const {},
    this.unavailable = const {},
  });

  /// From the missing videos of the last sync and the download queue now.
  factory MissingSongs.of(List<String> missingIds, List<DownloadJob> jobs) {
    final byVideo = {for (final j in jobs) j.videoId: j};
    final toDownload = <String>{}, downloading = <String>{}, unavailable = <String>{};
    for (final id in missingIds) {
      final job = byVideo[id];
      if (job?.status == DownloadStatus.done || job?.status == DownloadStatus.duplicate) {
        continue; // arrived since the last sync
      }
      if (job != null && job.isActive) {
        downloading.add(id);
      } else if (job != null &&
          job.status == DownloadStatus.failed &&
          job.error?.kind == ApiErrorKind.notFound) {
        unavailable.add(id); // YouTube no longer has it: not every few minutes
      } else {
        toDownload.add(id);
      }
    }
    return MissingSongs(toDownload: toDownload, downloading: downloading, unavailable: unavailable);
  }

  /// Not downloaded yet: "Scarica ora" queues these.
  final Set<String> toDownload;

  /// In the download queue now (or waiting to be tried again).
  final Set<String> downloading;

  /// Videos YouTube no longer has.
  final Set<String> unavailable;
}

/// Whether the current connection is Wi-Fi or cable (not mobile data).
final unmeteredNetworkProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    try {
      final types = await Connectivity().checkConnectivity();
      return types.contains(ConnectivityResult.wifi) || types.contains(ConnectivityResult.ethernet);
    } catch (e) {
      debugPrint('Connection type unknown: $e');
      return true;
    }
  },
);

/// Takes a song deleted on another device out of the play queue.
final syncRemoveFromQueueProvider = Provider<Future<void> Function(int songId)>(
  (ref) =>
      (songId) => ref.read(playerControllerProvider.notifier).removeSong(songId),
);

/// Whether the engine starts by itself (true in the app, false in tests).
final syncAutoStartProvider = Provider<bool>((ref) => false);

final syncEngineProvider = NotifierProvider<SyncEngine, SyncStatus>(SyncEngine.new);

String syncDeviceName() {
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isAndroid) return 'Android';
  final host = Platform.localHostname;
  return Platform.isWindows ? 'PC ($host)' : host;
}

int _ms(DateTime d) => d.millisecondsSinceEpoch;

/// The database keeps times in whole seconds: compare at that precision.
int _sec(int ms) => ms ~/ 1000;

DateTime _date(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// Keeps the library, playlists and search history of every device signed
/// in to the same account in step, through the home server, and downloads
/// the songs added elsewhere.
///
/// Every change has a time; the newest one wins. Deletions travel as
/// tombstones. Runs at start, every 2 minutes, when the app comes back to
/// the foreground and a few seconds after every local change.
class SyncEngine extends Notifier<SyncStatus> {
  SyncMirror? _mirror;
  bool _running = false;
  bool _again = false;
  Timer? _debounce;
  List<TrackMetadata> _missing = const [];
  final _coverHashes = <String, String>{};

  /// Playlists whose picture the server refused: the upload is tried again
  /// at every sync, not only when the playlist changes.
  final _coversToRetry = <String>{};

  static const _period = Duration(minutes: 2);
  static const _quiet = Duration(seconds: 4);

  /// Sent changes are looked up again from this much earlier: the database
  /// rounds times down to the second.
  static const _margin = 2000;

  @override
  SyncStatus build() {
    final account = ref.watch(settingsProvider.select((s) => s.accountName));
    ref.watch(settingsProvider.select((s) => s.serverUrl));
    if (account.isEmpty) return const SyncStatus();

    final db = ref.read(databaseProvider);
    final changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.songs,
            db.playlists,
            db.playlistSongs,
            db.syncTombstones,
          ]),
        )
        .listen((_) => schedule());
    ref.listen(searchHistoryProvider, (_, _) => schedule());
    final timer = Timer.periodic(_period, (_) => syncNow());
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(syncNow()));
    ref.onDispose(() {
      changes.cancel();
      timer.cancel();
      lifecycle.dispose();
      _debounce?.cancel();
    });
    _debounce = Timer(const Duration(seconds: 1), () => unawaited(syncNow()));
    return SyncStatus(devices: _mirror?.devices ?? const []);
  }

  /// Syncs once things have been quiet for a few seconds.
  void schedule() {
    _debounce?.cancel();
    _debounce = Timer(_quiet, () => unawaited(syncNow()));
  }

  void _set(SyncStatus Function(SyncStatus) change) {
    if (ref.mounted) state = change(state);
  }

  Future<void> syncNow() async {
    if (!ref.mounted) return;
    final settings = ref.read(settingsProvider);
    if (!settings.isSignedIn || !settings.isServerConfigured) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _set((s) => s.copyWith(running: true));
    try {
      await _syncOnce(settings);
      _set((s) => s.copyWith(running: false, lastSync: DateTime.now(), error: () => null));
    } catch (e, stack) {
      debugPrint('Sync failed: $e\n$stack');
      _set((s) => s.copyWith(running: false, error: () => _message(e)));
    } finally {
      _running = false;
      if (_again && ref.mounted) {
        _again = false;
        unawaited(syncNow());
      }
    }
  }

  static String _message(Object e) {
    if (e is! ApiException) return 'Sincronizzazione non riuscita.';
    return switch (e.kind) {
      ApiErrorKind.unreachable => 'Server non raggiungibile: nuovo tentativo più tardi.',
      ApiErrorKind.unauthorized => 'Chiave API sbagliata.',
      ApiErrorKind.notFound => 'Il server è da aggiornare: non conosce la sincronizzazione.',
      ApiErrorKind.rateLimited => 'YouTube ha rallentato il server: nuovo tentativo più tardi.',
      _ => 'Errore del server durante la sincronizzazione.',
    };
  }

  Future<SyncMirror> _loadMirror(String account) async {
    final current = _mirror;
    if (current != null && current.account == account) return current;
    final saved = await ref.read(syncMirrorStoreProvider).load();
    // Another account (or none yet): start from zero, everything is sent.
    return _mirror = (saved != null && saved.account == account)
        ? saved
        : SyncMirror(account: account);
  }

  Future<void> _syncOnce(AppSettings settings) async {
    final api = ref.read(apiProvider);
    final mirror = await _loadMirror(settings.accountName);
    final startedAt = DateTime.now().millisecondsSinceEpoch - _margin;

    // Listens (Wrapped) the server does not have yet.
    final playsRepo = ref.read(playsRepositoryProvider);
    final outgoingPlays = await playsRepo.unsynced(limit: _playsPerRound);
    final videoIds = {
      for (final s in await ref.read(songsRepositoryProvider).getAll())
        if (s.youtubeId != null) s.id: s.youtubeId!,
    };

    final body = <String, Object?>{
      'account': settings.accountName,
      'device': {
        'id': settings.deviceId,
        'name': syncDeviceName(),
        'platform': Platform.operatingSystem,
      },
      'since': mirror.rev,
      ...await _collectChanges(api, mirror),
      'plays': [
        for (final p in outgoingPlays)
          {
            'id': p.uid,
            'videoId': ?videoIds[p.songId],
            'title': p.title,
            'artist': p.artist,
            'album': p.album,
            'playedAt': p.playedAt.millisecondsSinceEpoch,
            'listenedMs': p.listenedMs,
          },
      ],
    };
    final res = await api.sync(body);
    if (res['reset'] == true) {
      await playsRepo.markAllUnsynced();
    } else {
      for (final p in outgoingPlays) {
        await playsRepo.markSynced(p);
      }
      if (outgoingPlays.length == _playsPerRound) _again = true;
    }
    await _applyPlays(res['plays']);

    if (res['reset'] == true) {
      // The server lost its data: send everything again next time.
      mirror
        ..songs.clear()
        ..playlists.clear()
        ..history = null
        ..uploadedCovers.clear()
        ..pushedAt = 0;
      _again = true;
    } else {
      mirror.pushedAt = startedAt;
    }
    for (final e in ((res['songs'] as Map?) ?? const {}).entries) {
      mirror.songs[e.key as String] = Map<String, Object?>.from(e.value as Map);
    }
    for (final e in ((res['playlists'] as Map?) ?? const {}).entries) {
      mirror.playlists[e.key as String] = Map<String, Object?>.from(e.value as Map);
    }
    final history = res['searchHistory'];
    if (history is Map) mirror.history = history.cast<String, Object?>();
    mirror
      ..rev = _int(res['rev'])
      ..displayName = res['account'] as String? ?? settings.accountName
      ..devices = [
        for (final d in (res['devices'] as List?) ?? const [])
          SyncDevice.fromJson((d as Map).cast<String, Object?>()),
      ];
    await ref.read(syncMirrorStoreProvider).save(mirror);
    _set((s) => s.copyWith(devices: mirror.devices, accountName: mirror.displayName));

    await _apply(api, mirror, settings);
  }

  static const _playsPerRound = 2000;

  /// Listens made on the other devices: into this device's history, tied to
  /// the same song here when it is in the library.
  Future<void> _applyPlays(Object? plays) async {
    if (plays is! List || plays.isEmpty) return;
    final library = await ref.read(songsRepositoryProvider).getAll();
    final byVideo = {
      for (final s in library)
        if (s.youtubeId != null) s.youtubeId!: s.id,
    };
    final byIdentity = {for (final s in library) songIdentity(s.title, s.artist): s.id};
    final repo = ref.read(playsRepositoryProvider);
    for (final item in plays) {
      if (item is! Map) continue;
      final uid = item['id'] as String?;
      if (uid == null) continue;
      final title = item['title'] as String? ?? '';
      final artist = item['artist'] as String? ?? '';
      await repo.applyRemote(
        uid: uid,
        songId: byVideo[item['videoId']] ?? byIdentity[songIdentity(title, artist)],
        title: title,
        artist: artist,
        album: item['album'] as String?,
        playedAt: DateTime.fromMillisecondsSinceEpoch(_int(item['playedAt'])),
        listenedMs: _int(item['listenedMs']),
      );
    }
  }

  // -- local → server ------------------------------------------------------------

  Future<Map<String, Object?>> _collectChanges(LpApi api, SyncMirror mirror) async {
    final since = mirror.pushedAt;
    final db = ref.read(databaseProvider);
    final library = await ref.read(songsRepositoryProvider).getAll();
    final tombstones = await db.select(db.syncTombstones).get();

    final songs = <String, Object?>{};
    for (final s in library) {
      final id = s.youtubeId;
      if (id == null) continue; // imported files exist only on this device
      final at = _ms(s.updatedAt ?? s.addedAt);
      if (at > since) songs[id] = _songItem(s, at);
    }
    final local = _LocalIndex(library, mirror);
    final playlists = <String, Object?>{};
    // Songs deleted here since the last push, as the account knew them.
    final deletedNow = TrackIndex<int>();
    var anyDeleted = false;
    for (final t in tombstones) {
      final at = _ms(t.deletedAt);
      if (at <= since) continue;
      if (t.kind == SyncKind.song) {
        final known = mirror.songs[t.key];
        songs[t.key] = {
          // The whole song, so the other devices can tell it apart from
          // another with the same title (see below).
          ..._withoutServerFields(known),
          'title': known?['title'] ?? '',
          'artist': known?['artist'] ?? '',
          'updatedAt': at,
          'deleted': true,
        };
        if (known != null && known['deleted'] != true) {
          deletedNow.add(_itemKey(known), at);
          anyDeleted = true;
        }
      } else if (t.kind == SyncKind.playlist) {
        playlists[t.key] = {
          'name': mirror.playlists[t.key]?['name'] ?? '',
          'updatedAt': at,
          'deleted': true,
        };
      }
    }
    if (anyDeleted) {
      // The same song from another upload, added by another device: it is
      // deleted too, or this device would download it again (it is not
      // here any more) and the song could never be deleted.
      for (final MapEntry(key: id, value: item) in mirror.songs.entries) {
        if (item['deleted'] == true || songs.containsKey(id) || local.find(id) != null) continue;
        final at = deletedNow.find(_itemKey(item));
        if (at != null && _int(item['updatedAt']) < at) {
          songs[id] = {..._withoutServerFields(item), 'updatedAt': at, 'deleted': true};
        }
      }
    }

    final repo = ref.read(playlistsRepositoryProvider);
    for (final p in await repo.getAll()) {
      final uid = p.uid;
      if (uid == null) continue;
      final changed = _ms(p.updatedAt) > since;
      // An unchanged playlist is looked at again only while its picture has
      // still to reach the server, so a refused upload is tried again at
      // every sync instead of waiting for the next change of the playlist.
      final wasPending = _coversToRetry.contains(uid);
      if (!changed && !wasPending) continue;
      final cover = await _uploadCover(api, mirror, uid, p.coverPath);
      final stillPending = _coversToRetry.contains(uid);
      if (!changed && stillPending) continue; // refused again: nothing new
      // The picture has reached the server at last: the playlist travels
      // with a new time, so the other devices take this version (the one
      // they have already carries the time of the push that went without
      // the picture).
      final at = wasPending && !stillPending ? _ms(await repo.touch(p.id)) : _ms(p.updatedAt);
      playlists[uid] = {
        'name': p.name,
        'songs': await _outgoingEntries(p, local, mirror),
        'cover': cover,
        'updatedAt': at,
      };
    }

    final history = ref.read(searchHistoryProvider.notifier);
    return {
      'songs': songs,
      'playlists': playlists,
      if (history.updatedAt > since)
        'searchHistory': {'items': ref.read(searchHistoryProvider), 'updatedAt': history.updatedAt},
    };
  }

  static Map<String, Object?> _songItem(Song s, int at) => {
    'title': s.title,
    'artist': s.artist,
    'album': s.album,
    if (s.albumArtist != null) 'albumArtist': s.albumArtist,
    'albumId': s.albumId,
    'trackNumber': s.trackNumber,
    'year': s.year,
    'durationMs': s.durationMs,
    'sourceTitle': s.sourceTitle,
    'artworkUrl': s.artworkUrl,
    'otherAlbums': [for (final l in otherAlbumsOf(s)) l.toJson(withCover: false)],
    'liked': s.likedAt != null,
    if (s.likedAt != null) 'likedAt': _ms(s.likedAt!),
    'creditsResolved': s.creditsResolved,
    'updatedAt': at,
  };

  /// [item] as sent to the server again (without what the server adds).
  static Map<String, Object?> _withoutServerFields(Map<String, Object?>? item) => {
    for (final e in (item ?? const <String, Object?>{}).entries)
      if (e.key != 'rev' && e.key != 'deleted' && e.key != 'updatedAt') e.key: e.value,
  };

  /// A song of the account for the duplicate check ([songKey] of a song
  /// here): title, credits, length and albums.
  static TrackKey _itemKey(Map<String, Object?> item) {
    final durationMs = (item['durationMs'] as num?)?.toInt();
    return TrackKey(
      title: (item['title'] as String?) ?? '',
      artist: (item['artist'] as String?) ?? '',
      creditsResolved: item['creditsResolved'] == true,
      durationSec: durationMs == null ? null : durationMs ~/ 1000,
      albumIds: [
        item['albumId'] as String?,
        for (final l in (item['otherAlbums'] as List?) ?? const [])
          if (l is Map) l['albumId'] as String?,
      ],
    );
  }

  /// The like sent by another device; absent for older app versions (keep ours).
  static Value<DateTime?> _remoteLike(Map<String, Object?> item) => switch (item['liked']) {
    true => Value(_date(_int(item['likedAt'] ?? item['updatedAt']))),
    false => const Value(null),
    _ => const Value.absent(),
  };

  /// The other albums sent by another device, with this device's covers.
  /// The albums [s] is on here, each with its cover on this device.
  static List<AlbumLink> _localAlbums(Song s) => [
    if (s.album case final album?)
      AlbumLink(album: album, albumId: s.albumId, coverPath: s.coverPath),
    ...otherAlbumsOf(s),
  ];

  static List<AlbumLink> _remoteAlbums(Song s, Map<String, Object?> item) {
    final local = _localAlbums(s);
    return [
      for (final j in (item['otherAlbums'] as List?) ?? const [])
        if (j is Map)
          switch (AlbumLink.fromJson(j.cast<String, Object?>())) {
            final l => l.withCover(
              local.where((m) => m.isAlbum(l.album, l.albumId)).firstOrNull?.coverPath,
            ),
          },
    ];
  }

  static String _albumsSignature(List<AlbumLink> links) =>
      jsonEncode([for (final l in links) l.toJson(withCover: false)]);

  /// The playlist as sent to the server: its songs on this device, plus the
  /// songs of the server copy that are not here yet (still downloading), in
  /// their place, so a local edit does not drop them for everyone.
  Future<List<String>> _outgoingEntries(Playlist p, _LocalIndex local, SyncMirror mirror) async {
    final entries = await ref.read(playlistsRepositoryProvider).getEntries(p.id);
    final result = [
      for (final e in entries)
        if (e.song.youtubeId != null) e.song.youtubeId!,
    ];
    final remote = (mirror.playlists[p.uid]?['songs'] as List?)?.cast<String>() ?? const [];
    if (remote.isEmpty) return result;
    final present = result.toSet();
    for (var i = 0; i < remote.length; i++) {
      final id = remote[i];
      if (present.contains(id) || local.find(id) != null) continue;
      if (mirror.songs[id]?['deleted'] == true || !mirror.songs.containsKey(id)) continue;
      present.add(id);
      if (i == 0) {
        result.insert(0, id);
        continue;
      }
      final previous = result.indexOf(remote[i - 1]);
      result.insert(previous == -1 ? result.length : previous + 1, id);
    }
    return result;
  }

  /// The id of the playlist picture on the server, or null when it has
  /// none. A picture the server refuses (too large, or a server without
  /// the pictures endpoint) never stops the sync: everything else of the
  /// account still travels, the other devices keep the picture the server
  /// already has, this device keeps its own, and the upload is tried again
  /// at the next sync.
  Future<String?> _uploadCover(LpApi api, SyncMirror mirror, String uid, String? coverPath) async {
    if (coverPath == null) {
      _coversToRetry.remove(uid);
      return null;
    }
    final file = File(ref.read(appPathsProvider).absolute(coverPath));
    if (!await file.exists()) {
      _coversToRetry.remove(uid);
      return null;
    }
    final bytes = await file.readAsBytes();
    final id = sha256.convert(bytes).toString();
    _coverHashes[coverPath] = id;
    if (!mirror.uploadedCovers.contains(id)) {
      try {
        await api.uploadSyncCover(id, bytes);
      } catch (e) {
        debugPrint('Playlist picture not uploaded ($coverPath): $e');
        _coversToRetry.add(uid);
        return mirror.playlists[uid]?['cover'] as String?;
      }
      mirror.uploadedCovers.add(id);
    }
    _coversToRetry.remove(uid);
    return id;
  }

  Future<String?> _coverHash(String? coverPath) async {
    if (coverPath == null) return null;
    final known = _coverHashes[coverPath];
    if (known != null) return known;
    final file = File(ref.read(appPathsProvider).absolute(coverPath));
    if (!await file.exists()) return null;
    return _coverHashes[coverPath] = sha256.convert(await file.readAsBytes()).toString();
  }

  // -- server → local ------------------------------------------------------------

  Future<void> _apply(LpApi api, SyncMirror mirror, AppSettings settings) async {
    final db = ref.read(databaseProvider);
    final songsRepo = ref.read(songsRepositoryProvider);
    final tombstones = await db.select(db.syncTombstones).get();
    final songTombs = {
      for (final t in tombstones)
        if (t.kind == SyncKind.song) t.key: _ms(t.deletedAt),
    };
    final playlistTombs = {
      for (final t in tombstones)
        if (t.kind == SyncKind.playlist) t.key: _ms(t.deletedAt),
    };

    // The songs deleted here, as the account knew them: another upload of
    // one of them, added before the deletion, is not downloaded again.
    final deletedHere = TrackIndex<int>();
    for (final t in tombstones) {
      if (t.kind != SyncKind.song) continue;
      final known = mirror.songs[t.key];
      if (known != null) deletedHere.add(_itemKey(known), _ms(t.deletedAt));
    }

    // Songs: deletions, edits, missing ones.
    var local = _LocalIndex(await songsRepo.getAll(), mirror);
    final missing = <TrackMetadata>[];
    final deleted = <(Song, int)>[];
    for (final MapEntry(key: id, value: item) in mirror.songs.entries) {
      final at = _int(item['updatedAt']);
      if (item['deleted'] == true) {
        final s = local.byYoutubeId[id];
        if (s != null && _sec(at) > _sec(_ms(s.updatedAt ?? s.addedAt))) deleted.add((s, at));
        continue;
      }
      final s = local.find(id);
      if (s != null) {
        if (s.youtubeId != id) {
          final meta = _trackMetadata(id, item);
          if (meta.album case final album? when album.isNotEmpty) {
            final link = AlbumLink(
              album: album,
              albumId: meta.albumId,
              albumArtist: meta.albumArtist,
              trackNumber: meta.trackNumber,
              year: meta.year,
              artworkUrl: meta.artworkUrl,
              coverPath: await _downloadLinkedAlbumCover(api, meta),
            );
            final links = addAlbumLink(s, link);
            if (links != null) {
              await songsRepo.setOtherAlbums(s.id, encodeAlbumLinks(links));
            }
          }
        } else if (_sec(at) > _sec(_ms(s.updatedAt ?? s.addedAt))) {
          final change = _songChange(s, item, at);
          if (change != null) await songsRepo.applyRemote(s.id, change);
        } else if (s.youtubeId == id && s.updatedAt == null) {
          // Downloaded here after the change (so it looks newer), never
          // touched since: it takes the like the account has.
          final like = _remoteLike(item);
          if (like.present && (like.value == null) != (s.likedAt == null)) {
            await songsRepo.applyRemote(s.id, SongsCompanion(likedAt: like));
          }
        }
        continue;
      }
      final tomb = songTombs[id];
      if (tomb != null && _sec(tomb) >= _sec(at)) continue; // deleted here later
      final deletedAs = deletedHere.find(_itemKey(item));
      if (deletedAs != null && deletedAs > at) continue; // deleted here as another upload
      missing.add(_trackMetadata(id, item));
    }
    if (deleted.isNotEmpty) {
      final removeFromQueue = ref.read(syncRemoveFromQueueProvider);
      final libraryService = ref.read(libraryServiceProvider);
      for (final (song, at) in deleted) {
        await removeFromQueue(song.id);
        await libraryService.deleteSong(song, deletedAt: _date(at));
      }
      local = _LocalIndex(await songsRepo.getAll(), mirror);
    }

    await _applyPlaylists(api, mirror, local, playlistTombs);

    final history = mirror.history;
    if (history != null) {
      ref.read(searchHistoryProvider.notifier).applyRemote([
        for (final h in (history['items'] as List?) ?? const []) '$h',
      ], _int(history['updatedAt']));
    }

    _missing = missing;
    _set((s) => s.copyWith(missingIds: [for (final m in missing) m.videoId]));
    if (missing.isEmpty) return;
    final mode = settings.autoDownload;
    if (mode == AutoDownload.never) return;
    if (mode == AutoDownload.wifi && !await ref.read(unmeteredNetworkProvider)()) return;
    await downloadMissing();
  }

  /// Queues the songs of the account that are not on this device
  /// (also used by "Scarica ora"): the ones [MissingSongs.toDownload]
  /// counts. Returns how many were queued.
  Future<int> downloadMissing() async {
    final manager = ref.read(downloadManagerProvider.notifier);
    final jobs = ref.read(downloadManagerProvider);
    final missing = MissingSongs.of(state.missingIds, jobs);
    final tracks = [
      for (final m in _missing)
        if (missing.toDownload.contains(m.videoId)) m,
    ];
    if (tracks.isEmpty) return 0;
    return (await manager.enqueueAll(tracks, findArtwork: true)).queued;
  }

  Future<String?> _downloadLinkedAlbumCover(LpApi api, TrackMetadata meta) async {
    final albumId = meta.albumId;
    final album = meta.album;
    final url = meta.artworkUrl;
    if (albumId == null || album == null || url == null) return null;
    final ext = switch (Uri.tryParse(url)?.path.split('.').last.toLowerCase()) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
    final relative = AppPaths.relative(
      AppPaths.coversDir,
      '${albumCoverStem(albumId, album)}.$ext',
    );
    final file = File(ref.read(appPathsProvider).absolute(relative));
    try {
      if (!await file.exists() || await file.length() == 0) {
        await api.downloadImage(url, file);
      }
      return relative;
    } catch (error) {
      debugPrint('Linked album cover download failed for $album: $error');
      return null;
    }
  }

  static SongsCompanion? _songChange(Song s, Map<String, Object?> item, int at) {
    String? str(String key) => item[key] as String?;
    int? number(String key) => (item[key] as num?)?.toInt();
    final title = str('title') ?? s.title;
    final artist = str('artist') ?? s.artist;
    final changed =
        title != s.title ||
        artist != s.artist ||
        str('album') != s.album ||
        (item['albumArtist'] is String && item['albumArtist'] != s.albumArtist) ||
        str('albumId') != s.albumId ||
        number('trackNumber') != s.trackNumber ||
        number('year') != s.year ||
        (str('artworkUrl') != null && str('artworkUrl') != s.artworkUrl) ||
        (item['otherAlbums'] is List &&
            _albumsSignature(_remoteAlbums(s, item)) != _albumsSignature(otherAlbumsOf(s))) ||
        (item['liked'] is bool && (item['liked'] == true) != (s.likedAt != null)) ||
        (item['creditsResolved'] == true && !s.creditsResolved);
    if (!changed) return null;
    final sameAlbum = str('album') == s.album && str('albumId') == s.albumId;
    // Another album comes first now: its cover with it (never the one of
    // the album it was on).
    final cover = sameAlbum
        ? null
        : _localAlbums(s)
              .where((l) => l.isAlbum(str('album'), str('albumId')))
              .firstOrNull
              ?.coverPath;
    return SongsCompanion(
      title: Value(title),
      artist: Value(artist),
      album: Value(str('album')),
      coverPath: sameAlbum ? const Value.absent() : Value(cover),
      albumArtist: item['albumArtist'] is String
          ? Value(item['albumArtist'] as String)
          : const Value.absent(),
      albumId: Value(str('albumId')),
      trackNumber: Value(number('trackNumber')),
      year: Value(number('year')),
      artworkUrl: str('artworkUrl') == null ? const Value.absent() : Value(str('artworkUrl')),
      // Older app versions do not send them: keep ours.
      otherAlbums: item['otherAlbums'] is List
          ? Value(encodeAlbumLinks(_remoteAlbums(s, item)))
          : const Value.absent(),
      likedAt: _remoteLike(item),
      // Credits are never un-resolved: an older app, which does not send
      // the flag, must not clear it.
      creditsResolved: item['creditsResolved'] == true ? const Value(true) : const Value.absent(),
      updatedAt: Value(_date(at)),
    );
  }

  static TrackMetadata _trackMetadata(String id, Map<String, Object?> item) {
    final title = (item['title'] as String?) ?? id;
    final durationMs = (item['durationMs'] as num?)?.toInt();
    return TrackMetadata(
      videoId: id,
      title: title,
      artist: (item['artist'] as String?) ?? '',
      rawTitle: (item['sourceTitle'] as String?) ?? title,
      durationSec: durationMs == null ? null : durationMs ~/ 1000,
      album: item['album'] as String?,
      albumArtist: item['albumArtist'] as String?,
      albumId: item['albumId'] as String?,
      trackNumber: (item['trackNumber'] as num?)?.toInt(),
      year: (item['year'] as num?)?.toInt(),
      artworkUrl: item['artworkUrl'] as String?,
      creditsResolved: item['creditsResolved'] == true,
    );
  }

  Future<void> _applyPlaylists(
    LpApi api,
    SyncMirror mirror,
    _LocalIndex local,
    Map<String, int> tombs,
  ) async {
    final repo = ref.read(playlistsRepositoryProvider);
    final paths = ref.read(appPathsProvider);
    final byUid = {
      for (final p in await repo.getAll())
        if (p.uid != null) p.uid!: p,
    };
    for (final MapEntry(key: uid, value: item) in mirror.playlists.entries) {
      final at = _int(item['updatedAt']);
      final current = byUid[uid];
      if (item['deleted'] == true) {
        if (current != null && _sec(at) > _sec(_ms(current.updatedAt))) {
          await repo.delete(current.id, deletedAt: _date(at));
          await _deleteFile(paths, current.coverPath);
        }
        continue;
      }
      if (current == null) {
        final tomb = tombs[uid];
        if (tomb != null && _sec(tomb) >= _sec(at)) continue;
      } else if (_sec(at) < _sec(_ms(current.updatedAt))) {
        continue; // changed here later: this version goes to the server
      }

      final songIds = <int>[
        for (final id in (item['songs'] as List?)?.cast<String>() ?? const <String>[])
          ?local.find(id)?.id,
      ];
      if (current != null) {
        // Imported files are not synced: keep them at the end.
        for (final e in await repo.getEntries(current.id)) {
          if (e.song.youtubeId == null) songIds.add(e.song.id);
        }
      }
      final name = (item['name'] as String?) ?? '';
      final cover = item['cover'] as String?;
      final currentCover = await _coverHash(current?.coverPath);
      // The picture changes only for a version that is really newer: a
      // device must not lose its own picture to its own answer from the
      // server, which does not have it while the upload is refused (and
      // without this the playlist would be written again at every sync).
      final takeCover =
          cover != currentCover && (current == null || _sec(at) > _sec(_ms(current.updatedAt)));
      if (current != null &&
          current.name == name &&
          !takeCover &&
          listEquals([for (final e in await repo.getEntries(current.id)) e.song.id], songIds)) {
        continue;
      }

      var coverValue = const Value<String?>.absent();
      if (takeCover) {
        if (cover == null) {
          coverValue = const Value(null);
        } else {
          final relative = AppPaths.relative(
            AppPaths.coversDir,
            'playlist_sync_${cover.substring(0, 16)}.img',
          );
          try {
            await api.downloadSyncCover(cover, File(paths.absolute(relative)));
            _coverHashes[relative] = cover;
            coverValue = Value(relative);
          } catch (e) {
            debugPrint('Playlist picture $cover not downloaded: $e');
          }
        }
      }
      await repo.applyRemote(
        uid: uid,
        name: name,
        songIds: songIds,
        updatedAt: _date(at),
        coverPath: coverValue,
      );
      if (coverValue.present && current?.coverPath != coverValue.value) {
        await _deleteFile(paths, current?.coverPath);
      }
    }
  }

  static Future<void> _deleteFile(AppPaths paths, String? relative) async {
    if (relative == null) return;
    try {
      final f = File(paths.absolute(relative));
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('Could not delete $relative: $e');
    }
  }
}

/// Finds the local copy of a song of the account: same video, or the same
/// song from another upload ([TrackKey.sameSongAs], the test of the download
/// queue), regardless of which album edition contains it.
class _LocalIndex {
  _LocalIndex(List<Song> songs, this._mirror)
    : byYoutubeId = {
        for (final s in songs)
          if (s.youtubeId != null) s.youtubeId!: s,
      },
      _songs = indexSongs(songs);

  final Map<String, Song> byYoutubeId;
  final TrackIndex<Song> _songs;
  final SyncMirror _mirror;

  Song? find(String youtubeId) {
    final direct = byYoutubeId[youtubeId];
    if (direct != null) return direct;
    final item = _mirror.songs[youtubeId];
    if (item == null || item['deleted'] == true) return null;
    return _songs.find(SyncEngine._itemKey(item));
  }
}
