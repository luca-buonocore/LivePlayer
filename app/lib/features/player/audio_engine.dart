import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'equalizer.dart';

/// Where the engine is with the current file.
enum EngineState { idle, loading, ready, completed }

/// What the UI needs to know at a glance: playing or not, and the state.
@immutable
class LpPlayerState {
  const LpPlayerState(this.playing, [this.state = EngineState.ready]);

  final bool playing;
  final EngineState state;

  @override
  bool operator ==(Object other) =>
      other is LpPlayerState && other.playing == playing && other.state == state;

  @override
  int get hashCode => Object.hash(playing, state);
}

/// The audio engine the app plays with: one file at a time; the queue is the
/// [PlayerController]'s. The app talks only to this, so the library behind it
/// (media_kit, on every platform) can change in one place and tests can use
/// [FakeAudioEngine].
abstract class AudioEngine {
  bool get playing;
  Duration get position;

  /// Null until the file's length is known.
  Duration? get duration;
  EngineState get state;

  Stream<bool> get playingStream;
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<LpPlayerState> get playerStateStream;

  /// The file came to its end.
  Stream<void> get completedStream;

  /// The file just opened cannot be played.
  Stream<void> get failedStream;

  /// Loads [path] at [start]; with [play] it starts by itself as soon as
  /// it is loaded (one step: a separate play() right after can get lost
  /// while the file is still opening).
  Future<void> open(String path, {Duration start = Duration.zero, bool play = false});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// Unloads the file.
  Future<void> stop();

  /// 0 (silence) to 1 (as recorded).
  Future<void> setVolume(double volume);

  /// The tone (bass, mids, treble).
  Future<void> setEqualizer(EqSettings eq);

  Future<void> dispose();
}

/// [AudioEngine] on media_kit (libmpv): the same engine on iPhone, Android
/// and Windows, with mpv's audio filters for the equalizer.
class MediaKitEngine implements AudioEngine {
  MediaKitEngine()
    : _player = Player(configuration: const PlayerConfiguration(title: 'LivePlayer')) {
    _subscriptions = [
      _player.stream.playing.listen((_) => _emitState()),
      _player.stream.completed.listen((done) {
        if (done) {
          _state = EngineState.completed;
          _emitState();
          _completed.add(null);
        }
      }),
      _player.stream.duration.listen((d) {
        if (d > Duration.zero) _opening = false;
        _duration.add(d > Duration.zero ? d : null);
      }),
      _player.stream.error.listen((e) {
        debugPrint('Player: $e');
        // Only an error while a file is still opening means it is broken.
        if (_opening) {
          _opening = false;
          _failed.add(null);
        }
      }),
    ];
    unawaited(_watchAudioSession());
    // The peak protection is on from the start, even if the user never
    // touches the equalizer.
    unawaited(setEqualizer(const EqSettings()));
  }

  /// The mpv properties applied for [eq]: no positive gain (the volume is
  /// never raised above 0 dB, 'af' has no gain filter) and the peak limiter
  /// always last in 'af', also when flat.
  @visibleForTesting
  static Map<String, String> mpvProperties(EqSettings eq) => {'af': eq.mpvFilter};

  final Player _player;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final _completed = StreamController<void>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();
  final _states = StreamController<LpPlayerState>.broadcast();
  final _failed = StreamController<void>.broadcast();
  EngineState _state = EngineState.idle;

  /// A file has been opened and has no length yet.
  bool _opening = false;

  /// Paused by a phone call or another app: resumed when it ends.
  bool _interrupted = false;

  /// Calls, alarms, other apps, headphones unplugged (iPhone/Android).
  Future<void> _watchAudioSession() async {
    try {
      final session = await AudioSession.instance;
      _subscriptions.add(
        session.interruptionEventStream.listen((event) {
          if (event.begin) {
            if (event.type == AudioInterruptionType.duck) return;
            _interrupted = playing;
            unawaited(_player.pause());
          } else if (_interrupted && event.type == AudioInterruptionType.pause) {
            _interrupted = false;
            unawaited(play());
          } else {
            _interrupted = false;
          }
        }),
      );
      _subscriptions.add(session.becomingNoisyEventStream.listen((_) => pause()));
    } catch (e) {
      debugPrint('Audio session not watched: $e');
    }
  }

  void _emitState() => _states.add(LpPlayerState(playing, _state));

  @override
  bool get playing => _player.state.playing;

  @override
  Duration get position => _player.state.position;

  @override
  Duration? get duration {
    final d = _player.state.duration;
    return d > Duration.zero ? d : null;
  }

  @override
  EngineState get state => _state;

  @override
  Stream<bool> get playingStream => _player.stream.playing;

  @override
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Stream<Duration?> get durationStream => _duration.stream;

  @override
  Stream<LpPlayerState> get playerStateStream => _states.stream;

  @override
  Stream<void> get completedStream => _completed.stream;

  @override
  Stream<void> get failedStream => _failed.stream;

  @override
  Future<void> open(String path, {Duration start = Duration.zero, bool play = false}) async {
    _state = EngineState.loading;
    _emitState();
    _opening = true;
    if (play) await _activateSession();
    // mpv opens in the background: a file it cannot read is reported on
    // [failedStream] (it never gets a length).
    await _player.open(Media(path, start: start > Duration.zero ? start : null), play: play);
    _state = EngineState.ready;
    _emitState();
  }

  /// iPhone: be the app that plays (lock screen, other apps pause).
  Future<void> _activateSession() async {
    try {
      await (await AudioSession.instance).setActive(true);
    } catch (_) {
      // Not on every platform.
    }
  }

  @override
  Future<void> play() async {
    await _activateSession();
    if (_state == EngineState.completed) {
      await _player.seek(Duration.zero);
      _state = EngineState.ready;
    }
    await _player.play();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) async {
    if (_state == EngineState.completed) _state = EngineState.ready;
    await _player.seek(position);
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    _state = EngineState.idle;
    _emitState();
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume * 100);

  @override
  Future<void> setEqualizer(EqSettings eq) async {
    final native = _player.platform;
    if (native is! NativePlayer) return;
    try {
      for (final entry in mpvProperties(eq).entries) {
        await native.setProperty(entry.key, entry.value);
      }
    } catch (e) {
      debugPrint('Equalizer not applied: $e');
    }
  }

  @override
  Future<void> dispose() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await _completed.close();
    await _duration.close();
    await _states.close();
    await _failed.close();
    await _player.dispose();
  }

  /// The length of the file at [path], or null (import of local files).
  static Future<Duration?> probeDuration(String path) async {
    Player? player;
    try {
      player = Player();
      await player.open(Media(path), play: false);
      final d = await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
      return d;
    } catch (e) {
      debugPrint('Could not read duration of $path: $e');
      return null;
    } finally {
      unawaited(player?.dispose());
    }
  }
}

/// An engine that plays nothing: for tests and screenshots.
class FakeAudioEngine implements AudioEngine {
  FakeAudioEngine({this.fileDuration = const Duration(minutes: 3)});

  final Duration fileDuration;
  final _playing = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();
  final _states = StreamController<LpPlayerState>.broadcast();
  final _completed = StreamController<void>.broadcast();

  /// Files the app opened, in order.
  final opened = <String>[];
  EqSettings? equalizer;
  double volume = 1;

  bool _isPlaying = false;
  Duration _at = Duration.zero;
  Duration? _length;
  EngineState _state = EngineState.idle;

  @override
  bool get playing => _isPlaying;
  @override
  Duration get position => _at;
  @override
  Duration? get duration => _length;
  @override
  EngineState get state => _state;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration?> get durationStream => _duration.stream;
  @override
  Stream<LpPlayerState> get playerStateStream => _states.stream;
  @override
  Stream<void> get completedStream => _completed.stream;
  @override
  Stream<void> get failedStream => const Stream.empty();

  void _emit() => _states.add(LpPlayerState(_isPlaying, _state));

  @override
  Future<void> open(String path, {Duration start = Duration.zero, bool play = false}) async {
    opened.add(path);
    _at = start;
    _length = fileDuration;
    _state = EngineState.ready;
    _duration.add(_length);
    _emit();
    if (play) await this.play();
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    _playing.add(true);
    _emit();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    _playing.add(false);
    _emit();
  }

  @override
  Future<void> seek(Duration position) async {
    _at = position;
    _position.add(position);
  }

  @override
  Future<void> stop() async {
    _isPlaying = false;
    _length = null;
    _state = EngineState.idle;
    _emit();
  }

  /// Simulates the end of the file.
  void complete() {
    _state = EngineState.completed;
    _isPlaying = false;
    _emit();
    _completed.add(null);
  }

  @override
  Future<void> setVolume(double volume) async => this.volume = volume;

  @override
  Future<void> setEqualizer(EqSettings eq) async => equalizer = eq;

  @override
  Future<void> dispose() async {
    await _playing.close();
    await _position.close();
    await _duration.close();
    await _states.close();
    await _completed.close();
  }
}
