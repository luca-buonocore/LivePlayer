import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../downloads/audio_repair.dart' show missingAudioProvider;
import '../home/recent_plays.dart';
import '../library/library_logic.dart';
import '../queue/queue_persistence.dart';
import '../queue/queue_state.dart';
import '../wrapped/listen_tracker.dart';
import '../settings/settings.dart';
import 'audio_engine.dart';
import 'audio_handler.dart';
import 'equalizer.dart';
import '../usage/usage.dart';

/// The single audio engine of the app. main() puts the real one here
/// ([MediaKitEngine]); by default (tests) an engine that plays nothing.
final audioPlayerProvider = Provider<AudioEngine>((ref) {
  final engine = FakeAudioEngine();
  ref.onDispose(engine.dispose);
  return engine;
});

/// Lock screen / notification bridge. Overridden in main with the instance
/// registered with the operating system.
final audioHandlerProvider = Provider<LpAudioHandler>((ref) {
  final handler = LpAudioHandler(ref.watch(audioPlayerProvider));
  ref.onDispose(handler.dispose);
  return handler;
});

/// Where the queue is saved between launches; null = not saved (tests).
final queueStoreProvider = Provider<QueueStore?>((ref) => null);

final playerStateProvider = StreamProvider<LpPlayerState>(
  (ref) => ref.watch(audioPlayerProvider).playerStateStream,
);

final positionProvider = StreamProvider<Duration>(
  (ref) => ref.watch(audioPlayerProvider).positionStream,
);

final durationProvider = StreamProvider<Duration?>(
  (ref) => ref.watch(audioPlayerProvider).durationStream,
);

final playerControllerProvider = NotifierProvider<PlayerController, QueueState<Song>>(
  PlayerController.new,
);

/// Owns the queue and drives the [AudioEngine] one track at a time.
///
/// Queue rules (next/previous/shuffle/repeat) live in the pure [QueueState];
/// this class only loads the current entry into the player and reacts to
/// track completion. It also publishes the current song to the lock screen
/// and saves the queue so the next launch starts where the user left.
class PlayerController extends Notifier<QueueState<Song>> implements PlayerCommands {
  static const _restartThreshold = Duration(seconds: 3);

  /// While playing, the position is saved this often (the app can be killed
  /// without warning).
  static const _positionSaveInterval = Duration(seconds: 10);

  late AudioEngine _player;
  late AppPaths _paths;
  late LpAudioHandler _handler;
  QueueStore? _store;
  final _random = Random();

  Timer? _saveTimer;
  Future<void> _saving = Future.value();
  bool _restoring = false;

  /// Entry id currently loaded into the player.
  int? _loadedEntryId;

  /// Increases on every load, so a slow load cannot override a newer one.
  int _loadToken = 0;
  int _consecutiveFailures = 0;

  /// Writes the listens in the history (the yearly recap).
  late ListenTracker _listens;

  @override
  QueueState<Song> build() {
    _player = ref.watch(audioPlayerProvider);
    _paths = ref.watch(appPathsProvider);
    _handler = ref.watch(audioHandlerProvider)..commands = this;
    _store = ref.watch(queueStoreProvider);
    final sub = _player.completedStream.listen((_) => unawaited(_onCompleted()));
    final failedSub = _player.failedStream.listen((_) => unawaited(_onFailed()));
    // The tone, now and whenever the knobs move.
    ref.listen(
      equalizerProvider,
      (_, eq) => unawaited(_player.setEqualizer(eq)),
      fireImmediately: true,
    );
    // Some platforms (e.g. Windows) cannot read the duration at import time:
    // store it the first time the song is actually played.
    final durationSub = _player.durationStream.listen((duration) {
      if (duration != null) _consecutiveFailures = 0;
      final song = state.current?.item;
      if (duration == null || song == null || song.durationMs != null) return;
      if (duration.inMilliseconds <= 0) return;
      unawaited(
        ref.read(songsRepositoryProvider).setDurationIfMissing(song.id, duration.inMilliseconds),
      );
      _publishMediaItem();
    });
    final playingSub = _player.playingStream.listen((_) => _scheduleSave());
    _listens = ListenTracker(
      start: (song, at, ms) {
        _countPlayed(song);
        return ref.read(playsRepositoryProvider).start(song, at: at, listenedMs: ms);
      },
      update: (id, ms) => ref.read(playsRepositoryProvider).setListened(id, ms),
    );
    final listenSub = _player.positionStream.listen((position) {
      final entry = state.current;
      final loaded = entry != null && entry.id == _loadedEntryId;
      _listens.onPosition(
        entry: loaded ? entry.id : null,
        song: loaded ? entry.item : null,
        position: position,
        playing: _player.playing,
      );
    });
    final positionTimer = Timer.periodic(_positionSaveInterval, (_) {
      if (_player.playing) _scheduleSave();
    });
    // Save right away when the app goes to the background or is closed.
    final lifecycle = _store == null
        ? null
        : AppLifecycleListener(onHide: _saveNow, onPause: _saveNow, onDetach: _saveNow);
    listenSelf((_, _) {
      _publishMediaItem();
      _scheduleSave();
    });
    ref.onDispose(() {
      sub.cancel();
      failedSub.cancel();
      durationSub.cancel();
      playingSub.cancel();
      listenSub.cancel();
      _listens.finish();
      positionTimer.cancel();
      lifecycle?.dispose();
      _saveTimer?.cancel();
      if (identical(_handler.commands, this)) _handler.commands = null;
    });
    if (_store != null) unawaited(_restore());
    return const QueueState<Song>();
  }

  bool get _isPlaying => _player.playing;

  // -- starting playback --------------------------------------------------------

  /// Plays [songs] from [startIndex], in this order unless [shuffle]: a new
  /// list never inherits the shuffle of the previous one (tapping a song in
  /// an album plays the album in order, from that song).
  ///
  /// [playlistId]: the songs are that playlist (for the recent plays on
  /// Home); otherwise each song counts for its album.
  Future<void> playSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffle = false,
    int? playlistId,
  }) async {
    if (songs.isEmpty) return;
    _playlist = playlistId;
    await _apply(
      state
          .withShuffle(shuffle, random: _random)
          .replace(songs, startIndex: startIndex, random: _random),
      play: true,
      forceReload: true,
    );
  }

  Future<void> playNext(Song song) async {
    final wasEmpty = state.isEmpty;
    await _apply(state.playNext(song), play: wasEmpty);
  }

  Future<void> addToQueue(Song song) async {
    final wasEmpty = state.isEmpty;
    await _apply(state.add(song), play: wasEmpty);
  }

  /// [songs] (e.g. an album) right after the current song, in this order.
  Future<void> playNextAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    if (state.isEmpty) return playSongs(songs);
    var next = state;
    for (final song in songs.reversed) {
      next = next.playNext(song);
    }
    await _apply(next, play: false);
  }

  /// Puts [songs] in the queue, in this order, like [addToQueue].
  Future<void> addAllToQueue(List<Song> songs) async {
    if (songs.isEmpty) return;
    final wasEmpty = state.isEmpty;
    var next = state;
    for (final song in songs) {
      next = next.add(song);
    }
    await _apply(next, play: wasEmpty);
  }

  // -- transport ----------------------------------------------------------------

  @override
  Future<void> resume() async {
    if (!_isPlaying) await togglePlay();
  }

  @override
  Future<void> pause() => _player.pause();

  Future<void> togglePlay() async {
    if (_isPlaying) return _player.pause();
    if (state.current == null) return;
    if (_loadedEntryId != state.current!.id) {
      await _apply(state, play: true, forceReload: true);
    } else {
      unawaited(_player.play());
    }
  }

  @override
  Future<void> next() async {
    final s = state.next();
    if (s != null) await _apply(s, play: true, forceReload: true);
  }

  @override
  Future<void> previous() async {
    if (_player.position > _restartThreshold) return _player.seek(Duration.zero);
    final s = state.previous();
    if (s == null) return;
    if (s.currentIndex == state.currentIndex) return _player.seek(Duration.zero);
    await _apply(s, play: true, forceReload: true);
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  Future<void> jumpTo(int index) => _apply(state.jumpTo(index), play: true, forceReload: true);

  void toggleShuffle() => state = state.withShuffle(!state.shuffle, random: _random);

  void cycleRepeat() => state = state.withRepeat(state.repeat.next);

  // -- queue editing ------------------------------------------------------------

  Future<void> removeAt(int index) => _apply(state.removeAt(index));

  void move(int from, int to) => state = state.move(from, to);

  /// Called before a song is deleted from the library.
  Future<void> removeSong(int songId) => _apply(state.removeWhere((s) => s.id == songId));

  /// Keeps the song objects in the queue up to date (e.g. after a rename).
  void refreshSongs(List<Song> songs) {
    final byId = {for (final s in songs) s.id: s};
    final entries = [
      for (final e in state.entries)
        QueueEntry(e.id, switch (byId[e.item.id]) {
          final fresh? => sameEdition(e.item, fresh),
          null => e.item,
        }),
    ];
    var changed = false;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].item != state.entries[i].item) changed = true;
    }
    if (!changed) return;
    state = QueueState<Song>(
      entries: entries,
      originalOrder: state.originalOrder,
      currentIndex: state.currentIndex,
      shuffle: state.shuffle,
      repeat: state.repeat,
      nextId: state.nextId,
      queued: state.queued,
    );
  }

  // -- lock screen ----------------------------------------------------------------

  /// Shows the current song (title, artist, album, cover) on the lock screen,
  /// in Control Center and in the Android notification.
  void _publishMediaItem() {
    final song = state.current?.item;
    if (song == null) {
      if (_handler.mediaItem.value != null) _handler.mediaItem.add(null);
      return;
    }
    final cover = song.coverPath;
    _handler.mediaItem.add(
      MediaItem(
        id: '${song.id}',
        title: song.title,
        artist: song.artist,
        album: song.album,
        duration: song.durationMs != null
            ? Duration(milliseconds: song.durationMs!)
            : _player.duration,
        artUri: cover == null ? null : Uri.file(_paths.absolute(cover)),
      ),
    );
  }

  // -- saving the queue -------------------------------------------------------------

  void _scheduleSave() {
    if (_store == null || _restoring) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _saveNow);
  }

  void _saveNow() {
    _saveTimer?.cancel();
    final store = _store;
    if (store == null || _restoring) return;
    final snapshot = state.isEmpty
        ? null
        : QueueSnapshot.of(state, (Song s) => s.id, position: _player.position);
    // One write at a time, in order.
    _saving = _saving.then((_) => store.save(snapshot));
  }

  /// Puts back the queue of the last session, paused where it was.
  Future<void> _restore() async {
    _restoring = true;
    try {
      final snapshot = await _store!.load();
      if (snapshot == null || !ref.mounted || !state.isEmpty) return;
      final songs = await ref.read(songsRepositoryProvider).getByIds({
        for (final (_, songId) in snapshot.entries) songId,
      });
      if (!ref.mounted || !state.isEmpty) return; // the user already chose
      final restored = snapshot.restore({for (final s in songs) s.id: s});
      if (restored == null) return;
      final (queue, position) = restored;
      state = queue;
      final entry = queue.current!;
      final token = ++_loadToken;
      _loadedEntryId = entry.id;
      try {
        await _player.open(_paths.absolute(entry.item.filePath), start: position);
      } catch (e) {
        debugPrint('Cannot restore "${entry.item.title}": $e');
        if (token == _loadToken) _loadedEntryId = null; // loaded again on play
      }
    } finally {
      _restoring = false;
    }
  }

  // -- internals ----------------------------------------------------------------

  Future<void> _onCompleted() async {
    var s = state.onTrackCompleted();
    if (s == null && state.entries.length > 1) {
      // An album or a playlist is over: it starts again, or the music goes
      // on with the whole library (see the settings).
      if (ref.read(settingsProvider).queueEnd == QueueEnd.shuffle) {
        if (await _continueWithLibrary()) return;
        if (!ref.mounted) return;
      }
      s = state.restarted(random: _random);
    }
    if (s == null) {
      // A single song is over: the music goes on with the whole library.
      if (await _continueWithLibrary()) return;
      if (!ref.mounted) return;
      // Nothing else in the library: stop on it, ready to replay.
      await _player.pause();
      await _player.seek(Duration.zero);
      return;
    }
    if (s.current?.id == _loadedEntryId) {
      _listens.finish(); // played again: a new listen
      await _player.seek(Duration.zero); // repeat one
      unawaited(_player.play());
      return;
    }
    await _apply(s, play: true, forceReload: true);
  }

  /// When the queue is over and nothing was asked for: the whole library
  /// (but the song just played) in a random order. Shuffle stays as the user
  /// left it: the order is random anyway, the button only lights up when the
  /// user turns it on. False if the library has nothing else to play.
  Future<bool> _continueWithLibrary() async {
    final over = state.current?.item;
    final others = (await ref.read(songsRepositoryProvider).getAll())
        .where((song) => song.id != over?.id)
        .toList();
    if (!ref.mounted || others.isEmpty) return false;
    others.shuffle(_random);
    await playSongs(others, shuffle: state.shuffle);
    return true;
  }

  /// Sets [newState] and (re)loads the player if the current entry changed.
  Future<void> _apply(
    QueueState<Song> newState, {
    bool play = false,
    bool forceReload = false,
  }) async {
    final keepPlaying = play || _isPlaying;
    state = newState;
    final current = newState.current;
    if (current == null) {
      _loadedEntryId = null;
      await _player.stop();
      return;
    }
    if (!forceReload && current.id == _loadedEntryId) return;
    await _load(current, play: keepPlaying);
  }

  /// Playlist being played, if the queue was started from one.
  int? _playlist;

  final _run = AlbumRun();

  /// For the usage statistics.
  void _countPlayed(Song song) {
    final inRow = _run.add(song);
    final album = albumKey(song);
    final sameAlbum = album != null && state.entries.every((e) => albumKey(e.item) == album);
    unawaited(
      ref
          .read(usageProvider)
          .songPlayed(
            inRow: inRow,
            from: _playlist != null ? 'playlist' : (sameAlbum ? 'album' : 'library'),
            shuffle: state.shuffle,
          ),
    );
  }

  /// Home shows the albums and playlists listened to lately.
  void _noteRecent(Song song) {
    try {
      final recent = ref.read(recentPlaysProvider.notifier);
      if (_playlist case final id?) {
        recent.playlist(id);
      } else if (albumKey(song) case final key?) {
        recent.album(key);
      }
    } catch (e) {
      debugPrint('Recent plays not updated: $e');
    }
  }

  Future<void> _load(QueueEntry<Song> entry, {required bool play}) async {
    _listens.finish();
    final token = ++_loadToken;
    _loadedEntryId = entry.id;
    if (play) _noteRecent(entry.item);
    _playOnLoad = play;
    try {
      // A song whose file is gone is downloaded again, then played (not
      // skipped).
      final missing = ref.read(missingAudioProvider);
      if (missing != null && await missing.isMissing(entry.item)) {
        debugPrint('"${entry.item.title}" has no file: downloading it again');
        final back = await missing.restore(entry.item);
        if (token != _loadToken) return;
        if (!back) throw StateError('file missing and not downloaded again');
      }
      // Opened and started in one step: the song plays by itself.
      await _player.open(_paths.absolute(entry.item.filePath), play: play);
      if (token != _loadToken) return;
    } catch (e) {
      if (token != _loadToken) return;
      debugPrint('Cannot play "${entry.item.title}": $e');
      await _onFailed();
    }
  }

  /// Whether the track being loaded was meant to play.
  bool _playOnLoad = false;

  /// The current file cannot be played: skip it, but never loop forever over
  /// broken files.
  Future<void> _onFailed() async {
    final entry = state.current;
    if (entry == null) return;
    debugPrint('Skipping "${entry.item.title}": the file cannot be played');
    _loadedEntryId = null;
    if (++_consecutiveFailures >= state.length) {
      _consecutiveFailures = 0;
      return;
    }
    final s = state.next();
    if (s != null && s.current?.id != entry.id) {
      await _apply(s, play: _playOnLoad, forceReload: true);
    }
  }
}
