import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../player/audio_engine.dart';
import '../player/equalizer.dart';

/// Makes the engine the recap plays with: its own, so what it plays is not a
/// listen, and the queue and its position stay as they were. main() puts the
/// real one here; by default (tests) one that plays nothing.
final wrappedEngineProvider = Provider<AudioEngine Function()>((ref) => FakeAudioEngine.new);

/// The music of the recap: every page plays its song, one fading into the
/// next. The app's own music is paused meanwhile and goes on at the end.
class WrappedMusic {
  WrappedMusic({
    required this.createEngine,
    required this.main,
    required this.absolute,
    this.equalizer,
    this.fadeOut = const Duration(milliseconds: 250),
    this.fadeIn = const Duration(milliseconds: 900),
  });

  final AudioEngine Function() createEngine;

  /// The engine of the app's player.
  final AudioEngine main;

  /// From a path in the library to a path on disk.
  final String Function(String path) absolute;
  final EqSettings Function()? equalizer;
  final Duration fadeOut;
  final Duration fadeIn;

  AudioEngine? _engine;
  final _subscriptions = <StreamSubscription<Object?>>[];
  Song? _song;
  double _volume = 0;
  bool _resumeMain = false;
  bool _hidden = false;
  bool _closed = false;

  /// Increases on every fade and song: an older one stops where it is.
  int _token = 0;

  final muted = ValueNotifier(false);

  /// The song being played; null until the first one.
  Song? get song => _song;

  double get _target => muted.value ? 0 : 1;

  /// Plays the first of [songs] that has its file; the one playing goes on
  /// when none has, or when it is the same.
  Future<void> show(Iterable<Song?> songs) async {
    if (_closed) return;
    final song = songs
        .whereType<Song>()
        .where((s) => File(absolute(s.filePath)).existsSync())
        .firstOrNull;
    if (song == null || song.id == _song?.id) return;
    _song = song;
    final token = ++_token;
    try {
      final engine = _engine ?? await _start();
      if (token != _token) return;
      if (!await _fade(0, fadeOut, token)) return;
      await engine.open(
        absolute(song.filePath),
        start: _startOf(song),
        play: !_hidden && !main.playing,
      );
      if (token != _token) return;
      await _fade(_target, fadeIn, token);
    } catch (e) {
      debugPrint('Wrapped music not played: $e');
    }
  }

  /// A third into the song: past the intro, near a chorus.
  static Duration _startOf(Song song) => Duration(milliseconds: (song.durationMs ?? 0) ~/ 3);

  Future<AudioEngine> _start() async {
    final engine = _engine = createEngine();
    _resumeMain = main.playing;
    // Around again, if one stays on a page for long.
    _subscriptions.add(
      engine.completedStream.listen((_) async {
        if (_closed) return;
        await engine.seek(Duration.zero);
        await engine.play();
      }),
    );
    if (_resumeMain) await main.pause();
    // The app's music started again (headphones, lock screen): it wins.
    if (!_closed) {
      _subscriptions.add(
        main.playingStream.listen((playing) {
          if (playing && !_closed) unawaited(engine.pause());
        }),
      );
      await engine.setVolume(0);
      if (equalizer case final eq?) await engine.setEqualizer(eq());
    }
    return engine;
  }

  void toggleMute() {
    muted.value = !muted.value;
    unawaited(_fade(_target, fadeOut, ++_token));
  }

  /// The app left the screen: silence until it is back.
  void hide() {
    _hidden = true;
    unawaited(_engine?.pause());
  }

  void unhide() {
    _hidden = false;
    if (_song != null && !main.playing) unawaited(_engine?.play());
  }

  /// Fades out; then the app's music goes on, if it was playing.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final engine = _engine;
    if (engine == null) return;
    await _fade(0, fadeOut, ++_token);
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await engine.dispose();
    if (_resumeMain && !main.playing) await main.play();
  }

  /// False when something newer took over.
  Future<bool> _fade(double to, Duration time, int token) async {
    final engine = _engine;
    if (engine == null) return false;
    final from = _volume;
    if (from == to) return token == _token;
    const step = Duration(milliseconds: 30);
    final steps = (time.inMilliseconds / step.inMilliseconds).ceil().clamp(1, 100);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(time == Duration.zero ? Duration.zero : step);
      if (token != _token) return false;
      _volume = from + (to - from) * i / steps;
      await engine.setVolume(_volume);
    }
    return token == _token;
  }
}
